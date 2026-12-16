# Modul Absensi Foto GPS (Flutter Android)

Modul ini dirancang agar dapat langsung dijalankan sebagai aplikasi mandiri maupun diintegrasikan ke dalam proyek Flutter **Field Visit Bank** yang sudah ada.

## Struktur Folder
- `lib/main.dart`: Entry point aplikasi (bisa langsung memanggil `AttendanceDashboardScreen()` dari menu proyek lama Anda).
- `lib/models/attendance_record.dart`: Model data absensi (Check In/Out, koordinat, akurasi, elevasi, kompas, alamat, path foto).
- `lib/services/location_service.dart`: Pembacaan GPS presisi tinggi (`geolocator`) + konversi koordinat ke nama wilayah/alamat (`geocoding`) + format arah kompas.
- `lib/services/database_service.dart`: Penyimpanan riwayat absensi lokal menggunakan `sqflite`.
- `lib/widgets/gps_watermark_overlay.dart`: Tampilan overlay real-time di layar kamera (Latitude/Longitude, Elevasi mdpl, Akurasi meter, Kompas derajat, Nama Wilayah, Alamat Lengkap, serta Tanggal & Jam).
- `lib/screens/camera_attendance_screen.dart`: Kamera langsung dalam aplikasi (`camera` package, tanpa akses galeri) yang membakar (burn-in) watermark GPS ke file gambar saat tombol shutter ditekan.
- `lib/screens/attendance_dashboard_screen.dart`: Halaman utama dengan kartu status Hadir/Pulang, tombol Check In & Check Out, serta daftar riwayat lengkap dengan pratinjau foto watermark.

## Keterangan Wilayah dan Penyimpanan Web
- Kamera dan GPS Web memerlukan secure context: HTTPS dengan sertifikat yang dipercaya browser, atau `localhost` pada komputer yang menjalankan server. Alamat HTTP dengan IP LAN (misalnya `http://192.168.x.x`) tidak dapat mengakses kamera; gunakan HTTPS untuk membuka aplikasi dari perangkat lain.
- Watermark menampilkan desa/kelurahan, kecamatan, kabupaten/kota, dan provinsi jika data tersedia dari layanan reverse geocoding.
- Pada Web, pencarian desa menggunakan OpenStreetMap Nominatim dan pencarian kecamatan memakai BigDataCloud sebagai fallback; keduanya menerima koordinat GPS. Pada Android, pencarian menggunakan layanan geocoding perangkat.
- Setelah login, foto dan data absensi dikirim ke API Flask dan disimpan pada database serta folder foto server. Salinan Web lokal hanya dipakai sebagai cache; data server menjadi sumber rekap admin.
- Pada Web melalui HTTP di jaringan lokal, token sesi disimpan di penyimpanan browser karena Web Crypto (yang dipakai secure storage) mensyaratkan HTTPS. Gunakan HTTPS untuk deployment produksi.
- Sebelum kamera dibuka dan sebelum foto diambil, aplikasi memeriksa izin GPS, mock GPS Android, akurasi maksimal 300 m, dan radius maksimal 100 m dari unit pegawai. Flask menghitung ulang jarak Haversine sebelum menyimpan data/foto. Browser tidak menyediakan pemeriksaan mock GPS yang tepercaya.
- Daftar unit dicache selama aplikasi berjalan. Saat membuka kamera, pencarian alamat ditunda agar kamera lebih cepat tampil; lokasi dan alamat diperiksa kembali saat foto diambil. Foto ber-watermark ditampilkan sebagai pratinjau lebih dulu: **Hapus** membuang pratinjau yang belum dikirim, sedangkan **Simpan Absen** mengirimnya ke server.
- Menu ikon kalender pada dashboard membuka pengajuan izin sakit/keperluan lain dengan tanggal, keterangan, serta lampiran PDF/JPG/PNG (maksimal 2 MB). Pengajuan disimpan lokal di perangkat/browser dan belum terkirim atau disetujui admin; data Web dapat hilang jika data situs browser dihapus.

## Akun, Unit, dan Geofence
- Pendaftaran mandiri membuat akun `PENDING`; admin harus memilih unit penugasan dan menekan ACC agar status menjadi `ACTIVE`. Akun aktif hanya dapat absen pada unit yang dipilih. Admin awal dibuat melalui `BOOTSTRAP_ADMIN_EMAIL` dan `BOOTSTRAP_ADMIN_PASSWORD`; jangan menyimpan password tersebut di source control.
- Pegawai dapat menghapus absensi miliknya dari detail riwayat untuk mengulang absen; penghapusan menghapus data dan foto server. Menghapus Check In sekaligus menghapus Check Out, menghentikan sesi, dan menghapus jejak lokasi pada tanggal tersebut. Menghapus Check Out saja membuka ulang sesi pulang.
- Daftar 18 unit dan koordinatnya didefinisikan di `LOKASI_UNIT` dalam `app.py` dan disajikan melalui `GET /api/units`. Radius tiap unit 100 m; akurasi GPS di atas 300 m ditolak. Flask juga menyimpan foto final ke `PHOTO_STORAGE_DIR` (default: `data/attendance_photos`) dan menyimpan kode status: `10` masuk tepat waktu, `11` masuk terlambat, `12` pulang sesuai jam, `13` pulang lebih awal.
- Pemantauan lokasi baru dimulai setelah absensi masuk berhasil tersimpan di server, direkam tiap 15 menit pada 07:30–16:30 WIB, dan berhenti saat absensi pulang, jam kerja berakhir, atau logout. Admin melihatnya pada tab **Pantau Lokasi**, terpisah dari **Rekap Absensi**.
- Admin dapat mengetuk baris **Rekap Absensi** untuk melihat foto watermark, keterangan, koordinat, status, dan validitas. Hanya absensi yang lolos geofence yang disimpan, sehingga foto tersimpan bertanda `VALID`; absensi yang ditolak sebagai `NON VALID` tidak disimpan sebagai bukti.
- Pada **Rekap Absensi**, pilih unit unduhan bulanan lalu buka bulan yang diinginkan. Admin dapat mengunduh satu DOCX gabungan, ZIP yang berisi satu dokumen DOCX per pegawai (dalam folder unit/nama pegawai), atau ZIP foto yang dikelompokkan dengan cara serupa. Setiap DOCX memuat nama, unit, tanggal, jam masuk/pulang, keterlambatan, keterangan status, dan validitas. ZIP dokumen mencakup pegawai yang memiliki absensi pada bulan/filter tersebut. Filter unit berlaku untuk unduhan bulanan. Endpoint adminnya adalah `GET /api/admin/rekap-bulanan/export?bulan=YYYY-MM&unitCode=KODE`, `GET /api/admin/rekap-bulanan/zip-docx?bulan=YYYY-MM&unitCode=KODE`, dan `GET /api/admin/rekap-bulanan/zip-foto?bulan=YYYY-MM&unitCode=KODE`; semuanya hanya dapat diakses admin dan juga mendukung filter `employeeId`. Unduhan DOCX menggunakan `python-docx` dari `requirements.txt`.

## Menjalankan dan Merilis
- Pengembangan lokal: jalankan `start_api.bat`; Flask lokal memakai `debug=False` secara default. Untuk production, gunakan WSGI melalui `Procfile` (`gunicorn --bind 0.0.0.0:$PORT app:app`) dan pasang `requirements.txt`.
- Atur `DATABASE_PATH`, `PHOTO_STORAGE_DIR`, `BOOTSTRAP_ADMIN_ID` (atau `BOOTSTRAP_ADMIN_EMAIL` untuk akun lama), `BOOTSTRAP_ADMIN_PASSWORD`, dan `CORS_ORIGINS` melalui environment variable. ID admin dibuat saat belum ada akun dengan ID tersebut; pengaturan bootstrap tidak mereset password akun yang sudah ada. Database dan folder foto harus berada di persistent storage, serta dicadangkan rutin bersama-sama.
- Buat arsip konsisten database + foto dengan `python backup_attendance.py`; atur `BACKUP_DIR` ke lokasi backup terpisah/off-site. Jadwalkan perintah ini harian lewat Task Scheduler (Windows) atau cron (Linux), lalu uji pemulihan arsip secara berkala.
- Build Android release wajib memakai URL HTTPS server produksi, bukan alamat emulator/lokal:
  `flutter build apk --release --dart-define=API_BASE_URL=https://<domain-api>/api`
  atau `flutter build appbundle --release --dart-define=API_BASE_URL=https://<domain-api>/api`. Build Web yang disajikan dari Flask menggunakan origin yang sama; deployment Web production harus HTTPS.
- Pegawai: login dengan ID Pegawai pada akun `ACTIVE` (akun lama masih dapat memakai email login yang terdaftar), pastikan izin lokasi aktif, pilih **Absen Pagi** atau **Absen Sore**, dan lakukan foto di dalam radius unit. Admin: atur password bootstrap, pantau **Permintaan Akun**, pastikan unit sebelum ACC, lalu gunakan **Rekap Absensi** untuk Excel/ZIP dan **Pantau Lokasi** untuk jejak pergerakan.

## Cara Integrasi ke Proyek Field Visit yang Sudah Ada
1. Salin folder `lib/models`, `lib/services`, `lib/widgets`, dan `lib/screens` ke dalam folder `lib/` proyek Flutter Anda.
2. Tambahkan dependencies dari `pubspec.yaml` ke `pubspec.yaml` proyek Anda, lalu jalankan `flutter pub get`.
3. Tambahkan izin `CAMERA`, `ACCESS_FINE_LOCATION`, dan `ACCESS_COARSE_LOCATION` dari `android_config/AndroidManifest_permissions.xml` ke `android/app/src/main/AndroidManifest.xml`.
4. Panggil `Navigator.push(context, MaterialPageRoute(builder: (_) => const AttendanceDashboardScreen()))` dari tombol menu aplikasi Anda.
