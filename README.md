# Absensi Foto GPS

## Login, Akun, dan Persetujuan

Login dan data akun sekarang menggunakan Flask API dengan SQLite di server, bukan akun lokal yang tersimpan di browser/perangkat. Akun lokal dari versi lama tidak dimigrasikan otomatis; siapkan admin bootstrap dan daftarkan/buat ulang akun pada backend. Pegawai mendaftar dengan nama, email, Kantor Kas, dan password. Akun berstatus `PENDING` sampai admin menyetujui dari menu **Permintaan**. Admin dapat membuat akun pegawai aktif dari menu **Pegawai**.

Password harus 12-128 karakter dan berisi huruf besar, huruf kecil, angka, serta simbol. Server menyimpan hash password menggunakan Werkzeug `scrypt`; aplikasi menyimpan token sesi pada secure storage perangkat/browser dan mencabut token saat logout.

## Menjalankan Backend Lokal

Gunakan Python 3.9 atau lebih baru. Dari PowerShell di folder proyek:

```powershell
py -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r requirements.txt
$env:BOOTSTRAP_ADMIN_EMAIL = "admin@example.com"
$env:BOOTSTRAP_ADMIN_PASSWORD = "Ganti-Dengan-Password-Unik-12!"
.\.venv\Scripts\python.exe app.py
```

Ganti email dan password contoh dengan nilai rahasia milik admin. Jangan menaruh password admin di source code atau commit. Admin dibuat saat startup pertama jika email tersebut belum ada; password seed wajib memenuhi kebijakan password. Akun admin yang sudah ada tidak diubah otomatis pada startup berikutnya.

SQLite tersimpan di `data/attendance.db` secara default. Lokasi database dapat diganti melalui `DATABASE_PATH`. Jalankan `python -m unittest discover -s server_tests -v` untuk tes endpoint.

## Deploy Backend HTTPS di Render

Konfigurasi Render ada di [render.yaml](./render.yaml). Workspace ini belum terhubung ke GitHub dan belum memiliki alamat publik, jadi file konfigurasi belum membuat server online dengan sendirinya. Render perlu mengakses repository GitHub/GitLab yang berisi proyek ini.

1. Unggah/sinkronkan proyek ke repository GitHub privat, lalu buat akun Render dan hubungkan repository tersebut.
2. Di Render pilih **New > Blueprint**, pilih repository, lalu tinjau konfigurasi `render.yaml`.
3. Isi `BOOTSTRAP_ADMIN_EMAIL` dan `BOOTSTRAP_ADMIN_PASSWORD` saat diminta. Gunakan password acak unik yang memenuhi kebijakan password dan simpan dengan aman.
4. Deploy service `absensi-gps-api`. Setelah status **Live**, buka `https://<nama-service>.onrender.com/api/health`; hasilnya harus `{"status":"ok"}`. Alamat dasar API adalah alamat tersebut ditambah `/api`.
5. Untuk aplikasi Android/Web, gunakan URL yang benar-benar diberikan Render:

```powershell
flutter run --dart-define=API_BASE_URL=https://<nama-service>.onrender.com/api
flutter build web --release --dart-define=API_BASE_URL=https://<nama-service>.onrender.com/api
```

Bangun ulang APK Android dengan argumen `--dart-define` yang sama. Pada produksi, jika Flutter Web memakai domain tersendiri, ubah `CORS_ORIGINS` di Render menjadi origin Web yang persis (misalnya `https://absensi.example.com`, tanpa `/api`) lalu redeploy backend.

**Catatan biaya dan penyimpanan:** blueprint memasang persistent disk 1 GB untuk SQLite. Render menyatakan persistent disk hanya tersedia untuk web service berbayar; tanpa disk, data SQLite dapat hilang saat restart/deploy. Disk ini hanya dapat dipakai satu instance, sehingga konfigurasi sengaja memakai satu worker. Periksa harga yang tampil di Render sebelum menyetujui pembuatan resource. Blueprint tidak menjalankan deployment atau membuat tagihan dengan sendirinya.

## Menjalankan Flutter

- Flutter Web lokal memakai `http://localhost:5000/api` secara default.
- Android emulator memakai `http://10.0.2.2:5000/api` secara default.
- Perangkat Android fisik dan deployment harus memakai URL API yang dapat dijangkau. Untuk deployment gunakan HTTPS:

```powershell
flutter run --dart-define=API_BASE_URL=https://api.example.com/api
```

Set `CORS_ORIGINS` di server ke origin Web yang diizinkan. Server Flask bawaan ditujukan untuk pengembangan; gunakan WSGI server dan HTTPS untuk deployment, serta simpan file SQLite pada storage persisten.

## Pantauan Lokasi

Setelah sesi Check In tersinkron ke server, aplikasi mengirim koordinat tiap 10 menit pada jam kerja WIB (`07:30–16:30`). Check Out menutup sesi di server dan menghentikan pengiriman. Server memvalidasi token, sesi kerja aktif, jam rekaman, rentang koordinat, dan batas interval. Hanya admin dapat membaca jejak melalui menu **Lokasi**, dengan filter tanggal/pegawai dan tautan Google Maps.

Di Android, pelacakan latar belakang memerlukan izin lokasi **Setiap saat** dan notifikasi aktif. Notifikasi permanen menunjukkan pelacakan sedang berjalan. Pelacakan tidak dapat dijamin setelah pengguna melakukan force-stop, perangkat dimatikan, atau sistem operasi menghentikan proses. Optimasi baterai perangkat juga dapat menunda pembaruan. Di Web, secure storage dan lokasi memerlukan konteks aman (HTTPS atau `localhost`); lokasi hanya dapat diambil saat tab aktif dan browser tidak menjamin pelacakan ketika tab ditutup atau ditangguhkan.

Koordinat merupakan data pribadi dan disimpan pada database backend. Akses riwayat dibatasi untuk admin; database saat ini tidak menghapus data otomatis, sehingga kebijakan retensi dan backup perlu ditetapkan sebelum penggunaan produksi.
