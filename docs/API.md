# Kontrak API

Base URL berakhiran `/api`. Sumber route otoritatif:
[`be/routes/api.php`](../be/routes/api.php). Kontrak assistant eksperimental:
[AI_ASSISTANT_API.md](AI_ASSISTANT_API.md); fitur tetap nonaktif secara default.

## Autentikasi dan respons

Login menghasilkan bearer token Sanctum, berlaku tujuh hari. Logout mencabut
token sesi tersebut. Route privat membutuhkan akun aktif dan password yang
sudah diganti; admin route juga memeriksa role. Next.js BFF menambahkan token
cookie di server dan menolak origin asing untuk mutation.

Respons umum: `{success, message?, data, pagination?}`.
Validasi menjawab 422 dengan `errors`; autentikasi 401; role/account 403;
resource tidak ditemukan 404; konflik pekerjaan aktif 409.
Collection umumnya menerima `page`, `per_page`, `search` dan filter status
sesuai controller. Jangan menyamakan semua collection/filter.

## Publik

| Metode | Path | Fungsi |
|---|---|---|
| GET | `/health` | Liveness API |
| POST | `/login` | Email/password, throttle 5/menit/IP |
| POST | `/access-requests` | first_name, last_name, email, institution; phone/reason opsional di API, phone wajib di Next.js |
| POST | `/password-reset-requests` | Email + phone cocok pada akun aktif yang sama; throttle 5/10 menit |
| POST | `/messages/public` | Dukungan umum; throttle 5/10 menit |
| GET | `/news`, `/news/{id}` | Berita terbit dan isi artikel |
| GET | `/news/{id}/image`, `/news/{id}/video` | Media; draft hanya dapat diakses admin |
| GET | `/downloads/predictions/{id}/{kind}` | Unduhan signed results/complete |

Reset publik menerima email dan phone saja. Nomor Indonesia `08...` dan `+628...`
dicocokkan setelah normalisasi format. Tidak cocok/tidak aktif/tanpa telepon:
404 `User not found`. Cocok: 201, permintaan masuk ke inbox administrator.
Password dan token tidak berubah sampai admin memverifikasi kepemilikan dan
melakukan reset; password terbitan wajib diganti. Tidak ada pengiriman OTP/email
otomatis. Approval access request menyalin phone ke akun baru.

## Akun yang login

| Metode | Path | Fungsi |
|---|---|---|
| GET/POST | `/user` (GET), `/logout` (POST) | Profil/sesi |
| GET | `/me/stats`, `/me/activities`, `/me/models` | Dashboard, audit dan model tersedia |
| POST | `/me/models/refresh` | Probe model; throttle 10/menit |
| POST | `/me/password` | Ganti password sendiri |
| POST/DELETE | `/me/avatar` | Foto sendiri |
| GET | `/users/{id}/avatar` | Foto akun, membutuhkan autentikasi |
| GET/POST | `/messages` | Thread dukungan milik sendiri |
| POST | `/messages/read` | Tandai balasan dibaca |
| GET | `/notifications`, `/notifications/unread-count` | Notifikasi sendiri |
| POST | `/notifications/read-all`, `/notifications/{id}/read` | Tandai dibaca |
| DELETE | `/notifications`, `/notifications/{id}` | Hapus notifikasi |

Model yang dilihat researcher tidak memuat worker URL atau kredensial.

## Prediksi

| Metode | Path | Fungsi |
|---|---|---|
| GET/POST | `/predictions` | Daftar sendiri/upload multipart |
| GET/DELETE | `/predictions/{id}` | Detail/hapus sesuai aturan lifecycle |
| POST | `/predictions/{id}/start` | Menjalankan prediksi; web dan mobile memanggilnya otomatis setelah unggahan selesai |
| POST | `/predictions/{id}/rerun` | Perbandingan menggunakan model_id lain |
| GET | `/predictions/{id}/frames` | Daftar frame |
| GET | `/predictions/{id}/frames/{name}/preview` | PNG; size 64–2048, kind=input/output opsional, cache terpisah |
| GET | `/predictions/{id}/evidence/{name}` | Evidence yang tetap tersimpan |
| GET | `/predictions/{id}/download-link` | Signed link, kind=results/complete |
| GET | `/predictions/{id}/download/results`, `/download/complete` dengan prefix ID yang sama | ZIP hasil/sequence lengkap |

Download besar di web diarahkan ke signed API URL lima menit untuk menghindari
batas respons Vercel. API memeriksa kepemilikan, status akun, expiry dan checksum.
Jika base API memakai prefix ingress (contoh `/staging/api`), BFF mempertahankan
prefix pada redirect signed `/api/downloads/...`. Ingress menghapus `/staging`
sebelum validasi Laravel; query signed tidak diubah. Asset Next dan media API
tetap memakai jalurnya masing-masing. Jangan mengubah ingress publik sebelum
uji redirect, byte hasil, signature expired/tampered, image dan video lulus.
Pending/processing dilindungi dari cleanup.
Detail menyertakan file_name, queue_position, estimated_wait_minutes dan status.
Next.js menghapus aksi compare/rerun dari UI; endpoint lama tetap tersedia.

### Upload chunked

| Metode | Path | Fungsi |
|---|---|---|
| POST | `/predictions/uploads` | Buka sesi |
| GET/PATCH/DELETE | `/predictions/uploads/{uploadId}` | Offset/kirim chunk/batalkan |
| POST | `/predictions/uploads/{uploadId}/finalize` | Rakit dan validasi |

Body awal: `total_size`, `filename`, `purpose`.
Purpose default `prediction` wajib `model_id`; `news_video` hanya admin dan
wajib `news_post_id`. Purpose lain ditolak 422. Prediction maksimal 2 GiB;
video maksimal 50 MiB. PATCH multipart memuat `offset` dan `chunk`.
Server mengembalikan `upload_id`, `chunk_size`, `received`, `total_size`.
Gunakan chunk_size server; BFF web membatasi setiap potongan ke 3 MiB.
Client dapat melanjutkan dari offset server. Finalize prediksi tidak langsung
mengantrekan job; Start merupakan permintaan tersendiri yang dikirim web dan mobile begitu unggahan selesai.
API menerima ZIP. Next.js juga menerima banyak `.tif`/`.tiff` lalu membungkusnya
sebagai ZIP STORE; minimal dua frame bernomor, 50 MiB per frame, total arsip
2 GiB. Preview input langsung dibuka sesudah finalize, hasil sesudah completed.

## Administrator: prefix /admin

| Resource | Metode/path relatif |
|---|---|
| Statistik | GET `/stats` |
| Akun | GET/POST `/users`; GET/PUT/DELETE `/users/{id}`; PATCH `/users/{id}/toggle`; POST `/users/{id}/reset-password` |
| Avatar akun | POST/DELETE `/users/{id}/avatar` |
| Model inference | GET/POST `/models`; GET/PUT/DELETE `/models/{id}`; PATCH `/models/{id}/toggle` |
| Katalog/probe | POST `/models/sync`, `/models/{id}/health-check`, `/models/{id}/test` |
| Access request | GET `/access-requests`; POST `/{id}/approve` atau `/{id}/reject` dengan prefix resource; DELETE `/{id}` |
| Berita | GET/POST `/news`; GET/POST/DELETE `/news/{id}`; PATCH `/news/{id}/toggle` |
| Dukungan | GET `/conversations`, `/conversations/{id}`; POST `/{id}/reply`, `/{id}/read`; PATCH/DELETE `/{id}` |
| Aktivitas | GET `/activities`, `/activities/types`, `/users/{id}/activities` |
| Antrean | GET `/queue` |
| Storage | GET `/storage`; POST `/storage/cleanup`; POST `/storage/predictions/{id}/cleanup` |

Model: name, version, endpoint_url, description, auth_token opsional,
verify_tls dan availability. Token write-only; menghilangkannya saat edit
mempertahankan secret. Tidak ada trainer registration.
UI Next.js hanya menyediakan registrasi model manual, tanpa impor katalog dan
tanpa tab prediksi admin. Admin memantau `/admin/queue`.

Berita: title <=200, summary <=500, body <=20000, sort_order, is_published.
Gambar multipart JPEG/PNG/WebP, backend maksimal 4 MiB; picker web membatasi
3 MiB. POST update dipakai agar PHP membaca multipart. `remove_image=1` dan
`remove_video=1` menghapus media masing-masing tanpa mengubah media lain.
Video masuk lewat sesi chunked. Create/Edit article dan Manage media terpisah.

Route training/jobs/datasets/worker/signed weights tidak terdaftar dan
menjawab 404. Struktur database akhir tidak memiliki training tables/kind.
