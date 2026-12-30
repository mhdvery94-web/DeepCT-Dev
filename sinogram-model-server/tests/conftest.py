import io
import sys
from pathlib import Path

import numpy as np
import pytest
import tifffile
import torch
from fastapi.testclient import TestClient

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from app.main import create_app  # noqa: E402
from app.model_sinonaf_ffc import build_model  # noqa: E402
from app.settings import Settings  # noqa: E402

TOKEN = "token-uji"


def sinogram(tinggi=48, lebar=64, hilang=()):
    """Sinogram buatan: latar terang, satu objek gelap yang bergeser menurut sudut."""
    sudut = np.linspace(0, 2 * np.pi, tinggi, endpoint=False)[:, None]
    s = np.arange(lebar)[None, :]
    pusat = lebar / 2 + lebar / 6 * np.cos(sudut)
    arr = 50000 - 30000 * np.exp(-((s - pusat) ** 2) / (2 * (lebar / 10) ** 2))
    arr = np.rint(arr).astype(np.uint16)
    for y in hilang:
        arr[y] = 50000
    return arr


def tiff(arr, **opsi):
    buf = io.BytesIO()
    tifffile.imwrite(buf, arr, **opsi)
    return buf.getvalue()


@pytest.fixture
def folder_model(tmp_path):
    """Bobot acak berukuran kecil: cukup untuk menguji layanan, bukan mutu hasil."""
    folder = tmp_path / "models" / "nafnet-uji"
    folder.mkdir(parents=True)
    torch.manual_seed(0)
    model = build_model("nafnet", 8)
    with torch.no_grad():  # bobot awalnya nol di ujung blok, sehingga koreksi model selalu nol
        for p in model.parameters():
            p.add_(0.02 * torch.randn_like(p))
    torch.save({"config": {"arch": "nafnet", "width": 8}, "ema_model": model.state_dict()}, folder / "best_ema.pt")
    return tmp_path / "models"


@pytest.fixture
def klien(folder_model):
    app = create_app(Settings(api_auth_token=TOKEN, models_dir=folder_model, device="cpu"))
    with TestClient(app) as c:
        c.headers["Authorization"] = f"Bearer {TOKEN}"
        yield c
