# DeepCT AI Platform (BRIN)

Platform multi-model deep learning tomografi komputasi (CT) BRIN untuk rekonstruksi dan interpolasi citra tomografi lintas modalitas (Neutron CT, X-Ray CT, Gamma CT, dan model baru lainnya). Peneliti mengunggah tumpukan citra TIFF atau arsip ZIP (mendukung dataset besar >1 GB melalui chunked upload 32 MiB), memantau antrean Redis, lalu melihat dan mengunduh hasil rekonstruksi.

> **Catatan Arsitektur:** Seluruh jalur asisten LLM/Ollama telah dihapus secara menyeluruh di backend (`be/`), web (`fe_web/`), mobile (`fe/`), dan server model edge (`deepct-model-server/`) demi efisiensi RAM/VRAM dan fokus pada komputasi CT.

## Komponen

| Folder / File | Fungsi |
|---|---|
| `be/` | Laravel 12 API, autentikasi Sanctum, Redis (cache/session/queue), WebP media optimization, endpoint rilis APK mobile (`/api/mobile-app/*`), serta penyimpanan di Raspberry Pi / lokal |
| `fe_web/` | Portal web Next.js 16.4 (self-hosted, tanpa ketergantungan limit 4.5 MB Vercel), Kebijakan Privasi (UU PDP No. 27/2022), profil pengguna terpadu (`first_name`, `last_name`, `institution`), deteksi koneksi & loading state, serta unduhan APK Android langsung dari menu |
| `fe/` | Aplikasi mobile Flutter Android (APK berversi di `fe/releases/`, tanpa menimpa versi lama) |
| `deepct-model-server/` | Server inferensi FastAPI + TensorFlow edge computing (termasuk sinkronisasi konfigurasi produksi ASUS TUF Dual-GPU `deploy/tuf-production/` untuk RTX 4060 Laptop + e-GPU RTX 5070 Ti) |
| `script-api-deepct.py` | Skrip worker FastAPI standalone untuk lingkungan Kaggle/Jupyter |
| `docs/` | Dokumentasi teknis arsitektur, API, operasi, dan pengembangan |

## Dokumentasi

| Dokumen | Isi |
|---|---|
| [Arsitektur](docs/ARCHITECTURE.md) | Komponen, alur prediksi, data, dan batas ilmiah |
| [API](docs/API.md) | Auth, chunked upload, resource pengguna/admin, dan media |
| [Operasi](docs/OPERATIONS.md) | Deployment, backup/pemulihan, dan diagnosis |
| [Pengembangan](docs/DEVELOPMENT.md) | Setup lokal, build, testing, dan konvensi |
| [Checkpoint](docs/CHECKPOINT.md) | Commit/rilis terverifikasi serta pekerjaan terbuka |

## Menjalankan Secara Lokal

- **Backend (`be/`):** PHP 8.2+ (dengan ekstensi GD/WebP), Composer, MySQL 8 (`db_aict`), dan Redis (`predis/predis`).
- **Website (`fe_web/`):** Node 22+, `npm ci`, atur `LARAVEL_API_BASE_URL=http://127.0.0.1:8000`, lalu `npm run build && npm run start`.
- **Mobile (`fe/`):** Flutter SDK 3.44.9+, build APK rilis berversi di `fe/releases/deepct-ai-v<version>.apk`.
- **Edge GPU Worker (`deepct-model-server/deploy/tuf-production/`):** ASUS TUF Dual-GPU (`CUDA_DEVICE_ORDER=PCI_BUS_ID`, `GPU 0: RTX 4060 Laptop`, `GPU 1: e-GPU RTX 5070 Ti` sebagai default, mendukung `?gpu=0` / `?gpu=1`).
