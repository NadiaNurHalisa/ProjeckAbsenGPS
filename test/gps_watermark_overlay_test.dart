import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gps_attendance_app/services/location_service.dart';
import 'package:gps_attendance_app/widgets/gps_watermark_overlay.dart';

void main() {
  testWidgets('watermark includes attendance details and status', (
    tester,
  ) async {
    const status = 'Terlambat 75 menit - Terlambat masuk kerja tanpa ijin';
    final location = LocationDataResult(
      latitude: -6.75488,
      longitude: 111.035217,
      accuracy: 128,
      altitude: 0,
      shortTitle: 'Pati',
      fullAddress: 'Jalan Supriyadi, Kecamatan Pati, Kabupaten Pati, Indonesia',
      village: '',
      district: 'Pati',
      regency: 'Pati',
      province: 'Jawa Tengah',
      country: 'Indonesia',
      postalCode: '59114',
      road: 'Jalan Supriyadi',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 360,
            height: 480,
            child: Stack(
              fit: StackFit.expand,
              children: [
                const ColoredBox(color: Colors.blueGrey),
                GpsWatermarkOverlay(
                  location: location,
                  heading: null,
                  dateText: 'Senin, 24 Nov 2026',
                  timeText: '08:45',
                  attendanceType: 'CHECK_IN',
                  employeeId: '12345',
                  employeeName: 'Nama Pegawai',
                  statusLabel: status,
                ),
              ],
            ),
          ),
        ),
      ),
    );

    expect(find.text('ABSEN MASUK'), findsOneWidget);
    expect(find.text('08:45 WIB'), findsOneWidget);
    expect(find.textContaining('Jalan Supriyadi'), findsOneWidget);
    expect(find.textContaining('Akurasi 128.0 m'), findsWidgets);
    expect(find.text('Status: $status'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
