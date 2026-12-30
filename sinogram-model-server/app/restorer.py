"""Memulihkan baris proyeksi yang hilang pada satu sinogram.

Untuk pemindaian 360°, langkahnya sama dengan evaluasi resmi (`evaluasi_val.py`):
deteksi baris hilang, normalisasi, 6 kanal input, satu kali prediksi tanpa TTA, lalu
baris yang terekam dikembalikan persis seperti aslinya.

Pemindaian 180° disusun dulu menjadi 360° dengan cerminnya, karena model hanya dilatih
dengan pola 360°.
"""
import io
import threading
from pathlib import Path

import numpy as np
import tifffile
import torch

from .model_sinonaf_ffc import build_model
from .orientation import detect_scan, is_inverted
from .physics import build_physics_features, denormalize_sinogram, detect_missing_rows, normalize_with_meta

LEBAR = (64, 256)
# Model dilatih pada tinggi 22-361 baris
TINGGI = (16, 1024)
# Batas dari uji kelayakan NAFNet-32, 30 Desember 2026
CELAH_PERINGATAN = 0.15
CELAH_DITOLAK = 0.30


class SinogramRejected(Exception):
    """File tidak cocok untuk model. `code` tetap, `message` untuk dibaca orang."""

    def __init__(self, code: str, message: str):
        super().__init__(message)
        self.code = code
        self.message = message


def read_sinogram(isi: bytes) -> np.ndarray:
    try:
        with tifffile.TiffFile(io.BytesIO(isi)) as t:
            halaman = len(t.pages)
            arr = t.pages[0].asarray()
    except Exception as e:
        raise SinogramRejected("not_tiff", "File bukan TIFF yang bisa dibaca.") from e
    if halaman != 1 or arr.ndim != 2:
        raise SinogramRejected("not_single_image", "File harus berisi satu gambar grayscale, bukan RGB atau banyak halaman.")
    if arr.dtype != np.uint16:
        raise SinogramRejected("not_16bit", f"Sinogram harus TIFF 16-bit, file ini {arr.dtype}.")
    tinggi, lebar = arr.shape
    if not LEBAR[0] <= lebar <= LEBAR[1]:
        raise SinogramRejected("width_out_of_range", f"Lebar sinogram harus {LEBAR[0]}-{LEBAR[1]} piksel, file ini {lebar}.")
    if not TINGGI[0] <= tinggi <= TINGGI[1]:
        raise SinogramRejected("height_out_of_range", f"Jumlah proyeksi harus {TINGGI[0]}-{TINGGI[1]} baris, file ini {tinggi}.")
    return arr


def widest_gap(valid: np.ndarray) -> int:
    terlebar = sekarang = 0
    for ada in valid:
        sekarang = 0 if ada else sekarang + 1
        terlebar = max(terlebar, sekarang)
    return terlebar


def inspect(arr: np.ndarray) -> tuple[np.ndarray, dict]:
    valid = detect_missing_rows(arr)
    if valid.all():
        raise SinogramRejected("no_missing_rows", "Tidak ada baris yang hilang pada sinogram ini.")
    tinggi = len(valid)
    celah = widest_gap(valid)
    persen = round(100 * celah / tinggi, 1)
    if celah / tinggi > CELAH_DITOLAK:
        raise SinogramRejected(
            "gap_too_wide",
            f"Celah terlebar {celah} dari {tinggi} baris ({f'{persen:g}'.replace('.', ',')}%). Batasnya {CELAH_DITOLAK:.0%}.",
        )
    return valid, {
        "missing_rows": int((~valid).sum()),
        "total_rows": tinggi,
        "width": int(arr.shape[1]),
        "widest_gap_rows": celah,
        "widest_gap_percent": persen,
        "quality": "warning" if celah / tinggi > CELAH_PERINGATAN else "normal",
    }


def normalize(arr: np.ndarray, valid: np.ndarray) -> tuple[np.ndarray, dict]:
    """Seperti `normalize_sinogram`, tetapi polaritasnya dari `is_inverted`."""
    terbalik = is_inverted(arr, valid)
    obs = arr[valid].astype(np.float32)
    obs = 65535.0 - obs if terbalik else obs
    rendah, tinggi = float(obs.min()), float(obs.max())
    meta = {
        "inverted": terbalik,
        "inv_ref": 65535.0 if terbalik else 0.0,
        "v_min": rendah,
        "span": max(tinggi - rendah, 4096.0),
        "orig_dtype": "uint16",
    }
    return normalize_with_meta(arr, meta), meta


class Restorer:
    def __init__(self, models_dir: Path, device: str = "auto", gpu_name: str = "4060", gpu_mem_mib: int = 3000):
        self.models_dir = Path(models_dir)
        self.device = self._pilih_perangkat(device, gpu_name)
        if self.device.type == "cuda":
            total = torch.cuda.get_device_properties(self.device).total_memory / 2**20
            torch.cuda.set_per_process_memory_fraction(min(1.0, gpu_mem_mib / total), self.device)
        self._model: dict[str, torch.nn.Module] = {}
        self._kunci = threading.Lock()

    @staticmethod
    def _pilih_perangkat(device: str, gpu_name: str) -> torch.device:
        if device != "auto":
            return torch.device(device)
        for i in range(torch.cuda.device_count()):
            if gpu_name in torch.cuda.get_device_name(i):
                return torch.device(f"cuda:{i}")
        return torch.device("cpu")

    def available(self) -> dict[str, Path]:
        return {p.parent.name: p for p in sorted(self.models_dir.glob("*/best_ema.pt"))}

    def _muat(self, nama: str) -> torch.nn.Module:
        if nama not in self._model:
            ckpt = torch.load(self.available()[nama], map_location="cpu", weights_only=True)
            model = build_model(ckpt["config"]["arch"], ckpt["config"]["width"])
            model.load_state_dict(ckpt["ema_model"])
            self._model[nama] = model.to(self.device).eval()
        return self._model[nama]

    @torch.inference_mode()
    def restore(self, nama: str, isi: bytes, scan: str = "auto") -> tuple[bytes, dict]:
        arr = read_sinogram(isi)
        valid, info = inspect(arr)
        norm, meta = normalize(arr, valid)
        scan = detect_scan(arr, valid) if scan == "auto" else scan
        info |= {"scan": scan, "inverted": meta["inverted"]}
        penuh, valid_penuh = norm, valid
        if scan == "180":
            penuh, valid_penuh = np.concatenate([norm, norm[:, ::-1]]), np.concatenate([valid, valid])
        x = torch.from_numpy(build_physics_features(penuh, valid_penuh)).unsqueeze(0)

        with self._kunci:  # satu prediksi pada satu waktu supaya memori GPU terjaga
            model = self._muat(nama)
            with torch.autocast(self.device.type, dtype=torch.bfloat16, enabled=self.device.type == "cuda"):
                y, _ = model(x.to(self.device), circular_h=True, hard_dc=True)
            y = y[0, 0].float().cpu().numpy()
        if scan == "180":  # kedua salinan memprediksi baris yang sama
            y = (y[: len(arr)] + y[len(arr) :, ::-1]) / 2

        if not np.isfinite(y).all():
            raise RuntimeError("Model menghasilkan nilai yang tidak wajar.")
        hasil = np.clip(np.rint(denormalize_sinogram(y, meta)), 0, 65535).astype(np.uint16)
        hasil[valid] = arr[valid]
        buf = io.BytesIO()
        tifffile.imwrite(buf, hasil, photometric="minisblack")
        return buf.getvalue(), info
