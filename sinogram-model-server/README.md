# Sinogram Model Server (`:8020`, AKTIF DI PRODUKSI)

> **STATUS (1 Januari 2027): TERPASANG & AKTIF DI PRODUKSI ASUS TUF F15 (`sinogram-model-server.service`, port `8020`, GPU NVIDIA RTX 4060 8 GB, `GPU_MEM_MIB=3000`).**
> Model aktif produksi: **`nafnet48-sinogram`** (NAFNet-48 Variasi epoch 60, evaluasi resmi 14.424 pasang **39,83 dB / SSIM 0,9619**, unggul di seluruh data real Google Drive Pak Ozi). Model lama `nafnet32-sinogram` diarsipkan di `~/sinogram-model-server/models_archive/`.

Layanan FastAPI + PyTorch yang memulihkan baris proyeksi hilang pada sinogram Gamma CT. Layanan ini dipisahkan prosesnya dari `tomography-ai.service` (`:8000`, STU-Net TensorFlow) sehingga gangguan pada satu layanan tidak memengaruhi layanan lainnya.

Website (`Next.js 16.5.3`) dan aplikasi mobile (`APK v2.0.0+22`) memilih layanan berdasarkan kolom `task` (`frame_interpolation` → STU-Net, `sinogram_restoration` → layanan ini) serta **sudah mendukung pengiriman parameter `?scan=auto|180|360`** langsung dari antarmuka.

## Menjalankan di Lokal

```bash
python -m venv .venv
.venv/Scripts/python.exe -m pip install -r requirements-dev.txt   # Linux: .venv/bin/python
API_AUTH_TOKEN=isi-token .venv/Scripts/python.exe -m app.main
```

Buka `http://127.0.0.1:8020/` untuk memeriksa status layanan dan perangkat GPU. Di server TUF, variabel lingkungan dimuat oleh systemd (`~/.config/systemd/user/sinogram-model-server.service` dari `~/sinogram-model-server/.env`, `chmod 600`).

Bobot model tidak disimpan di Git. Letakkan di `models/<nama-model>/best_ema.pt` (produksi: `models/nafnet48-sinogram/best_ema.pt`). Salinan arsip model final lokal tersimpan di `E:\data-sinogram\model\nafnet48_variasi\best_ema.pt`.

## API

Semua alamat selain `/` memerlukan header `Authorization: Bearer <API_AUTH_TOKEN>`.

| Alamat | Isi |
|---|---|
| `GET /` | Status layanan dan perangkat GPU yang dipakai |
| `GET /models` | Daftar model beserta `task` |
| `POST /predict/{nama}?scan=auto` | Kirim satu TIFF 16-bit di field `file` (`scan`: `auto`, `180`, atau `360`), hasilnya TIFF 16-bit |

Header `X-Sinogram-Info` berisi JSON metadata pemulihan:

```json
{"missing_rows": 6, "total_rows": 61, "width": 256, "widest_gap_rows": 6, "widest_gap_percent": 9.8, "quality": "normal", "scan": "360", "inverted": false}
```

- `quality` bernilai `warning` jika celah terlebar 15–30% tinggi gambar; celah >30% ditolak (`422 gap_too_wide`).
- `scan`: `auto` (bawaan), `180` (disusun cermin menjadi 360° sebelum inferensi), atau `360`. Pilihan `scan` tersedia langsung di halaman prediksi web dan mobile, disimpan di kolom `scan_type`, serta tampil di tabel hasil & CSV.
- Polaritas terbalik (objek terang, udara gelap) dideteksi dan dikembalikan otomatis oleh `app/orientation.py` (`inverted: true/false`).

### Kode Penolakan (`HTTP 422`)

| `code` | Penyebab |
|---|---|
| `not_tiff` | Bukan berkas TIFF yang dapat dibaca |
| `not_single_image` | Bukan satu gambar grayscale |
| `not_16bit` | Bukan kedalaman 16-bit |
| `width_out_of_range` | Lebar di luar 64–256 piksel |
| `height_out_of_range` | Jumlah proyeksi di luar 16–1.024 |
| `no_missing_rows` | Tidak ada baris hilang |
| `gap_too_wide` | Celah terlebar melebihi 30% tinggi gambar |

Kode lain: `401` token salah, `404` model tidak ada, `413` berkas terlalu besar.

## Pengujian Lokal

```bash
.venv/Scripts/python.exe -m pytest -q tests/test_layanan.py tests/test_orientasi.py
# Opsional dengan bobot asli:
SINOGRAM_SAMPLE_DIR=E:/data-sinogram/contoh_uji .venv/Scripts/python.exe -m pytest -q tests/test_bobot_asli.py
```

## Catatan Operasi di ASUS TUF (`~/sinogram-model-server/`)
- Berjalan memakai environment conda `sinogram-ai` (PyTorch `2.11.0+cu128`, `cuda:0` RTX 4060).
- Endpoint terdaftar di Raspberry Pi DB (`id=2`, `NAFNet-48 Sinogram` v2): `http://10.10.10.1:8020/predict/nafnet48-sinogram` (`status: online`).
- **Jangan menaikkan `GPU_MEM_MIB=3000`** karena RTX 4060 dipakai bersama `tomography-ai.service` (`:8000`, total VRAM terukur ~4,5 / 8,0 GiB).
- `app/physics.py` dan `app/model_sinonaf_ffc.py` merupakan salinan persis kode training di `E:\data-sinogram\kaggle\kode` — jangan diubah terpisah dari kode training.
