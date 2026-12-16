import 'leave_request_service.dart';
import '../models/attendance_record.dart';

class AttendanceStatusService {
  static const int _checkInLimitMinutes = 7 * 60 + 30;
  static const int _checkOutLimitMinutes = 16 * 60 + 30;

  static Future<bool> hasApprovedPermitOnDate({
    required String employeeId,
    required String employeeName,
    required DateTime date,
  }) async {
    final requests = await LeaveRequestService.getAll();
    return requests.any((request) {
      final status = request.status.trim().toLowerCase();
      final approved = status == 'disetujui' ||
          status == 'disetujukan' ||
          status == 'approved' ||
          status == 'setuju';
      if (!approved) return false;

      final sameEmployee = (employeeId.isNotEmpty &&
              request.employeeId?.isNotEmpty == true &&
              request.employeeId == employeeId) ||
          (employeeName.isNotEmpty &&
              request.employeeName?.isNotEmpty == true &&
              request.employeeName == employeeName);
      if (!sameEmployee &&
          request.employeeId?.isNotEmpty != true &&
          request.employeeName?.isNotEmpty != true) {
        return false;
      }

      final start = DateTime.tryParse(request.startDate);
      final end = DateTime.tryParse(request.endDate);
      if (start == null || end == null) return false;
      final day = DateTime(date.year, date.month, date.day);
      final startDay = DateTime(start.year, start.month, start.day);
      final endDay = DateTime(end.year, end.month, end.day);
      return !day.isBefore(startDay) && !day.isAfter(endDay);
    });
  }

  static AttendanceStatus calculate({
    required String type,
    required DateTime attendanceTime,
    required bool hasPermit,
  }) {
    final minutes = attendanceTime.hour * 60 + attendanceTime.minute;

    if (type == 'CHECK_IN') {
      if (minutes <= _checkInLimitMinutes) {
        return AttendanceStatus(
          hasPermit: hasPermit,
          statusLabel: 'Tepat Waktu',
          statusCode: 10,
        );
      }

      final lateMinutes = minutes - _checkInLimitMinutes;
      final category = hasPermit
          ? lateMinutes <= 10
              ? 'Terlambat masuk kerja dengan ijin 0-10 menit'
              : 'Terlambat masuk kerja dengan ijin lebih dari 10 menit'
          : lateMinutes <= 10
              ? 'Terlambat masuk kerja tanpa ijin kurang dari 10 menit'
              : 'Terlambat masuk kerja tanpa ijin lebih dari 10 menit';
      return AttendanceStatus(
        hasPermit: hasPermit,
        lateMinutes: lateMinutes,
        statusLabel: 'Terlambat $lateMinutes menit - $category',
        statusCode: 11,
      );
    }

    if (minutes >= _checkOutLimitMinutes) {
      return AttendanceStatus(
        hasPermit: hasPermit,
        statusLabel: 'Sesuai Jam Pulang',
        statusCode: 12,
      );
    }

    final earlyMinutes = _checkOutLimitMinutes - minutes;
    return AttendanceStatus(
      hasPermit: hasPermit,
      earlyLeaveMinutes: earlyMinutes,
      statusLabel: 'Pulang Lebih Awal $earlyMinutes menit',
      statusCode: 13,
    );
  }

  static AttendanceStatus calculateFromRecord(
    AttendanceRecord record,
  ) {
    if (record.statusLabel != null) {
      return AttendanceStatus(
        hasPermit: record.hasPermit,
        lateMinutes: record.lateMinutes,
        earlyLeaveMinutes: record.earlyLeaveMinutes,
        statusLabel: record.statusLabel!,
        statusCode: record.statusCode,
      );
    }
    final time = DateTime.tryParse(record.timestamp);
    if (time == null) {
      final parts = record.timeLabel.split(':');
      if (parts.length < 2) {
        return const AttendanceStatus(statusLabel: 'Status tidak tersedia');
      }
      final hour = int.tryParse(parts[0]) ?? 0;
      final minute = int.tryParse(parts[1]) ?? 0;
      return calculate(
        type: record.type,
        attendanceTime: DateTime(2000, 1, 1, hour, minute),
        hasPermit: record.hasPermit ?? false,
      );
    }
    return calculate(
      type: record.type,
      attendanceTime: time,
      hasPermit: record.hasPermit ?? false,
    );
  }
}

class AttendanceStatus {
  final bool? hasPermit;
  final int? lateMinutes;
  final int? earlyLeaveMinutes;
  final String statusLabel;
  final int? statusCode;

  const AttendanceStatus({
    this.hasPermit,
    this.lateMinutes,
    this.earlyLeaveMinutes,
    this.statusCode,
    required this.statusLabel,
  });
}
