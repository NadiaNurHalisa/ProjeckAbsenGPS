import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/leave_request.dart';

class LeaveRequestService {
  static const _storageKey = 'gps_attendance_leave_requests';

  static Future<List<LeaveRequest>> getAll() async {
    final preferences = await SharedPreferences.getInstance();
    final storedValue = preferences.getString(_storageKey);
    if (storedValue == null || storedValue.isEmpty) return [];

    final decoded = jsonDecode(storedValue);
    if (decoded is! List) {
      throw const FormatException('Data riwayat izin tidak valid.');
    }

    return decoded
        .map((item) => LeaveRequest.fromMap(
              Map<String, dynamic>.from(item as Map),
            ))
        .toList();
  }

  static Future<void> save(LeaveRequest request) async {
    final preferences = await SharedPreferences.getInstance();
    final requests = await getAll();
    requests.insert(0, request);
    final saved = await preferences.setString(
      _storageKey,
      jsonEncode(requests.map((item) => item.toMap()).toList()),
    );
    if (!saved) {
      throw StateError('Penyimpanan lokal menolak data pengajuan izin.');
    }
  }

  static Future<void> updateStatus({
    required String id,
    required String status,
  }) async {
    final preferences = await SharedPreferences.getInstance();
    final requests = await getAll();
    final index = requests.indexWhere((item) => item.id == id);
    if (index == -1) return;

    final current = requests[index];
    requests[index] = LeaveRequest(
      id: current.id,
      reason: current.reason,
      details: current.details,
      startDate: current.startDate,
      endDate: current.endDate,
      createdAt: current.createdAt,
      attachmentName: current.attachmentName,
      attachmentMimeType: current.attachmentMimeType,
      attachmentBase64: current.attachmentBase64,
      employeeId: current.employeeId,
      employeeName: current.employeeName,
      status: status,
    );

    final saved = await preferences.setString(
      _storageKey,
      jsonEncode(requests.map((item) => item.toMap()).toList()),
    );
    if (!saved) {
      throw StateError('Penyimpanan lokal menolak perubahan status izin.');
    }
  }
}
