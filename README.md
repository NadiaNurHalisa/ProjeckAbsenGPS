# Absensi Foto GPS

Versi hosting yang baru adalah aplikasi web **Next.js** dengan API di aplikasi yang sama dan database **PostgreSQL**. Browser mengirim request ke `/api/...` pada domain website yang sama; tidak ada URL `localhost:5000` yang ditanam di aplikasi produksi. Flutter dan Flask lama tidak diperlukan untuk menjalankan versi Next.js ini.

## Jalankan Next.js secara lokal

Persyaratan: Node.js 20.9 atau lebih baru dan PostgreSQL 14 atau lebih baru.

1. Buat database PostgreSQL lokal bernama `absensi_gps`.
2. Dari PowerShell, masuk ke folder `next-app`, salin `.env.example` menjadi `.env.local`, lalu sesuaikan `DATABASE_URL` dan rahasia bootstrap admin:

```powershell
cd next-app
Copy-Item .env.example .env.local
```

Jangan gunakan contoh password apa adanya.
3. Jalankan:

```powershell
cd next-app
npm install
npm run dev
```

Buka `http://localhost:3000`. Endpoint `http://localhost:3000/api/health` harus mengembalikan `{"status":"ok","database":"connected"}`. Login, pendaftaran, absensi, foto, pengajuan izin, akun, dan jejak lokasi semuanya memakai API pada origin website yang sama.

Admin bootstrap dibuat otomatis pada koneksi pertama jika email belum ada. Isi `BOOTSTRAP_ADMIN_EMAIL` dan `BOOTSTRAP_ADMIN_PASSWORD` bersama-sama. Password wajib 12–128 karakter dengan huruf besar, huruf kecil, angka, dan simbol. Jangan commit `.env.local` atau mengirim kredensial database ke siapa pun.

## Build dan hosting

Deploy direktori `next-app` sebagai aplikasi Node.js (bukan sebagai Flutter Web/static export). Build dan start:

```powershell
npm run build
npm run start
```

Variabel wajib di hosting:

- `DATABASE_URL`: connection string PostgreSQL milik hosting.
- `BOOTSTRAP_ADMIN_EMAIL`
- `BOOTSTRAP_ADMIN_PASSWORD`
- `BOOTSTRAP_ADMIN_NAME` (opsional)

Blueprint [render.yaml](./render.yaml) menyiapkan service Next.js dan PostgreSQL Render. Tinjau harga paket web service dan PostgreSQL pada Render sebelum membuat resource; deploy dapat menimbulkan biaya. Setelah deploy, cek `https://<domain-anda>/api/health`. Gunakan HTTPS agar browser mengizinkan kamera dan GPS.

## Fitur web

- Login, pendaftaran akun pegawai dan persetujuan admin.
- Check In / Check Out dengan foto kamera, watermark waktu dan koordinat, serta validasi GPS oleh browser.
- Penyimpanan foto absensi, data pengguna, pengajuan izin, dan jejak lokasi pada PostgreSQL.
- Rekap admin, pengelolaan pegawai, persetujuan izin, dan tautan lokasi ke Google Maps.
- Sesi login memakai cookie `HttpOnly`, `SameSite=Lax`; browser tidak perlu menyimpan token API.

Browser harus mengizinkan kamera dan lokasi. Pelacakan lokasi browser hanya dapat berjalan ketika halaman aktif; browser tidak menjamin pelacakan saat tab ditutup atau ditangguhkan.

## Batasan kamera dan GPS di browser

- Kamera browser memerlukan izin pengguna dan secure context: HTTPS saat hosting, atau `localhost` saat pengembangan. Ketersediaan kamera belakang/depan bergantung pada perangkat dan browser.
- Lokasi memakai Geolocation API browser. Sumber dan akurasinya bergantung pada perangkat, izin, Wi-Fi/jaringan, dan browser; koordinat tidak selalu berasal dari chip GPS.
- Browser tidak menyediakan deteksi mock-location yang andal seperti Android native. Koordinat browser dapat dipalsukan melalui pengaturan pengembang atau ekstensi; validasi server hanya memeriksa format, rentang, waktu, dan sesi, bukan membuktikan perangkat benar-benar berada di lokasi tersebut. Jangan jadikan lokasi browser sebagai satu-satunya kontrol anti-kecurangan.
- Versi Next.js saat ini belum menggunakan sensor kompas. Data kompas tidak tersedia pada semua browser/perangkat dan izin sensor dapat berbeda-beda.
- Foto dan data absensi pada versi ini dikirim ke API dan PostgreSQL, bukan disimpan di `sqflite` atau hanya di penyimpanan lokal browser.

## Perhatian data dan backend lama

Skema PostgreSQL dibuat otomatis saat API pertama kali dipanggil. Data SQLite di `data/attendance.db` dan data lokal browser **tidak dimigrasikan otomatis**; backup dan rencana migrasi diperlukan sebelum mengganti sistem yang sudah dipakai. Foto absensi dan lampiran izin saat ini disimpan sebagai data base64 di PostgreSQL, jadi siapkan kapasitas database/backup yang sesuai.

`app.py`, direktori Flutter, dan skrip backend lama masih tersimpan sebagai arsip sumber proyek, tetapi tidak dipakai oleh deployment Next.js. Jalankan hanya aplikasi dari `next-app` untuk versi web ini.
