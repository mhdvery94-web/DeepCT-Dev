# Operasi dan Deployment Produksi (Aktual 1 Januari 2027)

## Peta Infrastruktur Produksi

| Komponen | Lokasi & Endpoint Aktual | Pengelola Layanan |
|---|---|---|
| **Portal Web (Next.js `16.5.3`)** | `https://deepct-ai.com` → `/var/www/deepct-web` (port `:3000`) | `sudo systemctl restart deepct-web` |
| **Reverse Proxy & Gateway** | Raspberry Pi 5 `:8088` → Cloudflare Tunnel (`cloudflared`) | `sudo systemctl status deepct-selfhosted-gateway cloudflared` |
| **Backend Laravel 12 + API** | `https://api.deepct-ai.com/api` → `/var/www/deepct-ai` (`:8000` & Reverb `:8081`) | `pm2 restart deepct-app` / `pm2 restart deepct-reverb` |
| **NAS Lokal (Samba SMB3)** | `\\100.85.94.74\deepct-nas` (NetBird) / `\\10.10.10.2\deepct-nas` (eth0) → `/var/www/deepct-ai/storage/app/private` | `sudo systemctl status smbd` |
| **GPU STU-Net (TensorFlow)** | ASUS TUF F15 (`10.10.10.1:8000` / `100.85.210.125:8000`), RTX 4060 8 GB | `sudo systemctl status tomography-ai.service` |
| **GPU NAFNet-48 Sinogram (PyTorch)** | ASUS TUF F15 (`10.10.10.1:8020` / `100.85.210.125:8020`), `GPU_MEM_MIB=3000` | `systemctl --user status sinogram-model-server.service` |

> **Peringatan Penting:**
> - **Vercel dan ngrok sudah dinonaktifkan permanen** — jangan pernah mendeploy atau mengarahkan URL ke `vercel.app` atau `ngrok-free.dev`.
> - **Jangan hapus `~/deepct-staging/` di Raspberry Pi**, karena `/etc/systemd/system/deepct-selfhosted-gateway.service` menjalankan binary `/home/jihyo/deepct-staging/bin/caddy`.
> - **Jangan hentikan `tomography-ai.service`** atau mengubah environment conda `Tomography_AI`, `tf-5070ti`, `base` di TUF tanpa izin user.

## Alur Deployment Otomatis (GitHub Actions → Raspberry Pi 5)

Setiap perubahan kode yang sudah lulus tes lokal di-commit ke `develop`, di-fast-forward ke `main`, lalu di-push ke `https://github.com/mhdvery94-web/DeepCT-Dev`:
1. **`Next.js Web` (`.github/workflows/web-next.yml`):** verifikasi lint + typecheck + test + `npm audit --omit=dev` + tes Python CPU → build Next.js di self-hosted runner ARM64 Raspberry Pi 5 → pertukaran direktori atomik (`/var/www/deepct-web`) → restart `deepct-web` → health check `http://127.0.0.1:3000/` & `/api/health` (otomatis rollback bila gagal) → retensi otomatis 3 direktori `.deepct-web-rollback-*` terakhir.
2. **`Release` (`.github/workflows/release.yml`):** preflight URL API (memblokir URL `ngrok`) + tes Flutter + tes Laravel (MySQL 8) + tes Python CPU → build APK Android (`fe/pubspec.yaml`) → deploy `be/` ke Raspberry Pi 5 (backup MariaDB otomatis sebelum `migrate --force`, cache, reload PM2 `deepct-app`, smoke test) → publikasi GitHub Release `latest` (`brin-neutron-ct.apk`) → publikasi otomatis APK berversi (`deepct-ai-v<version>-build<code>.apk` + `latest.json`, retensi 3 APK terakhir) ke `/var/www/deepct-ai/storage/app/private/mobile-releases/` (`https://deepct-ai.com/api/mobile-app/latest`).

## Layanan NAS Lokal Samba SMB3 (`[deepct-nas]`)
- Dikonfigurasi di `/etc/samba/smb.conf` (Samba `4.17.12-Debian`, `server min protocol = SMB3`, `smb encrypt = desired`).
- Hak akses: **`read only = yes`**, **`guest ok = no`**, **`valid users = jihyo`**, **`veto files = /avatars/temp/`**, **`hosts allow = 127.0.0.1 10.10.10.0/24 192.168.1.0/24 100.85.0.0/16`** (0 ekspos ke internet publik).
- Sentinel NVMe aktif di `/var/www/deepct-ai/storage/app/private/.deepct-nas-sentinel`. Laju baca SMB3 terukur **291,5 MB/s**.

## Queue, Scheduler, & Retensi
- Queue memakai driver `database` (tanpa Redis), `retry_after >= 7260` detik, timeout job CT `7200` detik. Pastikan antrean kosong sebelum `pm2 restart deepct-app` agar prediksi berjalan tidak terputus.
- Retensi otomatis menghapus berkas hasil prediksi setelah masa berlaku berakhir sambil mempertahankan rekaman, bukti (*evidence*), basis data, dan pekerjaan aktif.

## Diagnosis Cepat

```bash
# 1. Cek kesehatan publik lewat Cloudflare Tunnel
curl -fsS https://deepct-ai.com/api/health
curl -fsS https://deepct-ai.com/api/mobile-app/latest

# 2. Cek layanan inti di Raspberry Pi 5 (ssh jihyo@100.85.94.74)
systemctl is-active deepct-web deepct-selfhosted-gateway smbd cloudflared
pm2 status

# 3. Cek kabel Ethernet langsung Raspi <-> TUF (1 = tersambung, 0 = putus/TUF mati)
cat /sys/class/net/eth0/carrier

# 4. Cek layanan GPU di TUF (ssh jihyo-yue@100.85.210.125)
systemctl is-active tomography-ai.service
systemctl --user is-active sinogram-model-server.service
nvidia-smi --query-gpu=name,memory.used,memory.total,temperature.gpu --format=csv,noheader
```

- **Route backend tidak sesuai kode terbaru:** jalankan `php artisan route:clear && php artisan route:cache && pm2 restart deepct-app` (tunggu antrean kosong dulu).
- **Windows lokal PHPUnit berhenti mendadak:** jalankan dengan `php -d opcache.enable_cli=0 vendor/phpunit/phpunit/phpunit`.
- **TUF freeze:** baca log kernel yang direkam di Raspberry Pi `/var/log/tuf-kernel.log`.

## Konfigurasi kredensial worker dan akses browser

Pada Raspi, `AI_WORKER_CREDENTIALS` di `.env` Laravel memetakan origin internal worker (skema, host, dan port, termasuk jalur cadangan yang disetujui) ke kredensial inferensi. Isi peta melalui akses administrasi server. Setelah perubahan konfigurasi, muat ulang cache konfigurasi Laravel dan proses Octane. Entri katalog menyimpan identitas model dan rute prediksinya. Worker terkelola memakai konfigurasi `TUF_INFERENCE_TOKEN`.

Login dan pengajuan akun masing-masing mendapat lima permintaan per IP per menit. Pemulihan kata sandi mendapat lima per sepuluh menit. Laravel mengembalikan HTTP 429 dan `Retry-After` ketika kuota habis. Portal meneruskan header tersebut. Origin browser produksi untuk HTTP dan Reverb adalah `https://deepct-ai.com` dan `https://www.deepct-ai.com`. Klien Android memakai token Sanctum.

Unggahan bobot terkelola memakai rute byte Laravel. Grant sementara terikat pada sesi dan pemilik unggahan. Laravel memeriksa status admin, ukuran potongan dan offset, lalu meneruskan byte ke worker melalui jaringan internal.
