import 'dart:typed_data';

import 'package:intl/intl.dart';

import '../models/attendance_record.dart';
import 'api_service.dart';

class AttendanceApiService {
  static Future<Map<String, dynamic>> submit({
    required String accessToken,
    required AttendanceRecord record,
    required String imageData,
  }) {
    return ApiService.post(
      '/absensi',
      token: accessToken,
      body: {
        'type': record.type,
        'recordedAt':
            DateTime.parse(record.timestamp).toUtc().toIso8601String(),
        'latitude': record.latitude,
        'longitude': record.longitude,
        'accuracy': record.accuracy,
        'altitude': record.altitude,
        'heading': record.heading,
        'address': record.address,
        'imageData': imageData,
      },
    );
  }

  static Future<List<AttendanceRecord>> getRecords({
    required String accessToken,
    bool includeImages = false,
  }) async {
    final response = await ApiService.get(
      '/attendance/records',
      token: accessToken,
      queryParameters: {'includeImages': '$includeImages'},
    );
    final records = response['records'];
    if (records is! List) {
      throw const ApiException('Daftar absensi dari server tidak valid.');
    }
    return records.whereType<Map<String, dynamic>>().map(_parseRecord).toList();
  }

  static Future<String> getPhoto({
    required String accessToken,
    required int recordId,
  }) async {
    final response = await ApiService.get(
      '/attendance/records/$recordId/photo',
      token: accessToken,
    );
    final imageData = response['imageData'];
    if (imageData is! String ||
        !imageData.startsWith('data:image/') ||
        !imageData.contains(',')) {
      throw const ApiException('Foto absensi dari server tidak valid.');
    }
    return imageData;
  }

  static Future<Map<String, dynamic>> deleteRecord({
    required String accessToken,
    required int recordId,
  }) {
    return ApiService.delete(
      '/attendance/records/$recordId',
      token: accessToken,
    );
  }

  static Future<Uint8List> downloadMonthlyDocx({
    required String accessToken,
    required String month,
    String? unitCode,
    String? employeeId,
  }) {
    return ApiService.getBytes(
      '/admin/rekap-bulanan/export',
      token: accessToken,
      queryParameters: {
        'bulan': month,
        if (unitCode != null && unitCode != 'all') 'unitCode': unitCode,
        if (employeeId != null) 'employeeId': employeeId,
      },
    );
  }

  static Future<Uint8List> downloadMonthlyEmployeeDocsZip({
    required String accessToken,
    required String month,
    String? unitCode,
    String? employeeId,
  }) {
    return ApiService.getBytes(
      '/admin/rekap-bulanan/zip-docx',
      token: accessToken,
      queryParameters: {
        'bulan': month,
        if (unitCode != null && unitCode != 'all') 'unitCode': unitCode,
        if (employeeId != null) 'employeeId': employeeId,
      },
    );
  }

  static Future<Uint8List> downloadMonthlyPhotosZip({
    required String accessToken,
    required String month,
    String? unitCode,
    String? employeeId,
  }) {
    return ApiService.getBytes(
      '/admin/rekap-bulanan/zip-foto',
      token: accessToken,
      queryParameters: {
        'bulan': month,
        if (unitCode != null && unitCode != 'all') 'unitCode': unitCode,
        if (employeeId != null) 'employeeId': employeeId,
      },
    );
  }

  static AttendanceRecord _parseRecord(Map<String, dynamic> json) {
    final recordedAt = DateTime.tryParse(json['recordedAt'] as String? ?? '');
    if (recordedAt == null) {
      throw const FormatException('Waktu absensi dari server tidak valid.');
    }
    final jakartaTime = recordedAt.toUtc().add(const Duration(hours: 7));
    final imageData = json['imageData'];
    return AttendanceRecord(
      id: (json['id'] as num?)?.toInt(),
      type: json['type'] as String,
      timestamp: recordedAt.toIso8601String(),
      dateLabel: DateFormat('EEEE, dd MMMM yyyy').format(jakartaTime),
      timeLabel: DateFormat('HH:mm').format(jakartaTime),
      latitude: (json['latitude'] as num).toDouble(),
      longitude: (json['longitude'] as num).toDouble(),
      accuracy: (json['accuracy'] as num).toDouble(),
      altitude: (json['altitude'] as num?)?.toDouble() ?? 0,
      heading: (json['heading'] as num?)?.toDouble(),
      address: json['address'] as String? ?? '',
      imagePath: imageData as String? ?? '',
      employeeId: json['email'] as String? ?? '${json['employeeId'] ?? ''}',
      employeeName: json['employeeName'] as String? ?? '',
      unitName: json['unitName'] as String? ?? json['office'] as String?,
      hasPermit: json['hasPermit'] as bool? ?? false,
      lateMinutes: (json['lateMinutes'] as num?)?.toInt(),
      earlyLeaveMinutes: (json['earlyLeaveMinutes'] as num?)?.toInt(),
      statusLabel: json['statusLabel'] as String?,
      statusCode: (json['statusCode'] as num?)?.toInt(),
      validity: json['validity'] as String? ?? 'VALID',
    );
  }
}
