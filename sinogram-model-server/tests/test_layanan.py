import json

import numpy as np
import pytest
import tifffile
import io

from conftest import TOKEN, sinogram, tiff

URL = "/predict/nafnet-uji"


def kirim(klien, isi, url=URL):
    return klien.post(url, files={"file": ("s.tif", isi, "image/tiff")})


def kode(r):
    return r.json()["detail"]["code"]


def test_halaman_utama_menjawab_tanpa_token(klien):
    r = klien.get("/", headers={"Authorization": ""})
    assert r.status_code == 200 and r.json()["status"] == "running"


@pytest.mark.parametrize("header", ["", "Bearer salah"])
def test_katalog_dan_prediksi_menolak_token_yang_salah(klien, header):
    h = {"Authorization": header}
    assert klien.get("/models", headers=h).status_code == 401
    assert klien.post(URL, headers=h, files={"file": ("s.tif", b"x")}).status_code == 401


def test_layanan_tidak_mau_menyala_tanpa_token(folder_model):
    from app.main import create_app
    from app.settings import Settings
    with pytest.raises(RuntimeError, match="API_AUTH_TOKEN"):
        create_app(Settings(api_auth_token="", models_dir=folder_model, device="cpu"))


def test_katalog_menyebut_jenis_tugas_supaya_website_mengenalinya(klien):
    (m,) = klien.get("/models").json()["models"]
    assert m["name"] == "nafnet-uji" and m["endpoint"] == URL
    assert m["task"] == "sinogram_restoration" and m["active"] is True


def test_baris_terekam_kembali_persis_dan_baris_hilang_diisi(klien):
    hilang = [10, 11, 30]
    masuk = sinogram(hilang=hilang)
    r = kirim(klien, tiff(masuk))
    assert r.status_code == 200, r.text
    assert r.headers["content-type"] == "image/tiff"
    hasil = tifffile.imread(io.BytesIO(r.content))
    assert hasil.shape == masuk.shape and hasil.dtype == np.uint16
    ada = np.ones(48, bool)
    ada[hilang] = False
    assert np.array_equal(hasil[ada], masuk[ada])
    assert (hasil[hilang].std(axis=1) > 0).all()


def test_keterangan_celah_ikut_dikirim(klien):
    r = kirim(klien, tiff(sinogram(hilang=[10, 11, 30])))
    info = json.loads(r.headers["x-sinogram-info"])
    assert info["missing_rows"] == 3 and info["total_rows"] == 48 and info["width"] == 64
    assert info["widest_gap_rows"] == 2
    assert info["widest_gap_percent"] == pytest.approx(4.2, abs=0.05)
    assert info["quality"] == "normal"


def test_celah_15_sampai_30_persen_diberi_peringatan(klien):
    r = kirim(klien, tiff(sinogram(tinggi=100, hilang=range(20, 36))))
    assert json.loads(r.headers["x-sinogram-info"])["quality"] == "warning"


@pytest.mark.parametrize("lebar_celah,mutu", [(15, "normal"), (30, "warning")])
def test_batas_celah_termasuk_kelompok_bawahnya(klien, lebar_celah, mutu):
    r = kirim(klien, tiff(sinogram(tinggi=100, hilang=range(20, 20 + lebar_celah))))
    assert r.status_code == 200
    assert json.loads(r.headers["x-sinogram-info"])["quality"] == mutu


def test_celah_di_atas_30_persen_ditolak(klien):
    r = kirim(klien, tiff(sinogram(tinggi=61, hilang=range(20, 45))))
    assert r.status_code == 422 and kode(r) == "gap_too_wide"
    assert r.json()["detail"]["message"] == "Celah terlebar 25 dari 61 baris (41%). Batasnya 30%."
    r = kirim(klien, tiff(sinogram(tinggi=48, hilang=range(20, 35))))
    assert "(31,2%)" in r.json()["detail"]["message"]


@pytest.mark.parametrize("isi,diharapkan", [
    (b"bukan tiff", "not_tiff"),
    (tiff(sinogram()), "no_missing_rows"),
    (tiff(np.full((48, 64), 500, np.uint16)), "gap_too_wide"),
    (tiff((sinogram(hilang=[5]) // 256).astype(np.uint8)), "not_16bit"),
    (tiff(np.stack([sinogram(hilang=[5])] * 3, axis=-1), photometric="rgb"), "not_single_image"),
    (tiff(np.stack([sinogram(hilang=[5])] * 2), photometric="minisblack"), "not_single_image"),
    (tiff(sinogram(lebar=63, hilang=[5])), "width_out_of_range"),
    (tiff(sinogram(lebar=257, hilang=[5])), "width_out_of_range"),
    (tiff(sinogram(tinggi=15, hilang=[5])), "height_out_of_range"),
])
def test_file_yang_tidak_cocok_ditolak_dengan_alasan(klien, isi, diharapkan):
    r = kirim(klien, isi)
    assert r.status_code == 422
    assert kode(r) == diharapkan and r.json()["detail"]["message"]


@pytest.mark.parametrize("lebar", [64, 100, 129, 256])
def test_lebar_64_sampai_256_diterima(klien, lebar):
    r = kirim(klien, tiff(sinogram(lebar=lebar, hilang=[5])))
    assert r.status_code == 200
    assert tifffile.imread(io.BytesIO(r.content)).shape == (48, lebar)


def test_tiff_terkompresi_lzw_diterima(klien):
    assert kirim(klien, tiff(sinogram(hilang=[5]), compression="lzw")).status_code == 200


def test_file_terlalu_besar_ditolak(folder_model):
    from fastapi.testclient import TestClient
    from app.main import create_app
    from app.settings import Settings
    app = create_app(Settings(api_auth_token=TOKEN, models_dir=folder_model, device="cpu", max_upload_bytes=100))
    r = TestClient(app).post(URL, headers={"Authorization": f"Bearer {TOKEN}"}, files={"file": ("s.tif", b"x" * 101)})
    assert r.status_code == 413


def test_model_yang_tidak_ada_dijawab_404(klien):
    assert kirim(klien, tiff(sinogram(hilang=[5])), "/predict/lain").status_code == 404
    assert kirim(klien, tiff(sinogram(hilang=[5])), "/predict/%2e%2e%2fmodels").status_code == 404
