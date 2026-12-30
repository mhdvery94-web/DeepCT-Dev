"""Hasil layanan harus sama dengan evaluasi resmi, bukan sekadar "jalan".

Butuh bobot asli dan contoh dari evaluasi, yang tidak ikut disimpan di repositori:
    SINOGRAM_SAMPLE_DIR=E:/data-sinogram/contoh_uji
"""
import os
from pathlib import Path

import numpy as np
import pytest
import tifffile

from app.restorer import Restorer

BOBOT = Path(__file__).resolve().parents[1] / "models"
CONTOH = Path(os.getenv("SINOGRAM_SAMPLE_DIR", ""))
MASUKAN = sorted(CONTOH.glob("*_In.tif")) if os.getenv("SINOGRAM_SAMPLE_DIR") else []
# PSNR per file dari outputs/eval_nafnet_w32_v1/per_pasangan.csv
RESMI = {"018163": 44.79837, "046737": 36.77655, "049199": 47.84587, "055098": 41.66965}

pytestmark = pytest.mark.skipif(
    not MASUKAN or not (BOBOT / "nafnet32-sinogram" / "best_ema.pt").exists(),
    reason="bobot asli atau SINOGRAM_SAMPLE_DIR tidak tersedia",
)


@pytest.fixture(scope="module")
def pemulih():
    return Restorer(BOBOT, device="cpu")


@pytest.mark.parametrize("path", MASUKAN, ids=lambda p: p.stem)
def test_psnr_sama_dengan_evaluasi_resmi(pemulih, path):
    hasil, _ = pemulih.restore("nafnet32-sinogram", path.read_bytes())
    acuan = tifffile.imread(str(path).replace("_In.tif", "_Out.tif")).astype(float)
    mse = np.mean((tifffile.imread(__import__("io").BytesIO(hasil)).astype(float) - acuan) ** 2)
    psnr = 10 * np.log10(65535.0 ** 2 / mse)
    resmi = next(v for k, v in RESMI.items() if k in path.name)
    assert psnr == pytest.approx(resmi, abs=0.1)
