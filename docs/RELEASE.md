# Panduan Rilis, CI/CD GitHub Actions, dan Versi APK (1 Januari 2027)

## Alur Rilis Permanen (GitHub → Raspberry Pi 5)

Seluruh proses rilis aplikasi DeepCT berjalan otomatis melalui **GitHub Actions (Node 24)** pada repositori `mhdvery94-web/DeepCT-Dev` tanpa Vercel dan tanpa ngrok:

1. Kembangkan dan uji perubahan di lokal pada branch `develop`.
2. Jika ada perubahan pada aplikasi mobile (`fe/`), **wajib naikkan versi APK di `fe/pubspec.yaml`** (lihat aturan versi di bawah).
3. Commit pada `develop`, fast-forward `main` ke `develop`, lalu push kedua branch (`git push origin develop` dan `git push origin main`, tanpa `--force`).
4. GitHub Actions otomatis menjalankan dua workflow:
   - **`Next.js Web` (`.github/workflows/web-next.yml`):** `npm ci` → `npm run check && npm test` → `npm audit --omit=dev` → tes Python CPU → build & deploy atomik ke `/var/www/deepct-web` di Raspberry Pi 5 → restart `deepct-web` + health check + retensi 3 rollback terakhir.
   - **`Release` (`.github/workflows/release.yml`):** preflight URL API (`https://api.deepct-ai.com/api`, memblokir URL `ngrok`) + tes Flutter + tes Laravel (MySQL 8) + tes Python CPU → build `app-release.apk` → deploy backend `be/` ke `/var/www/deepct-ai` (backup MariaDB + `migrate --force` + reload PM2 + smoke test) → publikasi GitHub Release `latest` (`brin-neutron-ct.apk`) → publikasi otomatis `deepct-ai-v<version>-build<code>.apk` & `latest.json` ke `/var/www/deepct-ai/storage/app/private/mobile-releases/` (retensi 3 APK terakhir) + verifikasi `GET /api/mobile-app/latest`.

## Aturan Versi APK Android (`fe/pubspec.yaml`)

Mulai 1 Januari 2027, versi APK produksi dimulai dari **`2.0.0+22`** (`versionName = 2.0.0`, `versionCode = 22`). Versi sekarang **`2.1.0+24`**.

| Jenis Perubahan pada `fe/` | Contoh Kenaikan di `fe/pubspec.yaml` | Keterangan |
|---|---|---|
| Rilis aktif saat ini | `2.1.0+24` | Terverifikasi live di `deepct-ai.com/api/mobile-app/latest` & GitHub Release `latest` |
| Perbaikan bug / *patch* | `2.1.1+25`, `2.1.2+26`, ... | Naikkan angka ketiga (`PATCH`) dan selalu tambah `+1` pada `versionCode` |
| Tambah fitur / *minor* | `2.2.0+25`, `2.3.0+26`, ... | Naikkan angka kedua (`MINOR`), reset `PATCH` ke `0`, dan selalu tambah `+1` pada `versionCode` |
| Perubahan besar / *major* | `3.0.0+...` | Naikkan angka pertama (`MAJOR`), reset `MINOR.PATCH` ke `0.0`, dan selalu tambah `+1` pada `versionCode` |

> **Aturan Keras Android:** Angka setelah tanda `+` (`versionCode`) **tidak boleh sama atau turun** pada rilis APK baru agar perangkat Android pengguna bisa memperbarui aplikasi langsung di atas versi sebelumnya tanpa menghapus instalasi lama.
> Perubahan yang hanya menyentuh `fe_web/`, `be/`, atau `docs/` (tidak mengubah `fe/`) tidak perlu menaikkan versi APK.

## Gate & Pemeriksaan Python CPU (`deepct-model-server/`)

Job `Tests (registry/upload CPU)` pada kedua workflow menjalankan pengujian terkunci:

```sh
cd deepct-model-server
python -m pip install --require-hashes -r requirements-cpu.lock
python -m pip check
python -m pytest -q
```

- Dependensi `requirements-cpu.lock` sengaja tidak menyertakan TensorFlow/NVIDIA agar tes unit keamanan `screen_model()` dan kontrak unggah berjalan cepat di runner CPU GitHub.
- Untuk memverifikasi workflow secara lokal: `python -c "import yaml; [yaml.safe_load(open(f)) for f in ('.github/workflows/release.yml', '.github/workflows/web-next.yml')]"` serta tes unit di `.github/tests/`.

## Rollback Cepat di Raspberry Pi 5

- **Web Next.js:** `web-next.yml` otomatis menyimpan hingga 3 direktori rollback (`/var/www/.deepct-web-rollback-*`) dan otomatis memulihkan jika health check gagal.
- **APK Mobile:** `/var/www/deepct-ai/storage/app/private/mobile-releases/` menyimpan hingga 3 APK terakhir; untuk kembali ke versi sebelumnya, cukup ubah `latest.json` menunjuk nama berkas APK sebelumnya.
- **Backend & DB:** `release.yml` otomatis membuat dump MariaDB ke `/var/www/deepct-ai/storage/backups/db-*.sql.gz` (retensi 7 dump) sebelum setiap `php artisan migrate --force`.
