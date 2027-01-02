# Arsitektur Aplikasi DeepCT (Aktual 1 Januari 2027)

Platform BRIN berbasis arsitektur **Hybrid Cloud-NAS** untuk dua tugas tomografi komputasi (CT):
1. **`frame_interpolation` (Neutron CT):** interpolasi proyeksi 2-ke-1 memakai **STU-Net** (`STUNet_2to1_TimeCond`, TensorFlow, port `:8000`).
2. **`sinogram_restoration` (Gamma CT):** pemulihan baris hilang pada sinogram memakai **NAFNet-48 Variasi** (`nafnet48-sinogram`, PyTorch, port `:8020`, mendukung `scan_type`: `auto`, `180`, `360`).

Researcher menjalankan **prediksi saja**; administrator mengelola model, pengguna, antrean, dan penyimpanan. Fitur *managed training* dan asisten LLM/Ollama telah dihapus penuh.

## Komponen Produksi Aktual

| Komponen | Lokasi & Peran |
|---|---|
| **Gerbang Publik (Cloud)** | **Cloudflare Tunnel** (`deepct-ai.com`, `api.deepct-ai.com`) → `cloudflared` → **Caddy `:8088`** di Raspberry Pi 5. Citra riset TIFF tidak disimpan di cloud publik. **Vercel dan ngrok sudah dinonaktifkan penuh.** |
| **`fe_web/`** | **Next.js `16.5.3`** (React/TypeScript, 26 rute, `0 vulnerabilities`), berjalan mandiri di Raspberry Pi 5 (`/var/www/deepct-web`, systemd `deepct-web.service`), menghubungi backend lewat BFF `/api/backend/*` (cookie HTTP-only). |
| **`fe/`** | **Flutter Android** (saat ini **`v2.4.0+27`**, 61,7 MB), berkomunikasi lewat HTTPS + Bearer Token Sanctum (`https://api.deepct-ai.com/api`), diunduh otomatis dari portal web (`/api/mobile-app/latest`) atau GitHub Release `latest`. |
| **`be/`** | **Laravel 12** (PHP 8.2, Octane/RoadRunner, MariaDB 10.11, queue/cache/session driver `database` tanpa Redis), berjalan via PM2 (`deepct-app` & `deepct-reverb`) di Raspberry Pi 5 (`/var/www/deepct-ai`). |
| **NAS Lokal (SMB3)** | **Samba `4.17.12-Debian`** (`smbd.service`, protokol minimum SMB3) share `[deepct-nas]` (*read-only*, terautentikasi, `veto files = /avatars/temp/`, khusus LAN/Ethernet/NetBird, baca nyata **291,5 MB/s**) di atas NVMe 1 TB Raspberry Pi 5 (`/var/www/deepct-ai/storage/app/private`, sentinel `.deepct-nas-sentinel`). |
| **`deepct-model-server/`** | Gateway FastAPI + TensorFlow STU-Net (`tomography-ai.service`, port `:8000`) di **ASUS TUF F15 (GPU produksi NVIDIA RTX 4060 8 GB)**. e-GPU RTX 5070 Ti tidak lagi digunakan dalam operasi harian. |
| **`sinogram-model-server/`** | Layanan FastAPI + PyTorch NAFNet-48 (`sinogram-model-server.service`, port `:8020`, `GPU_MEM_MIB=3000`) di **ASUS TUF F15 (RTX 4060 8 GB)**, terpisah proses dari TensorFlow. |

## Jalur Komunikasi Privat (Raspberry Pi 5 ↔ ASUS TUF F15)
Raspberry Pi 5 menghubungi simpul GPU ASUS TUF tanpa membuka port GPU ke internet melalui urutan *fallback* di `WorkerRequest`:
1. Ethernet langsung (`10.10.10.1` ↔ `10.10.10.2`)
2. Wi-Fi LAN (`192.168.1.x`)
3. VPN Mesh NetBird / WireGuard (`100.85.210.125` ↔ `100.85.94.74`)

## Alur Prediksi Multi-Model
Kolom `task` pada tabel `models` dan `analysis_records` menentukan alur pemrosesan:
- **Interpolasi Frame CT (`frame_interpolation`):** pengguna memilih model, memilih ZIP atau TIFF 16-bit bernomor, lalu menekan **Jalankan prediksi** → berkas diunggah (potongan 32 MiB) dan divalidasi (`uploaded`) → web atau mobile langsung memanggil `/start` (`pending` → `processing`) → worker queue memanggil STU-Net secara rekursif di `t = 0,5`, mencatat `frame_provenance` (`generation` dan `synthetic_parents`) serta metrik validasi *hold-out* (MAE, RMSE, PSNR, SSIM bila frame tengah asli tersedia) → `completed`.
- **Pemulihan Sinogram Gamma CT (`sinogram_restoration`):** pengguna memilih model NAFNet-48 dan jenis pemindaian (`auto`, `180`, atau `360`) → mengunggah satu atau banyak TIFF 16-bit → layanan `:8020` mendeteksi baris hilang, menangani polaritas & pemindaian 180°/360° (`app/orientation.py`), menolak celah >30% tinggi (`422 gap_too_wide`), menandai celah 15–30% sebagai `warning`, dan mengembalikan TIFF 16-bit + header `X-Sinogram-Info`.

## Bahasa dan Pembaruan Aplikasi
- **Bahasa:** pengguna memilih ID atau EN di web dan mobile. Klien mengirim `Accept-Language`, lalu middleware `LocalizeApiMessages` menerjemahkan pesan backend saat keluar (`be/lang/id.json`, `be/lang/en.json`). Pesan yang tersimpan di basis data, misalnya alasan prediksi gagal, ikut diterjemahkan. Permintaan tanpa header itu dijawab seperti sebelumnya.
- **Versi Android:** portal web menampilkan versi dan tanggal terakhir diperbarui dari `/api/mobile-app/latest`. Aplikasi sejak `2.2.0+25` memeriksa alamat yang sama saat dibuka dan saat kembali aktif (paling sering 6 jam sekali). Sejak `2.3.0+26`, tombol **Perbarui** memasang versi baru dari dalam aplikasi dengan unduhan kecil (`/api/mobile-app/latest/patch/{build lama}`); caranya di `docs/RELEASE.md`. Aplikasi yang lebih lama diberi tahu lewat notifikasi lonceng dari `php artisan mobile-app:announce`, satu kali per akun per versi.
- **Transfer saat layar mati:** sejak `2.4.0+27`, unggahan dan unduhan di Android dibungkus `TransferGuard` (`fe/lib/services/transfer_guard.dart`), yang menyalakan foreground service `TransferService.kt` bertipe `dataSync`. Tanpa itu, Android memutus jaringan aplikasi yang tidak tampil di layar. Transfer baru wajib dibungkus dengan cara yang sama. Batas Android 15 adalah enam jam per hari.

## Data, Keamanan, & Storage
- Autentikasi memakai Laravel Sanctum; akun nonaktif ditolak; akun baru dengan kata sandi bawaan wajib mengganti kata sandi sebelum memakai portal.
- Token worker (`WORKER_TOKEN` / `API_AUTH_TOKEN`) terenkripsi di basis data dan tidak pernah dikirim ke klien.
- Retensi otomatis membersihkan berkas prediksi kedaluwarsa sambil mempertahankan metadata, bukti (*evidence*), basis data, berita, dan pekerjaan aktif. `StorageGuard` memeriksa *headroom* disk dan berkas sentinel `.deepct-nas-sentinel`.
- Workstation rekonstruksi 3D di jaringan internal dapat mengambil langsung arsip 16-bit lewat Samba SMB3 `[deepct-nas]` (*read-only*) tanpa membebani Cloudflare Tunnel.
