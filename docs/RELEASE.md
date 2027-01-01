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

Mulai 1 Januari 2027, versi APK produksi dimulai dari **`2.0.0+22`** (`versionName = 2.0.0`, `versionCode = 22`). Versi sekarang **`2.2.0+25`**. Setiap menaikkan versi, samakan juga `AppVersion` di `fe/lib/services/app_update.dart`; `test/app_update_test.dart` memeriksanya.

| Jenis Perubahan pada `fe/` | Contoh Kenaikan di `fe/pubspec.yaml` | Keterangan |
|---|---|---|
| Rilis aktif saat ini | `2.2.0+25` | Pesan dua bahasa dan pemberitahuan versi baru |
| Perbaikan bug / *patch* | `2.2.1+26`, `2.2.2+27`, ... | Naikkan angka ketiga (`PATCH`) dan selalu tambah `+1` pada `versionCode` |
| Tambah fitur / *minor* | `2.3.0+26`, `2.4.0+27`, ... | Naikkan angka kedua (`MINOR`), reset `PATCH` ke `0`, dan selalu tambah `+1` pada `versionCode` |
| Perubahan besar / *major* | `3.0.0+...` | Naikkan angka pertama (`MAJOR`), reset `MINOR.PATCH` ke `0.0`, dan selalu tambah `+1` pada `versionCode` |

> **Aturan Keras Android:** Angka setelah tanda `+` (`versionCode`) **tidak boleh sama atau turun** pada rilis APK baru.
> Perubahan yang hanya menyentuh `fe_web/`, `be/`, atau `docs/` (tidak mengubah `fe/`) tidak perlu menaikkan versi APK.

## Kunci Rilis APK

Android hanya memasang pembaruan di atas aplikasi lama kalau **tanda tangannya sama**. APK sampai build 24 ditandatangani kunci debug yang dibuat baru di setiap build GitHub, jadi ketiga APK yang pernah terbit (build 22, 23, 24) memiliki sertifikat berbeda dan pengguna harus menghapus aplikasi lama dulu.

`release.yml` memakai kunci tetap kalau dua GitHub Secrets ini terisi:

| Secret | Isi |
|---|---|
| `ANDROID_KEYSTORE_BASE64` | Berkas keystore PKCS12 dalam base64, alias `deepct` |
| `ANDROID_KEYSTORE_PASSWORD` | Sandi keystore |

- Kalau belum terisi, build tetap jalan dengan kunci debug dan workflow memberi peringatan.
- Kuncinya disimpan user di luar repositori. Jangan memasukkannya ke Git atau dokumen. Kalau hilang, pengguna harus menghapus aplikasi lama lagi.
- SHA-256 sertifikat kunci tetap: `93:CC:21:B9:68:46:AB:04:F9:E0:51:34:C7:42:6B:B2:A1:9E:9A:BE:43:9A:EA:1B:9E:02:F8:80:38:48:EC:61`. Cocokkan dengan `apksigner verify --print-certs` pada APK yang terbit.

## Tanggal Versi dan Pemberitahuan

- `updated_at` di `latest.json` adalah tanggal versi itu pertama terbit. Push yang tidak menaikkan `versionCode` menerbitkan ulang APK-nya, tetapi tanggal dan catatan rilisnya tidak berubah.
- Setelah APK terbit, `release.yml` menjalankan `php artisan mobile-app:announce`. Perintah ini aman diulang.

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
