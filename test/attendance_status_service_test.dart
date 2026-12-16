import 'package:flutter_test/flutter_test.dart';
import 'package:gps_attendance_app/services/attendance_status_service.dart';

void main() {
  test('check-in tepat waktu pada 07:30', () {
    final status = AttendanceStatusService.calculate(
      type: 'CHECK_IN',
      attendanceTime: DateTime(2026, 11, 23, 7, 30),
      hasPermit: false,
    );

    expect(status.statusLabel, 'Tepat Waktu');
    expect(status.lateMinutes, isNull);
    expect(status.statusCode, 10);
  });

  test('check-in terlambat tanpa izin lebih dari 10 menit', () {
    final status = AttendanceStatusService.calculate(
      type: 'CHECK_IN',
      attendanceTime: DateTime(2026, 11, 23, 7, 44),
      hasPermit: false,
    );

    expect(status.lateMinutes, 14);
    expect(status.statusCode, 11);
    expect(
      status.statusLabel,
      'Terlambat 14 menit - Terlambat masuk kerja tanpa ijin lebih dari 10 menit',
    );
  });

  test('check-in terlambat dengan izin 0-10 menit', () {
    final status = AttendanceStatusService.calculate(
      type: 'CHECK_IN',
      attendanceTime: DateTime(2026, 11, 23, 7, 35),
      hasPermit: true,
    );

    expect(status.lateMinutes, 5);
    expect(
      status.statusLabel,
      'Terlambat 5 menit - Terlambat masuk kerja dengan ijin 0-10 menit',
    );
  });

  test('check-out menghitung pulang lebih awal', () {
    final status = AttendanceStatusService.calculate(
      type: 'CHECK_OUT',
      attendanceTime: DateTime(2026, 11, 23, 16, 15),
      hasPermit: false,
    );

    expect(status.earlyLeaveMinutes, 15);
    expect(status.statusLabel, 'Pulang Lebih Awal 15 menit');
    expect(status.statusCode, 13);
  });

  test('check-out pada atau setelah 16:30 tepat waktu', () {
    final status = AttendanceStatusService.calculate(
      type: 'CHECK_OUT',
      attendanceTime: DateTime(2026, 11, 23, 16, 30),
      hasPermit: false,
    );

    expect(status.statusLabel, 'Sesuai Jam Pulang');
    expect(status.statusCode, 12);
  });
}
