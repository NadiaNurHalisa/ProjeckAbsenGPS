import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../models/attendance_record.dart';
import '../services/attendance_api_service.dart';
import '../services/database_service.dart';
import '../services/attendance_status_service.dart';
import '../services/auth_service.dart';
import '../services/geofence_service.dart';
import '../services/location_service.dart';
import '../services/location_trail_service.dart';
import '../services/web_attendance_service.dart';
import '../services/web_download.dart';
import 'camera_attendance_screen.dart';
import 'leave_request_screen.dart';

class AttendanceDashboardScreen extends StatefulWidget {
  final String employeeName;
  final String divisionName;
  final String employeeId;
  final String accessToken;
  final String unitCode;
  final VoidCallback? onLogout;

  const AttendanceDashboardScreen({
    super.key,
    this.employeeName = 'Pegawai Lapangan',
    this.divisionName = 'Field Visit & Operasional',
    this.employeeId = '',
    this.accessToken = '',
    this.unitCode = '',
    this.onLogout,
  });

  @override
  State<AttendanceDashboardScreen> createState() =>
      _AttendanceDashboardScreenState();
}

class _AttendanceDashboardScreenState extends State<AttendanceDashboardScreen>
    with WidgetsBindingObserver {
  List<AttendanceRecord> _records = [];
  final Map<int, Future<String>> _attendancePhotoLookups = {};
  AttendanceRecord? _todayCheckIn;
  AttendanceRecord? _todayCheckOut;
  final ValueNotifier<DateTime> _currentDateTime =
      ValueNotifier<DateTime>(DateTime.now());
  Timer? _timer;
  bool _trackingActive = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _updateDateTime();
    _timer =
        Timer.periodic(const Duration(seconds: 1), (_) => _updateDateTime());
    _loadAttendanceData();
  }

  void _updateDateTime() {
    if (mounted) {
      _currentDateTime.value = DateTime.now();
    }
  }

  Future<void> _loadAttendanceData() async {
    try {
      final jakartaNow = DateTime.now().toUtc().add(const Duration(hours: 7));
      final todayLabel = DateFormat('EEEE, dd MMMM yyyy').format(jakartaNow);
      final all = widget.accessToken.isNotEmpty
          ? await AttendanceApiService.getRecords(
              accessToken: widget.accessToken,
            )
          : kIsWeb
              ? await WebAttendanceService.getAllRecords()
              : await DatabaseService.instance.getAllRecords();
      final checkIn = widget.accessToken.isNotEmpty
          ? null
          : kIsWeb
              ? await WebAttendanceService.getTodayRecordByType(
                  'CHECK_IN', todayLabel)
              : await DatabaseService.instance
                  .getTodayRecordByType('CHECK_IN', todayLabel);
      final checkOut = widget.accessToken.isNotEmpty
          ? null
          : kIsWeb
              ? await WebAttendanceService.getTodayRecordByType(
                  'CHECK_OUT', todayLabel)
              : await DatabaseService.instance
                  .getTodayRecordByType('CHECK_OUT', todayLabel);

      final personalRecords =
          widget.accessToken.isNotEmpty || widget.employeeId.isEmpty
              ? all
              : all
                  .where((record) =>
                      record.employeeId == null ||
                      record.employeeId == widget.employeeId)
                  .toList();
      final personalCheckIn = personalRecords
          .cast<AttendanceRecord?>()
          .firstWhere(
            (record) =>
                record?.type == 'CHECK_IN' && record?.dateLabel == todayLabel,
            orElse: () => null,
          );
      final personalCheckOut = personalRecords
          .cast<AttendanceRecord?>()
          .firstWhere(
            (record) =>
                record?.type == 'CHECK_OUT' && record?.dateLabel == todayLabel,
            orElse: () => null,
          );

      if (mounted) {
        setState(() {
          _records = personalRecords;
          _todayCheckIn = widget.employeeId.isEmpty ? checkIn : personalCheckIn;
          _todayCheckOut =
              widget.employeeId.isEmpty ? checkOut : personalCheckOut;
        });
        await _syncLocationTracking();
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal memuat data absensi: $error')),
      );
    }
  }

  Future<void> _syncLocationTracking() async {
    try {
      if (widget.accessToken.isEmpty) {
        await LocationTrailService.stop();
        return;
      }
      final active = await LocationTrailService.isAttendanceSessionActive(
        accessToken: widget.accessToken,
      );
      if (!active) {
        await LocationTrailService.stop();
        if (mounted && _trackingActive) {
          setState(() => _trackingActive = false);
        }
        return;
      }
      if (!LocationTrailService.isTracking) {
        if (!mounted) return;
        final consented = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('Pelacakan lokasi jam kerja'),
            content: const Text(
              'Setelah absensi masuk berhasil, lokasi perangkat direkam setiap 15 menit pada pukul 07:30–16:30 WIB dan dapat dilihat admin. Di Android, pelacakan latar belakang menampilkan notifikasi permanen. Absensi pulang menghentikan pelacakan.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('Nanti'),
              ),
              ElevatedButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: const Text('Setuju & Lanjut'),
              ),
            ],
          ),
        );
        if (!mounted || consented != true) return;
      }
      await LocationTrailService.start(
        accessToken: widget.accessToken,
        onTrackingError: _showTrackingError,
        onStateChanged: (active) {
          if (mounted) setState(() => _trackingActive = active);
        },
      );
      if (mounted) {
        setState(() => _trackingActive = LocationTrailService.isTracking);
      }
    } catch (error) {
      if (mounted) {
        setState(() => _trackingActive = false);
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text('$error'),
              action: SnackBarAction(
                label: 'Coba lagi',
                onPressed: _syncLocationTracking,
              ),
            ),
          );
      }
    }
  }

  void _showTrackingError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(LocationTrailService.captureNow());
    }
  }

  Future<void> _openCamera(String type) async {
    try {
      if (widget.unitCode.isEmpty) {
        throw StateError('Akun belum memiliki unit penugasan.');
      }
      final units = await AuthService.getUnits();
      final matchingUnits = units.where((item) => item.code == widget.unitCode);
      if (matchingUnits.isEmpty) {
        throw StateError('Unit penugasan tidak ditemukan di server.');
      }
      final unit = matchingUnits.first;
      final location = await LocationService.getCurrentLocationDetails(
        resolveAddress: false,
      );
      final validationError =
          GeofenceService.validate(location: location, unit: unit);
      if (validationError != null) throw StateError(validationError);
      if (!mounted) return;
      final result = await Navigator.push<bool>(
        context,
        MaterialPageRoute(
          builder: (_) => CameraAttendanceScreen(
            attendanceType: type,
            employeeId: widget.employeeId,
            employeeName: widget.employeeName,
            accessToken: widget.accessToken,
            unit: unit,
            initialLocation: location,
          ),
        ),
      );
      if (result == true) {
        await _loadAttendanceData();
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$error')),
      );
    }
  }

  Future<void> _openLeaveRequests() async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
          builder: (_) => LeaveRequestScreen(
              employeeId: widget.employeeId,
              employeeName: widget.employeeName)),
    );
  }

  Future<void> _downloadAttendancePhoto(AttendanceRecord record) async {
    try {
      if (!record.imagePath.startsWith('data:image') && record.id == null) {
        throw StateError('ID foto absensi tidak tersedia.');
      }
      final imageData = record.imagePath.startsWith('data:image')
          ? record.imagePath
          : await AttendanceApiService.getPhoto(
              accessToken: widget.accessToken,
              recordId: record.id!,
            );
      downloadWebImage(
        imageData,
        'ABSEN_${record.type}_${record.timestamp.replaceAll(RegExp(r'[^0-9]'), '')}.png',
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal mengunduh foto: $error')),
      );
    }
  }

  Widget _attendanceImage(
    AttendanceRecord record, {
    double? width,
    double? height,
    BoxFit fit = BoxFit.cover,
  }) {
    if (record.imagePath.startsWith('data:image')) {
      final commaIndex = record.imagePath.indexOf(',');
      final bytes = base64Decode(record.imagePath.substring(commaIndex + 1));
      return Image.memory(bytes, width: width, height: height, fit: fit);
    }

    if (record.imagePath.isEmpty &&
        record.id != null &&
        widget.accessToken.isNotEmpty) {
      final future = _attendancePhotoLookups.putIfAbsent(
        record.id!,
        () => AttendanceApiService.getPhoto(
          accessToken: widget.accessToken,
          recordId: record.id!,
        ),
      );
      return FutureBuilder<String>(
        future: future,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Container(
              width: width,
              height: height,
              color: Colors.grey.shade200,
              child: const Icon(Icons.broken_image_outlined),
            );
          }
          if (!snapshot.hasData) {
            return SizedBox(
              width: width,
              height: height,
              child: const Center(
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            );
          }
          final commaIndex = snapshot.data!.indexOf(',');
          final bytes = base64Decode(snapshot.data!.substring(commaIndex + 1));
          return Image.memory(bytes, width: width, height: height, fit: fit);
        },
      );
    }

    return Image.file(
      File(record.imagePath),
      width: width,
      height: height,
      fit: fit,
      errorBuilder: (_, __, ___) => Container(
        width: width,
        height: height,
        color: Colors.grey.shade200,
        child: const Icon(Icons.broken_image_outlined),
      ),
    );
  }

  Future<void> _deleteRecord(
      AttendanceRecord record, BuildContext dialogContext) async {
    final deletesServerRecord = widget.accessToken.isNotEmpty;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (confirmationContext) => AlertDialog(
        title: const Text('Hapus riwayat?'),
        content: Text(
          deletesServerRecord
              ? record.type == 'CHECK_IN'
                  ? 'Check In dan Check Out hari ini, foto, serta jejak lokasi akan dihapus permanen dari server agar Anda dapat mengulang absensi dari awal.'
                  : 'Data dan foto Check Out akan dihapus permanen dari server. Check In tetap tercatat dan Anda dapat mengulang absensi pulang.'
              : 'Foto dan data absensi ini akan dihapus permanen dari browser.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(confirmationContext, false),
            child: const Text('Batal'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(confirmationContext, true),
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            child: const Text('Hapus'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;
    try {
      final recordId = record.id;
      if (recordId == null) {
        throw StateError('ID riwayat absensi tidak tersedia.');
      }

      final response = deletesServerRecord
          ? await AttendanceApiService.deleteRecord(
              accessToken: widget.accessToken,
              recordId: recordId,
            )
          : null;
      if (!deletesServerRecord) {
        await WebAttendanceService.deleteRecord(recordId);
      }
      if (!mounted) return;

      Navigator.pop(dialogContext);
      await _loadAttendanceData();
      if (!mounted) return;
      final warning = response?['warning'];
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            warning is String && warning.isNotEmpty
                ? warning
                : 'Riwayat absensi berhasil dihapus.',
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal menghapus riwayat: $error')),
      );
    }
  }

  void _showPhotoDetail(AttendanceRecord record) {
    showDialog(
      context: context,
      builder: (context) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ClipRRect(
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(16)),
              child: SizedBox(
                height: (MediaQuery.sizeOf(context).height * 0.55)
                    .clamp(220.0, 420.0)
                    .toDouble(),
                child: _attendanceImage(record, fit: BoxFit.contain),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Chip(
                        label: Text(
                          record.type == 'CHECK_IN'
                              ? 'ABSEN MASUK'
                              : 'ABSEN PULANG',
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                            fontSize: 11,
                          ),
                        ),
                        backgroundColor: record.type == 'CHECK_IN'
                            ? const Color(0xFF00A896)
                            : const Color(0xFF1565C0),
                      ),
                      Text(
                        '${record.timeLabel} WIB',
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 15,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    record.address,
                    style:
                        const TextStyle(fontSize: 12.5, color: Colors.black87),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Lat: ${record.latitude.toStringAsFixed(6)}, Long: ${record.longitude.toStringAsFixed(6)} | Akurasi: ${record.accuracy.toStringAsFixed(1)}m',
                    style: const TextStyle(fontSize: 11, color: Colors.grey),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Status ${record.statusCode ?? '-'}: '
                    '${AttendanceStatusService.calculateFromRecord(record).statusLabel} '
                    '(${record.validity ?? 'VALID'})',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF0A2540),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      if (kIsWeb)
                        TextButton.icon(
                          onPressed: () => _downloadAttendancePhoto(record),
                          icon: const Icon(Icons.download_rounded),
                          label: const Text('Unduh'),
                        ),
                      if (widget.accessToken.isNotEmpty ||
                          (kIsWeb && widget.accessToken.isEmpty))
                        TextButton.icon(
                          onPressed: () => _deleteRecord(record, context),
                          icon: const Icon(Icons.delete_outline,
                              color: Colors.red),
                          label: const Text('Hapus',
                              style: TextStyle(color: Colors.red)),
                        ),
                      TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text('Tutup'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(LocationTrailService.stop());
    _timer?.cancel();
    _currentDateTime.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF6F7FB),
      body: Column(
        children: [
          // Header Gradient Orange (Inspirasi UI Dribbble Putu Heri Setiawan)
          Container(
            padding: const EdgeInsets.fromLTRB(20, 52, 20, 76),
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  Color(0xFF0A2540),
                  Color(0xFF1565C0),
                  Color(0xFF1E88E5)
                ],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.vertical(bottom: Radius.circular(28)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: Colors.white.withOpacity(0.18),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: Colors.white38),
                      ),
                      child: Image.asset(
                        'assets/images/bdp_logo.png',
                        width: 30,
                        height: 30,
                        fit: BoxFit.contain,
                      ),
                    ),
                    const SizedBox(width: 12),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'PT BPR BANK DAERAH PATI',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.3,
                            ),
                          ),
                          SizedBox(height: 3),
                          Text(
                            'PERSERODA • ABSENSI FOTO GPS',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.white70,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                              letterSpacing: 0.7,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          onPressed: _openLeaveRequests,
                          tooltip: 'Ajukan izin',
                          style: IconButton.styleFrom(
                            backgroundColor: Colors.white24,
                            foregroundColor: Colors.white,
                            fixedSize: const Size(40, 40),
                          ),
                          icon: const Icon(Icons.event_note_rounded, size: 21),
                        ),
                        const SizedBox(width: 8),
                        IconButton(
                          onPressed: widget.onLogout,
                          tooltip: 'Keluar',
                          style: IconButton.styleFrom(
                            backgroundColor: Colors.white24,
                            foregroundColor: Colors.white,
                            fixedSize: const Size(40, 40),
                          ),
                          icon: const Icon(Icons.logout_rounded, size: 21),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Text(
                  'Halo, ${widget.employeeName}',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 19,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 7),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                          color: Colors.white.withOpacity(0.16),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: Colors.white24)),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        const Icon(Icons.apartment_rounded,
                            size: 13, color: Colors.white),
                        const SizedBox(width: 5),
                        Text('Kantor Kas: ${widget.divisionName}',
                            style: const TextStyle(
                                color: Colors.white,
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700))
                      ]),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                          color: (_trackingActive
                                  ? const Color(0xFFE8F5E9)
                                  : const Color(0xFFFFF3E0))
                              .withOpacity(0.95),
                          borderRadius: BorderRadius.circular(20)),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(
                          _trackingActive
                              ? Icons.gps_fixed_rounded
                              : Icons.gps_not_fixed_rounded,
                          size: 13,
                          color: _trackingActive
                              ? const Color(0xFF2E7D32)
                              : const Color(0xFFE65100),
                        ),
                        const SizedBox(width: 5),
                        Text(
                          _trackingActive
                              ? 'Pelacakan Aktif'
                              : 'Pelacakan Belum Aktif',
                          style: TextStyle(
                            color: _trackingActive
                                ? const Color(0xFF2E7D32)
                                : const Color(0xFFE65100),
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ]),
                    ),
                  ],
                ),
              ],
            ),
          ),

          // Floating Card Absensi Masuk & Pulang
          Transform.translate(
            offset: const Offset(0, -54),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Container(
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(20),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withOpacity(0.06),
                      blurRadius: 16,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                child: Column(
                  children: [
                    ValueListenableBuilder<DateTime>(
                      valueListenable: _currentDateTime,
                      builder: (context, now, _) => Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            DateFormat('EEEE, dd MMMM yyyy').format(now),
                            style: const TextStyle(
                              fontSize: 12.5,
                              color: Colors.grey,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          Text(
                            DateFormat('HH:mm').format(now),
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.bold,
                              color: Color(0xFF1976D2),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Divider(height: 22),
                    Row(
                      children: [
                        Expanded(
                          child: _statusTile(
                            label: 'Hadir (Check In)',
                            time: _todayCheckIn?.timeLabel ?? '--:--',
                            isDone: _todayCheckIn != null,
                            activeColor: const Color(0xFF00A896),
                          ),
                        ),
                        Container(
                            width: 1, height: 40, color: Colors.grey.shade200),
                        Expanded(
                          child: _statusTile(
                            label: 'Pulang (Check Out)',
                            time: _todayCheckOut?.timeLabel ?? '--:--',
                            isDone: _todayCheckOut != null,
                            activeColor: const Color(0xFF1976D2),
                          ),
                        ),
                      ],
                    ),
                    if (_todayCheckIn != null && _todayCheckOut == null) ...[
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: _trackingActive
                            ? const Text(
                                'Lokasi dikirim berkala selama jam kerja.',
                                style: TextStyle(
                                  color: Color(0xFF2E7D32),
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              )
                            : TextButton.icon(
                                onPressed: _syncLocationTracking,
                                icon: const Icon(Icons.location_searching),
                                label: const Text('Mulai pelacakan lokasi'),
                              ),
                      ),
                    ],
                    const SizedBox(height: 18),
                    Row(
                      children: [
                        Expanded(
                          child: ElevatedButton.icon(
                            onPressed: () => _openCamera('CHECK_IN'),
                            icon:
                                const Icon(Icons.camera_alt_outlined, size: 18),
                            label: const Text('CHECK IN'),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF00A896),
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(vertical: 13),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: ElevatedButton.icon(
                            onPressed: () => _openCamera('CHECK_OUT'),
                            icon: const Icon(Icons.logout_rounded, size: 18),
                            label: const Text('CHECK OUT'),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF1976D2),
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(vertical: 13),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),

          // Riwayat Absensi
          Expanded(
            child: Transform.translate(
              offset: const Offset(0, -34),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'Riwayat Absensi Foto GPS',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                            color: Color(0xFF1E293B),
                          ),
                        ),
                        Text(
                          '${_records.length} Bukti',
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: Color(0xFF1976D2),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Expanded(
                      child: _records.isEmpty
                          ? Center(
                              child: Container(
                                width: double.infinity,
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 20, vertical: 26),
                                decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(18),
                                    border: Border.all(
                                        color: const Color(0xFFE1EAF4)),
                                    boxShadow: const [
                                      BoxShadow(
                                          color: Color(0x0D0A2540),
                                          blurRadius: 12,
                                          offset: Offset(0, 5))
                                    ]),
                                child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: const [
                                      CircleAvatar(
                                          radius: 28,
                                          backgroundColor: Color(0xFFE3F2FD),
                                          child: Icon(
                                              Icons.photo_camera_rounded,
                                              size: 30,
                                              color: Color(0xFF1565C0))),
                                      SizedBox(height: 12),
                                      Text('Belum ada riwayat absensi',
                                          style: TextStyle(
                                              fontWeight: FontWeight.w800,
                                              color: Color(0xFF0A2540))),
                                      SizedBox(height: 5),
                                      Text(
                                          'Tekan tombol Check In atau Check Out untuk mengambil foto.',
                                          textAlign: TextAlign.center,
                                          style: TextStyle(
                                              color: Color(0xFF7B8A99),
                                              fontSize: 12)),
                                    ]),
                              ),
                            )
                          : ListView.builder(
                              padding: EdgeInsets.zero,
                              itemCount: _records.length,
                              itemBuilder: (context, index) {
                                final item = _records[index];
                                final isCheckIn = item.type == 'CHECK_IN';

                                return Card(
                                  margin: const EdgeInsets.only(bottom: 10),
                                  elevation: 0.5,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                  child: ListTile(
                                    onTap: () => _showPhotoDetail(item),
                                    contentPadding: const EdgeInsets.all(10),
                                    leading: ClipRRect(
                                      borderRadius: BorderRadius.circular(10),
                                      child: _attendanceImage(
                                        item,
                                        width: 56,
                                        height: 56,
                                        fit: BoxFit.cover,
                                      ),
                                    ),
                                    title: Row(
                                      children: [
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 2,
                                          ),
                                          decoration: BoxDecoration(
                                            color: isCheckIn
                                                ? const Color(0xFFE0F2F1)
                                                : const Color(0xFFE3F2FD),
                                            borderRadius:
                                                BorderRadius.circular(6),
                                          ),
                                          child: Text(
                                            isCheckIn ? 'MASUK' : 'PULANG',
                                            style: TextStyle(
                                              fontSize: 10.5,
                                              fontWeight: FontWeight.bold,
                                              color: isCheckIn
                                                  ? const Color(0xFF00796B)
                                                  : const Color(0xFF1565C0),
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Text(
                                          '${item.timeLabel} WIB',
                                          style: const TextStyle(
                                            fontWeight: FontWeight.bold,
                                            fontSize: 14,
                                          ),
                                        ),
                                      ],
                                    ),
                                    subtitle: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        const SizedBox(height: 4),
                                        Text(
                                          item.dateLabel,
                                          style:
                                              const TextStyle(fontSize: 11.5),
                                        ),
                                        Text(
                                          AttendanceStatusService
                                                  .calculateFromRecord(item)
                                              .statusLabel,
                                          style: const TextStyle(
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w700,
                                            color: Color(0xFF0A2540),
                                          ),
                                        ),
                                        Text(
                                          item.address,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 11,
                                            color: Colors.grey.shade600,
                                          ),
                                        ),
                                      ],
                                    ),
                                    trailing: const Icon(
                                      Icons.chevron_right,
                                      color: Colors.grey,
                                    ),
                                  ),
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _statusTile({
    required String label,
    required String time,
    required bool isDone,
    required Color activeColor,
  }) {
    return Column(
      children: [
        Text(
          label,
          style: const TextStyle(fontSize: 12, color: Colors.grey),
        ),
        const SizedBox(height: 4),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              isDone ? Icons.check_circle : Icons.access_time,
              size: 18,
              color: isDone ? activeColor : Colors.grey.shade400,
            ),
            const SizedBox(width: 6),
            Text(
              time,
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.bold,
                color: isDone ? const Color(0xFF1E293B) : Colors.grey.shade400,
              ),
            ),
          ],
        ),
      ],
    );
  }
}
