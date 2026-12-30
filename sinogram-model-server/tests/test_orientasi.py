"""Polaritas dan jenis pemindaian. Kasusnya berasal dari data lapangan, 30 Desember 2026."""
import io
import json

import numpy as np
import pytest
import tifffile

from app.orientation import detect_scan, is_inverted
from conftest import sinogram, tiff

URL = "/predict/nafnet-uji"


def ada(tinggi, hilang):
    v = np.ones(tinggi, bool)
    v[list(hilang)] = False
    return v


def pindai_180(tinggi=48, hilang=()):
    """Separuh dari pemindaian 360°: baris berikutnya setelah baris terakhir adalah cermin baris pertama."""
    arr = sinogram(tinggi=2 * tinggi)[:tinggi].copy()
    arr[list(hilang)] = 50000
    return arr


def test_tepi_gelap_karena_kolom_udara_dipotong_bukan_berarti_terbalik():
    # Seperti Ozzie/Wibi: dinding pipa di tepi lebih gelap daripada tengah
    arr = np.full((48, 79), 32000, np.uint16)
    arr[:, :3] = arr[:, -3:] = 21000
    arr[10:20, 30:40] = 500
    assert not is_inverted(arr, ada(48, []))


def test_gambar_atenuasi_dengan_udara_gelap_dikenali_terbalik():
    assert is_inverted(65535 - sinogram(), ada(48, []))
    assert not is_inverted(sinogram(), ada(48, []))


@pytest.mark.parametrize("hilang", [[], range(5), range(43, 48), [0, 1, 2, 20, 21, 47]])
def test_jenis_pemindaian_dikenali_walau_baris_atas_atau_bawah_hilang(hilang):
    v = ada(48, hilang)
    assert detect_scan(pindai_180(hilang=hilang), v) == "180"
    assert detect_scan(sinogram(hilang=hilang), v) == "360"


def test_dianggap_360_kalau_buktinya_kurang():
    assert detect_scan(pindai_180(), ada(48, range(1, 48))) == "360"


def pulihkan(klien, arr, scan):
    r = klien.post(f"{URL}?scan={scan}", files={"file": ("s.tif", tiff(arr), "image/tiff")})
    assert r.status_code == 200, r.text
    return tifffile.imread(io.BytesIO(r.content)).astype(int), json.loads(r.headers["x-sinogram-info"])


def test_hasil_180_tidak_bergantung_pada_sudut_awal(klien):
    # Pemindaian yang sama, tetapi dimulai 16 baris kemudian. Baris awalnya muncul lagi di akhir sebagai cermin
    x, k = pindai_180(hilang=[0, 1, 2, 30, 31]), 16
    geser = np.concatenate([x[k:], x[:k, ::-1]])
    a, info = pulihkan(klien, x, "180")
    b, _ = pulihkan(klien, geser, "180")
    assert info["scan"] == "180" and a.shape == x.shape and info["total_rows"] == 48
    assert np.abs(np.concatenate([a[k:], a[:k, ::-1]]) - b).max() <= 1
    asli = ada(48, [0, 1, 2, 30, 31])
    assert np.array_equal(a[asli], x[asli])


def test_pilihan_pengguna_mengalahkan_deteksi_otomatis(klien):
    x = pindai_180(hilang=[5, 6])
    otomatis, info = pulihkan(klien, x, "auto")
    paksa, info_paksa = pulihkan(klien, x, "360")
    assert info["scan"] == "180" and info_paksa["scan"] == "360"
    assert not np.array_equal(otomatis, paksa)


def test_jenis_pemindaian_yang_tidak_dikenal_ditolak(klien):
    r = klien.post(f"{URL}?scan=90", files={"file": ("s.tif", tiff(sinogram(hilang=[5])), "image/tiff")})
    assert r.status_code == 422


def test_polaritas_yang_dipakai_ikut_dilaporkan(klien):
    _, info = pulihkan(klien, sinogram(hilang=[5]), "auto")
    assert info["inverted"] is False
    _, info = pulihkan(klien, 65535 - sinogram(hilang=[5]), "auto")
    assert info["inverted"] is True
