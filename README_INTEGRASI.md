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
- Watermark menampilkan desa/kelurahan, kecamatan, kabupaten/kota, dan provinsi jika data tersedia dari layanan reverse geocoding.
- Pada Web, pencarian desa menggunakan OpenStreetMap Nominatim dan pencarian kecamatan memakai BigDataCloud sebagai fallback; keduanya menerima koordinat GPS. Pada Android, pencarian menggunakan layanan geocoding perangkat.
- Riwayat Web disimpan di penyimpanan lokal browser. Data hanya tersedia pada browser dan perangkat yang sama; menghapus data situs/browser juga menghapus riwayat tersebut.
- Pada Android, lokasi diperbarui tepat sebelum foto disimpan dan absensi ditolak jika Android menandai koordinat sebagai mock. Browser tidak menyediakan pemeriksaan mock GPS yang tepercaya; validasi absensi Web perlu dilakukan lagi pada server untuk penggunaan produksi.
- Menu ikon kalender pada dashboard membuka pengajuan izin sakit/keperluan lain dengan tanggal, keterangan, serta lampiran PDF/JPG/PNG (maksimal 2 MB). Pengajuan disimpan lokal di perangkat/browser dan belum terkirim atau disetujui admin; data Web dapat hilang jika data situs browser dihapus.

## Cara Integrasi ke Proyek Field Visit yang Sudah Ada
1. Salin folder `lib/models`, `lib/services`, `lib/widgets`, dan `lib/screens` ke dalam folder `lib/` proyek Flutter Anda.
2. Tambahkan dependencies dari `pubspec.yaml` ke `pubspec.yaml` proyek Anda, lalu jalankan `flutter pub get`.
3. Tambahkan izin `CAMERA`, `ACCESS_FINE_LOCATION`, dan `ACCESS_COARSE_LOCATION` dari `android_config/AndroidManifest_permissions.xml` ke `android/app/src/main/AndroidManifest.xml`.
4. Panggil `Navigator.push(context, MaterialPageRoute(builder: (_) => const AttendanceDashboardScreen()))` dari tombol menu aplikasi Anda.
