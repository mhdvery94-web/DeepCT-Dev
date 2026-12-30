# Sinogram Model Server

Layanan FastAPI yang memulihkan baris proyeksi yang hilang pada sinogram Gamma CT. Modelnya NAFNet dengan PyTorch. Layanan ini terpisah dari `deepct-model-server` (STU-Net, TensorFlow), sehingga masalah di satu layanan tidak menghentikan yang lain.

Website memilih layanan dari kolom `task` pada model yang didaftarkan: `frame_interpolation` untuk STU-Net dan `sinogram_restoration` untuk layanan ini.

## Menjalankan

```bash
python -m venv .venv
.venv/Scripts/python.exe -m pip install -r requirements-dev.txt   # Linux: .venv/bin/python
API_AUTH_TOKEN=isi-token .venv/Scripts/python.exe -m app.main
```

Buka `http://127.0.0.1:8020/` untuk memastikan layanan hidup. Semua pengaturan ada di `.env.example`. Aplikasi hanya membaca variabel lingkungan dan tidak membaca `.env` sendiri; di server, systemd yang memuatnya.

Bobot model tidak disimpan di Git. Letakkan sebagai `models/<nama-model>/best_ema.pt`, misalnya `models/nafnet32-sinogram/best_ema.pt`. Nama foldernya menjadi nama model di URL.

## API

Semua alamat selain `/` memerlukan header `Authorization: Bearer <API_AUTH_TOKEN>`.

| Alamat | Isi |
|---|---|
| `GET /` | Status layanan dan perangkat yang dipakai |
| `GET /models` | Daftar model beserta `task` |
| `POST /predict/{nama}?scan=auto` | Kirim satu TIFF di field `file`, hasilnya TIFF 16-bit |

Header `X-Sinogram-Info` pada hasil berisi JSON:

```json
{"missing_rows": 6, "total_rows": 61, "width": 256, "widest_gap_rows": 6, "widest_gap_percent": 9.8, "quality": "normal", "scan": "360", "inverted": false}
```

`quality` bernilai `warning` kalau celah terlebarnya di atas 15% tinggi gambar. Pada celah selebar itu hasilnya perlu diperiksa.

### Jenis pemindaian

`scan` berisi `auto` (bawaan), `180`, atau `360`. Model hanya dilatih dengan pola 360°, jadi pemindaian 180° disusun dulu menjadi 360° dengan cerminnya. Pada data lapangan Pak Roziq, cara ini menaikkan PSNR dari 31,0 menjadi 44,1 dB.

`auto` hanya memilih 180° kalau buktinya jelas, supaya sinogram 360° tidak salah olah. Akibatnya banyak pemindaian 180° yang tetap dianggap 360°. **Kalau jenis pemindaiannya diketahui, kirim nilainya.** Jenis yang dipakai dilaporkan di `scan`. Website dan mobile belum mengirim pilihan ini.

### Polaritas

Gambar dengan objek terang dan udara gelap dibalik dulu, lalu hasilnya dikembalikan ke polaritas semula. `inverted` menunjukkan apakah itu terjadi. Gambar terbalik yang kolom udaranya sudah dipotong tidak bisa dikenali.

### Penolakan

File yang tidak bisa diproses dijawab `422` dengan `{"detail": {"code", "message"}}`.

| `code` | Penyebab |
|---|---|
| `not_tiff` | Bukan TIFF yang bisa dibaca |
| `not_single_image` | Bukan satu gambar grayscale |
| `not_16bit` | Bukan 16-bit |
| `width_out_of_range` | Lebar di luar 64–256 piksel |
| `height_out_of_range` | Jumlah proyeksi di luar 16–1.024 |
| `no_missing_rows` | Tidak ada baris yang hilang |
| `gap_too_wide` | Celah terlebar di atas 30% tinggi gambar |

Jawaban lain: `401` token salah, `404` model tidak ada, `413` file terlalu besar.

## Tes

```bash
.venv/Scripts/python.exe -m pytest -q tests/test_layanan.py tests/test_orientasi.py
# Dengan bobot asli. Di CPU laptop bisa beberapa menit
SINOGRAM_SAMPLE_DIR=E:/data-sinogram/contoh_uji .venv/Scripts/python.exe -m pytest -q tests/test_bobot_asli.py
```

## Memasang di ASUS TUF

Langkah ini belum dijalankan.

1. Salin folder ini, tanpa `.venv`, ke `~/sinogram-model-server`. Sertakan `models/`.
2. Pasang paket yang belum ada di environment `sinogram-ai`: `fastapi`, `uvicorn`, dan `python-multipart`. PyTorch-nya sudah ada, jangan diganti.
3. Buat `.env` dari `.env.example`, isi token, lalu `chmod 600 .env`.
4. Isi `HOST` dengan alamat yang bisa dijangkau Raspi. `127.0.0.1` hanya bisa diakses dari TUF sendiri.
5. Pasang `deploy/sinogram-model-server.service`.
6. Daftarkan modelnya di halaman admin: jenis data "Sinogram Gamma CT", alamat `http://ALAMAT-TUF:8020/predict/nafnet32-sinogram`, dan token yang sama.

GPU RTX 4060 dipakai bersama `tomography-ai.service`. Batas `GPU_MEM_MIB=3000` jangan dinaikkan, dan jangan memasang apa pun di environment `Tomography_AI`, `tf-5070ti`, atau `base`.

## Asal kode

`app/physics.py` dan `app/model_sinonaf_ffc.py` adalah salinan persis dari kode training di `E:\data-sinogram\kaggle\kode`. Kalau kode training berubah, salin ulang keduanya supaya hasil di website sama dengan hasil evaluasi.

Polaritas dan jenis pemindaian tidak memakai fungsi di `physics.py`, melainkan `app/orientation.py`, karena fungsi yang lama salah menebak pada data lapangan. Untuk data training keduanya memberi hasil yang sama.
