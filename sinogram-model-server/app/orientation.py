"""Menebak polaritas dan jenis pemindaian dari baris yang terekam.

Data training selalu 360° dengan udara terang di tepi. Data lapangan tidak selalu begitu:
kolom udaranya bisa sudah dipotong, dan pemindaiannya bisa 180°. Ambangnya diuji pada
9.000 pasangan training (5 salah dikira 180°) dan 63 pasang data lapangan.
"""
import numpy as np

# Pada gambar yang terbalik, udara di tepi berada di dekat nilai terendah
TEPI_TERBALIK = 0.25


def is_inverted(arr: np.ndarray, valid: np.ndarray) -> bool:
    obs = arr[valid].astype(np.float32)
    lebar = obs.shape[1]
    tepi = float(np.median(obs[:, [0, -1]]))
    tengah = float(np.median(obs[:, lebar // 4 : 3 * lebar // 4]))
    rendah, tinggi = float(obs.min()), float(obs.max())
    return tepi < tengah and tepi - rendah < TEPI_TERBALIK * (tinggi - rendah)


def _beda(a: np.ndarray, b: np.ndarray, geser: int = 3) -> float:
    """Selisih rata-rata terkecil kalau `b` boleh bergeser sedikit, karena pusat putarnya tidak selalu di tengah."""
    n = a.shape[-1]
    return min(
        float(np.abs(a[..., geser : n - geser] - b[..., geser + d : n - geser + d]).mean())
        for d in range(-geser, geser + 1)
    )


def detect_scan(arr: np.ndarray, valid: np.ndarray) -> str:
    """'180' hanya kalau buktinya jelas. Selain itu '360', seperti seluruh data training."""
    a = arr.astype(np.float32)
    tinggi = len(a)
    ada = np.flatnonzero(valid)
    if len(ada) < 4:
        return "360"
    awal, akhir = a[ada[0]], a[ada[-1]]
    langsung, cermin = _beda(awal, akhir), _beda(awal, akhir[::-1])
    if cermin >= 0.5 * langsung:
        return "360"

    # Pada 360°, baris yang berjarak setengah putaran adalah cermin satu sama lain
    y = ada[ada + tinggi // 2 < tinggi]
    y = y[valid[y + tinggi // 2]]
    if len(y) and _beda(a[y], a[y + tinggi // 2][:, ::-1]) < 0.5 * cermin:
        return "360"

    # Baris akhir dan awal harus lebih berbeda daripada dua baris lain yang jaraknya sama
    jarak = ada[0] + tinggi - ada[-1]
    y = ada[ada + jarak < tinggi]
    y = y[valid[y + jarak]]
    if not len(y):
        return "360"
    wajar = np.quantile(np.abs(a[y] - a[y + jarak]).mean(axis=1), 0.9)
    return "180" if langsung > 1.25 * wajar else "360"
