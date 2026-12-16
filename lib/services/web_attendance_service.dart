import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/attendance_record.dart';

class WebAttendanceService {
  static const _storageKey = 'gps_attendance_web_records';

  static Future<void> insertRecord(AttendanceRecord record) async {
    final prefs = await SharedPreferences.getInstance();
    final records = await getAllRecords();
    final nextId = records.isEmpty
        ? 1
        : (records.map((item) => item.id ?? 0).reduce((a, b) => a > b ? a : b) +
            1);
    records.insert(
        0,
        AttendanceRecord(
          id: nextId,
          type: record.type,
          timestamp: record.timestamp,
          dateLabel: record.dateLabel,
          timeLabel: record.timeLabel,
          latitude: record.latitude,
          longitude: record.longitude,
          accuracy: record.accuracy,
          altitude: record.altitude,
          heading: record.heading,
          address: record.address,
          imagePath: record.imagePath,
          employeeId: record.employeeId,
          employeeName: record.employeeName,
          hasPermit: record.hasPermit,
          lateMinutes: record.lateMinutes,
          earlyLeaveMinutes: record.earlyLeaveMinutes,
          statusLabel: record.statusLabel,
          statusCode: record.statusCode,
          validity: record.validity,
        ));
    await prefs.setString(
        _storageKey, jsonEncode(records.map((item) => item.toMap()).toList()));
  }

  static Future<List<AttendanceRecord>> getAllRecords() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_storageKey);
    if (raw == null || raw.isEmpty) return [];

    final decoded = jsonDecode(raw) as List<dynamic>;
    return decoded
        .map((item) =>
            AttendanceRecord.fromMap(Map<String, dynamic>.from(item as Map)))
        .toList();
  }

  static Future<void> deleteRecord(int id) async {
    final prefs = await SharedPreferences.getInstance();
    final records = await getAllRecords();
    records.removeWhere((item) => item.id == id);
    await prefs.setString(
        _storageKey, jsonEncode(records.map((item) => item.toMap()).toList()));
  }

  static Future<void> clearRecords() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_storageKey);
  }

  static Future<AttendanceRecord?> getTodayRecordByType(
      String type, String dateLabel) async {
    final records = await getAllRecords();
    for (final record in records) {
      if (record.type == type && record.dateLabel == dateLabel) return record;
    }
    return null;
  }
}
