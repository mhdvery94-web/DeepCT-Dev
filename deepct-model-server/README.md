# DeepCT Model Server (Edge GPU Inference)

> **Status Produksi Aktual (1 Januari 2027):** Berjalan di ASUS TUF F15 (`tomography-ai.service`, port `:8000`) menggunakan **GPU internal NVIDIA RTX 4060 8 GB** sebagai akselerator aktif harian (e-GPU RTX 5070 Ti sudah tidak digunakan dalam operasi harian). Model produksi aktif: `ginet-tcd-revisi` (`STUNet_2to1_TimeCond`); layanan sinogram NAFNet-48 berjalan terpisah pada `sinogram-model-server/` (`:8020`, `GPU_MEM_MIB=3000`).

Layanan inferensi FastAPI untuk model deep learning tomografi CT pada node edge GPU ASUS TUF F15. Seluruh rute/konfigurasi asisten LLM/Ollama telah dihapus agar VRAM GPU sepenuhnya didedikasikan untuk inferensi CT.

## Struktur

- `app/` — Aplikasi FastAPI modular (`main.py`, `registry.py`, `upload_api.py`, `compatibility.py`, `gpu.py`, `adapters/`, `loaders/`).
- `deploy/tuf-production/` — Konfigurasi aktual yang berjalan pada ASUS TUF (`100.85.210.125`):
  - `server-model.py` (v3.0) — Gateway FastAPI ringan **tanpa impor TensorFlow/CUDA**, dengan circuit breaker per-GPU, pemantauan kesehatan PCIe/NVIDIA (`cuda_healthy`, `recovery_action_required`), dan fallback otomatis ke GPU internal jika e-GPU bermasalah.
  - `gpu_worker.py` (v3.0) — Worker TensorFlow terisolasi per proses OS (`CUDA_VISIBLE_DEVICES` dikunci ke satu GPU saja: `GPU:0` pada `:8010`, `GPU:1` pada `:8011`) untuk mencegah deadlock CUDA lintas-arsitektur (`sm_89` vs `sm_120`).
  - `tomography-ai.service` & `10-wait-egpu.conf` — Unit systemd utama + drop-in non-fatal tunggu `/dev/nvidia1` hingga 25 detik saat boot.
  - `99-deepct-egpu-stability.conf` — Konfigurasi modprobe (`NVreg_DynamicPowerManagement=0x00`) pencegah sleep D3 pada e-GPU Thunderbolt.
  - `73-nvidia-egpu-power.rules` — Aturan udev yang mengunci `power/control=on` pada GPU NVIDIA & bridge PCIe Thunderbolt Titan Ridge.
  - `deepct-gpu-watchdog.sh`, `.service`, `.timer` — Pemantau kesehatan GPU & PCIe proaktif setiap 2 menit (non-destruktif, tidak auto-reboot).
  - `safe-reboot-linux.sh` — Skrip reboot aman yang mengunci UEFI `BootNext` + `grub-reboot 0` ke Ubuntu Linux serta memverifikasi `ssh`, `netbird`, dan `tomography-ai` (default `--dry-run`; butuh `--confirm` untuk reboot).
  - `.env.example` — Template variabel lingkungan tanpa kredensial.

## Endpoint Produksi Dual-GPU (`server-model.py` v3.0)

- `GET /` — Health check minimal (`gpu_available`, `cuda_healthy`, `recovery_action_required`, `gpu_count`, `default_gpu`).
- `GET /gpus` (Bearer Auth) — Inventaris GPU aktif, status link PCIe (`current_link_speed`, `power_control`), `recovery_action`, status worker terisolasi, dan circuit breaker.
- `GET /models` (Bearer Auth) — Daftar model aktif yang ditemukan di `BASE_MODEL_PATH`.
- `POST /predict/{model_name}?gpu=0|1` (Bearer Auth) — Inferensi frame TIFF 16-bit (`file_t0`, `file_t2`, `time_scalar=0.5`), mengembalikan citra TIFF uint16 dengan header `X-DeepCT-GPU-Index`, `X-DeepCT-GPU-Name`, `X-DeepCT-Inference-Ms`, dan `X-DeepCT-Worker-Mode`.
