# QA Prediksi DeepCT - 2026-12-23

## Ringkasan

Pemeriksaan ini memakai data agregat produksi untuk dua akun researcher yang
disebutkan operator, tanpa menampilkan atau mencatat isi berkas, token, maupun
password. Atas permintaan operator, pasangan TIFF contoh dikirim ke worker
model produksi untuk membandingkan jalur; tidak ada record/job aplikasi baru
dibuat.

Dalam 24 jam terakhir ada 6 job dan semuanya selesai. Rata-rata waktu kerja
worker gabungan 4 menit 21.5 detik; rata-rata antrean 7 menit 59 detik. Sejak
record dibuat sampai selesai, rata-ratanya sekitar 12 menit 21 detik, belum
termasuk waktu unggah. Pengukuran 30 hari memberi rata-rata worker 6 menit
17 detik dan antrean 4 menit 56 detik.

Jalur normal model dikonfigurasi berurutan: kabel LAN Pi-TUF, Wi-Fi, lalu
NetBird. Ketiga jalur menjawab HTTP 200 saat diuji. URL registry model
kanonis memakai alamat NetBird; `WorkerRequest` menyusun kandidat sesuai
prioritas tersebut dan pindah jalur hanya jika koneksi TCP gagal.

## Angka produksi

Rentang query: 24 jam dan 30 hari sebelum waktu query database
2026-12-23 00:18 WIB. Hanya record berstatus `completed` dengan durasi positif
yang masuk hitungan rata-rata. Waktu database tersimpan UTC; untuk menghindari
ambiguitas, angka durasi ditulis sebagai elapsed time.

| Akun | Sampel 24 jam | Worker rata-rata | Antrean rata-rata | Record dibuat -> selesai |
|---|---:|---:|---:|---:|
| Akun John | 2 | 2m 29.5s | 5m 08s | 7m 37.5s |
| Akun Researcher | 4 | 5m 17.5s | 9m 24.8s | 14m 42.3s |
| Gabungan | 6 | 4m 21.5s | 7m 59.2s | 12m 20.7s |

| Akun | Sampel 30 hari | Worker rata-rata | Rentang worker | Antrean rata-rata | Rata-rata output |
|---|---:|---:|---:|---:|---:|
| Akun John | 7 | 4m 59.7s | 18s - 28m 39s | 2m 04.4s | 197 frame |
| Akun Researcher | 12 | 7m 02.8s | 17s - 36m 15s | 7m 18.3s | 316 frame |
| Gabungan | 19 | 6m 17.5s | 17s - 36m 15s | 4m 55.6s | 272 frame |

Semua 19 job dalam rentang 30 hari berstatus selesai; tidak ada yang gagal atau
masih processing pada query ini. Rasio agregat durasi worker terhadap output
sekitar 1.39 detik/frame, bukan pengukuran inferensi GPU murni. Sampel 24 jam
masih kecil, sehingga rata-rata akun dapat berubah banyak.

`processing_time_seconds` diukur saat job mulai berjalan dan mencakup alur
kerja job, bukan waktu tunggu antrean atau unggah. Antrean dihitung terpisah
dari `created_at` ke `processing_started_at`. Karena itu angka "record dibuat
-> selesai" tetap belum mencakup durasi upload browser/mobile.

## Jalur komunikasi yang teramati

1. Mobile memakai `https://api.deepct-ai.com/api`; website mengakses API melalui
   Next.js BFF dan konfigurasi `LARAVEL_API_BASE_URL`.
2. Domain publik melewati Cloudflare Tunnel pada Pi menuju layanan self-hosted
   Pi. API dan MariaDB berada di Pi; health check API publik dan lokal lulus.
3. Laravel membuat job pada queue. Untuk model aktif `Ginet TCD Revisi`, URL
   registry kanonis adalah `http://100.85.210.125:8000`.
4. Runtime production `WorkerRequest` membentuk urutan kandidat aktual:
   `http://10.10.10.1:8000` (Ethernet langsung),
   `http://192.168.1.136:8000` (Wi-Fi), lalu
   `http://100.85.210.125:8000` (NetBird).
   Pi memiliki route masing-masing melalui `eth0`, `wlan0`, dan `wt0`.
5. Backend mengirim pasangan TIFF ke worker TUF dan menerima TIFF hasil kembali
   ke storage/database Pi. Request worker memakai autentikasi bearer; token
   tidak dicatat dalam dokumen ini.

Semua tiga alamat worker menjawab HTTP 200 dari Pi. Model health root bukan
permintaan prediksi dan waktu respons 145-152 ms yang terukur bukan waktu
inferensi. Failover URL aman hanya untuk kegagalan koneksi TCP; sesudah request
tersambung, error HTTP atau respons yang hilang tidak otomatis dipindahkan ke
jalur lain untuk menghindari prediksi ganda.

Kabel langsung terhubung, tetapi link TUF bernegosiasi pada 100 Mb/s. Ini dapat
membatasi transfer data besar: transfer 300 MiB satu arah memerlukan minimum
teoretis sekitar 25 detik, belum termasuk overhead. API menerima arsip unggahan
besar secara chunked; worker inferensi menerima pasangan TIFF, masing-masing
dengan batas 50 MiB. Ukuran arsip 300 MB saja tidak menentukan lama prediksi.

## Benchmark tiga jalur dengan data Example

Sumber: `E:\audit-brin\Example\Example\Sample Block Machine 2deg`. Folder
berisi 10 TIFF berindeks 0051, 0053, ..., 0069, total 20,974,980 byte.
Benchmark mengirim pasangan frame 0051/0053 (masing-masing 2,097,498 byte)
dengan model `Ginet TCD Revisi`, satu warm-up per jalur lalu tiga pengukuran
serial per jalur. Setiap respons sukses adalah TIFF 2,097,408 byte dengan
SHA-256 yang sama pada semua jalur. Request memakai Laravel `WorkerRequest`
dan token model tersimpan, tetapi dipaksa ke satu alamat jalur tiap kali agar
hasilnya tidak berpindah otomatis.

| Jalur | Total request rata-rata | Median | Worker total rata-rata | Inferensi rata-rata | Estimasi 10 request |
|---|---:|---:|---:|---:|---:|
| Ethernet langsung | 733.10 ms | 733.07 ms | 189.04 ms | 169.92 ms | 7.33 s |
| Wi-Fi | 796.62 ms | 699.52 ms | 194.20 ms | 174.71 ms | 7.97 s (median 7.00 s) |
| NetBird | 732.40 ms | 723.56 ms | 187.37 ms | 168.55 ms | 7.32 s (median 7.24 s) |

Rentang hasil tiga request: Ethernet 733.02-733.20 ms, Wi-Fi
670.60-1,019.74 ms, dan NetBird 665.30-808.35 ms. Satu pengukuran Wi-Fi
menyebabkan rata-ratanya lebih tinggi; sampel kecil ini tidak membuktikan
NetBird lebih cepat dari kabel. Seluruh 9/9 pengukuran mendapat HTTP 200,
`Content-Type: image/tiff`, dan route GPU `primary-internal-gpu0`.

Untuk 10 TIFF berindeks ganjil ini, pipeline aplikasi akan membuat 9 frame
di antara input dan melakukan 1 request validasi hold-out, total sekitar
10 request model. Kolom estimasi mengalikan waktu request terukur dengan 10;
ini estimasi bagian komunikasi + worker untuk input pair serupa, bukan uji
end-to-end Laravel. Belum termasuk upload, antrean, ekstraksi, baca/tulis
storage, dan pembaruan database. Tiap estimate berada sekitar 7-8 detik pada
sampel ini; ukuran dan jumlah frame pada dataset lain bisa mengubahnya banyak.

## Pemeriksaan yang dijalankan

| Pemeriksaan | Hasil |
|---|---|
| `https://deepct-ai.com/` | PASS, HTTP 200 |
| `https://www.deepct-ai.com/` | PASS, HTTP 200 |
| `https://api.deepct-ai.com/api/health` | PASS, HTTP 200 |
| API lokal Pi `127.0.0.1:8088/api/health` | PASS, HTTP 200 |
| Worker TUF via Ethernet, Wi-Fi, dan NetBird | PASS, HTTP 200 untuk semua kandidat |
| DB statistik 24 jam/30 hari | PASS, read-only dan hanya agregat |
| Benchmark inferensi worker dengan sampel Example | PASS, 9/9 request terukur HTTP 200; output TIFF identik |
| Record/job produksi dan temporary files | Tidak dibuat; dua salinan uji di `/tmp` Pi dihapus dan cleanup diverifikasi |
| PHPUnit `test_upload_queues_a_job` | PASS, 1 test / 7 assertions pada DB test lokal |
| Backend suite terpilih | PARTIAL: 27 kasus mencetak PASS, lalu proses PHP Windows berakhir dengan access violation `0xC0000005`; suite tidak dianggap lulus |
| Python model-server tests | BLOCKED pada Windows: proyek memakai `fcntl` yang hanya tersedia di Unix. TUF staging memakai Python 3.11 tetapi pytest belum terpasang; tidak mengubah environment server untuk memasangnya |
| Job end-to-end Laravel / validasi ilmiah | NOT RUN; benchmark memanggil worker langsung dan tidak membuat record aplikasi. Kesamaan output hanya memeriksa determinisme, bukan validitas ilmiah |

## Rencana QA lanjutan

Sesuai `docs/DEVELOPMENT.md`, `docs/OPERATIONS.md`,
`docs/ARCHITECTURE.md`, `docs/RELEASE.md`, dan
`be/tests/Acceptance/README.md`, jalankan sisa penerimaan hanya pada staging
dengan database, storage, akun, dan input sintetis yang terisolasi:

1. **Preflight:** ambil backup database dan storage staging; pastikan API,
   queue, scheduler, model staging, dan worker health aktif. Jangan gunakan
   seeder/reset atau smoke script terhadap produksi.
2. **Upload web dan mobile:** uji dataset kecil dan arsip 300 MB yang
   berisi TIFF bernomor valid. Ukur upload aktual, pause/resume, finalize,
   preview, dan kegagalan saat offset/format salah. Setiap TIFF yang dikirim ke
   worker harus berada di bawah batas 50 MiB.
3. **Prediksi end-to-end:** gunakan pasangan frame uji yang sama untuk kedua
   client. Catat waktu `created_at`, `processing_started_at`, selesai,
   jumlah input/output, worker route, dan waktu request model. Pastikan output
   TIFF dapat dibaca dan unduhan sesuai jumlah frame.
4. **Performa dan rute:** jalankan minimal tiga pengulangan per kasus secara
   serial; laporkan median dan p95 terpisah untuk upload, antrean, worker, dan
   total. Uji jalur LAN utama dan fallback Wi-Fi/NetBird hanya pada staging.
   Simulasikan koneksi terputus; jangan memutus koneksi atau menghentikan worker
   produksi.
5. **Akses dan pemulihan:** uji kepemilikan researcher, akses admin, token
   worker, signed download, serta restore database/storage staging. Verifikasi
   tidak ada job duplikat saat koneksi putus dan semua progress berakhir
   `completed` atau `failed`, bukan tertinggal `processing`.
6. **Penerimaan:** bandingkan median/p95 dengan baseline di atas dan tetapkan
   target latensi/RPO sebelum memberi status lulus performa. Passing health,
   fixture model, atau tes mock tidak membuktikan kualitas ilmiah; validasi
   hasil CT tetap memerlukan penerimaan researcher terpisah.

## Batasan dan temuan dokumentasi

Benchmark ini mengukur inferensi worker nyata, tetapi bukan job Laravel
end-to-end. Waktu root worker tetap hanya health response dan tidak boleh
dipakai sebagai estimasi prediksi.
`docs/ARCHITECTURE.md` dan bagian produksi `docs/OPERATIONS.md` masih
menggambarkan topologi lama (Vercel/ngrok); runtime yang diperiksa sekarang
menunjukkan web/API self-hosted di Pi dan worker di TUF. Samakan runbook dengan
topologi live sebelum cutover atau uji failover berikutnya.

