# DeepCT AI Platform (BRIN)

Platform multi-model deep learning tomografi komputasi (CT) BRIN untuk interpolasi citra proyeksi Neutron CT (**STU-Net**) dan pemulihan sinogram Gamma CT (**NAFNet-48**). Peneliti mengunggah citra TIFF 16-bit atau arsip ZIP (mendukung dataset >1 GB lewat *chunked upload* 32 MiB), memantau antrean basis data, meninjau hasil beserta asal-usul frame (*provenance*), lalu mengunduh arsip hasil via HTTPS atau jaringan lokal Samba SMB3.

> **Catatan Arsitektur Aktual (1 Januari 2027):**
> - Seluruh jalur **Vercel** (Next.js & Flutter Web), **ngrok**, **Redis**, **asisten LLM/Ollama**, dan **e-GPU RTX 5070 Ti** sudah dinonaktifkan/dihapus dari produksi.
> - Produksi berjalan mandiri (*self-hosted*) di **Raspberry Pi 5 (NVMe 1 TB + Samba SMB3 `[deepct-nas]`)** di balik **Cloudflare Tunnel → Caddy `:8088`**, dengan inferensi GPU di **ASUS TUF F15 (NVIDIA RTX 4060 8 GB)** melalui Ethernet langsung (`10.10.10.x`), Wi-Fi, dan NetBird VPN.
> - Rilis web, backend, dan APK Android (**`v2.2.0+25`**) diotomatisasi penuh melalui **GitHub Actions** (`develop` → `main` di `mhdvery94-web/DeepCT-Dev`). Lihat [AGENTS.md](AGENTS.md) untuk panduan serah-terima lengkap.

## Komponen

| Folder / File | Fungsi & Status Aktual |
|---|---|
| `be/` | Laravel 12 API (PHP 8.2, Octane/RoadRunner, MariaDB 10.11, driver queue/cache/session `database`), autentikasi Sanctum, multi-model (`frame_interpolation` & `sinogram_restoration`), pilihan `scan_type` (`auto`/`180`/`360`), serta endpoint rilis APK otomatis (`/api/mobile-app/latest`) |
| `fe_web/` | Portal web **Next.js `16.5.3`** (`0 vulnerabilities`, 26 rute), self-hosted di Raspberry Pi 5 di balik Caddy `:8088`, BFF cookie HTTP-only, Kebijakan Privasi (UU PDP No. 27/2022), serta tombol unduh APK Android otomatis dari portal |
| `fe/` | Aplikasi mobile Flutter Android (SDK `3.44.9`), saat ini versi **`2.2.0+25`** (`fe/pubspec.yaml`); dibangun dan diterbitkan otomatis oleh GitHub Actions ke GitHub Release `latest` dan `/api/mobile-app/latest` |
| `deepct-model-server/` | Layanan inferensi FastAPI + TensorFlow STU-Net (`tomography-ai.service`, port `:8000` di ASUS TUF RTX 4060) |
| `sinogram-model-server/` | Layanan inferensi FastAPI + PyTorch NAFNet-48 Sinogram (`sinogram-model-server.service`, port `:8020` di ASUS TUF RTX 4060, `GPU_MEM_MIB=3000`, mendukung `?scan=auto|180|360`) |
| `.github/workflows/` | Pipeline CI/CD Node 24: `web-next.yml` (deploy Next.js ke Raspi) dan `release.yml` (tes, build APK, deploy backend Raspi, publikasi GitHub Release & portal web) |
| `docs/` | Dokumentasi teknis arsitektur, API, operasi, rilis, dan arsip historis (`docs/archive/`) |

## Dokumentasi

| Dokumen | Isi |
|---|---|
| [AGENTS.md](AGENTS.md) | Panduan serah-terima agent, status aktual, alur commit/push CI/CD, dan aturan versi APK `2.2.0+25` |
| [Arsitektur](docs/ARCHITECTURE.md) | Komponen aktual Hybrid Cloud-NAS, alur multi-model, keamanan, dan provenance |
| [API](docs/API.md) | Auth, chunked upload, multi-model, rilis APK, dan resource pengguna/admin |
| [Operasi](docs/OPERATIONS.md) | Produksi Raspi 5 + TUF + Samba SMB3, backup/pemulihan, dan diagnosis |
| [Rilis & CI/CD](docs/RELEASE.md) | Alur otomatis GitHub Actions, versioning APK SemVer, dan retensi rilis di Raspi |
| [Sinogram Server](sinogram-model-server/README.md) | Layanan produksi NAFNet-48 Sinogram (`:8020`) |
| [Pengembangan](docs/DEVELOPMENT.md) | Setup lokal, build, testing, dan konvensi |

## Menjalankan & Menguji Secara Lokal

- **Backend (`be/`):** PHP 8.2+ (ekstensi GD/WebP), Composer, MySQL 8 (`db_aict_test`), tes: `php -d opcache.enable_cli=0 vendor/phpunit/phpunit/phpunit`
- **Website (`fe_web/`):** Node 22+, `npm ci`, tes & audit: `npm run check && npm test && npm audit --omit=dev`
- **Mobile (`fe/`):** Flutter SDK `3.44.9+`, tes: `flutter analyze && flutter test`
- **Sinogram Server (`sinogram-model-server/`):** Python 3.11+, tes: `.venv/Scripts/python.exe -m pytest -q tests/test_layanan.py tests/test_orientasi.py`
