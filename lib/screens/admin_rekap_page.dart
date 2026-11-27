import 'dart:async';
import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:excel/excel.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/attendance_record.dart';
import '../models/auth_user.dart';
import '../models/leave_request.dart';
import '../models/location_trace.dart';
import '../services/attendance_status_service.dart';
import '../services/auth_service.dart';
import '../services/database_service.dart';
import '../services/leave_request_service.dart';
import '../services/location_service.dart';
import '../services/location_trail_service.dart';
import '../services/web_attendance_service.dart';
import '../services/web_download.dart';

class _StatCard extends StatelessWidget {
  final String title;
  final String value;
  final IconData icon;
  final Color color;

  const _StatCard({
    required this.title,
    required this.value,
    required this.icon,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            Icon(icon, color: color),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    value,
                    style: TextStyle(
                      color: color,
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Color(0xFF52677A),
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class AdminRekapPage extends StatefulWidget {
  final AuthUser user;
  final VoidCallback onLogout;

  const AdminRekapPage({
    super.key,
    required this.user,
    required this.onLogout,
  });

  @override
  State<AdminRekapPage> createState() => _AdminRekapPageState();
}

class _AdminRekapPageState extends State<AdminRekapPage> {
  List<AttendanceRecord> _records = [];
  List<LeaveRequest> _leaveRequests = [];
  List<AuthUser> _employees = [];
  List<AuthUser> _pendingEmployees = [];
  List<LocationTrace> _locationTraces = [];
  final Map<String, Future<String>> _legacyTraceAddressLookups = {};
  DateTime _traceDate = DateTime.now();
  String _selectedTraceEmployeeId = 'all';
  bool _traceLoading = false;
  String? _traceError;
  int _month = DateTime.now().month;
  int _year = DateTime.now().year;
  int _selectedMenu = 0;
  bool _loading = true;
  String? _loadError;
  String? _pendingPollError;
  Timer? _pendingPollTimer;
  Set<String> _knownPendingAccountIds = {};
  bool _pendingNoticeInitialized = false;

  @override
  void initState() {
    super.initState();
    _load();
    _pendingPollTimer = Timer.periodic(
      const Duration(seconds: 10),
      (_) => _pollPendingAccounts(),
    );
  }

  Future<void> _load() async {
    if (mounted) {
      setState(() {
        _loading = true;
        _loadError = null;
      });
    }
    try {
      final records = kIsWeb
          ? await WebAttendanceService.getAllRecords()
          : await DatabaseService.instance.getAllRecords();
      final leaveRequests = await LeaveRequestService.getAll();
      final employees =
          await AuthService.getEmployees(accessToken: widget.user.accessToken);
      final pendingEmployees = await AuthService.getPendingEmployees(
        accessToken: widget.user.accessToken,
      );
      if (!mounted) return;
      final isFirstPendingLoad = !_pendingNoticeInitialized;
      _knownPendingAccountIds =
          pendingEmployees.map((employee) => employee.username).toSet();
      _pendingNoticeInitialized = true;
      setState(() {
        _records = records;
        _leaveRequests = leaveRequests;
        _employees = employees;
        _pendingEmployees = pendingEmployees;
        _pendingPollError = null;
        _loading = false;
      });
      if (isFirstPendingLoad && pendingEmployees.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          _showPendingNotification(pendingEmployees.length);
        });
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loadError = 'Gagal memuat data panel admin: $error';
        _loading = false;
      });
    }
  }

  Future<void> _pollPendingAccounts() async {
    try {
      final pendingEmployees = await AuthService.getPendingEmployees(
        accessToken: widget.user.accessToken,
        refresh: true,
      );
      if (!mounted) return;
      final newRequests = pendingEmployees
          .where((employee) =>
              !_knownPendingAccountIds.contains(employee.username))
          .length;
      final currentIds = _knownPendingAccountIds;
      final nextIds =
          pendingEmployees.map((employee) => employee.username).toSet();
      final hasChanged =
          !setEquals(currentIds, nextIds) || _pendingPollError != null;
      _knownPendingAccountIds = nextIds;
      if (!hasChanged) return;
      setState(() {
        _pendingEmployees = pendingEmployees;
        _pendingPollError = null;
      });
      if (newRequests > 0) {
        _showPendingNotification(newRequests);
      }
    } catch (error) {
      if (!mounted) return;
      final message = 'Gagal memeriksa permintaan akun: $error';
      if (_pendingPollError == message) return;
      setState(() {
        _pendingPollError = message;
      });
    }
  }

  Future<void> _loadLocationTraces() async {
    if (mounted) {
      setState(() {
        _traceLoading = true;
        _traceError = null;
      });
    }
    try {
      final traces = await LocationTrailService.getTraces(
        accessToken: widget.user.accessToken,
        date: _traceDate,
        employeeId:
            _selectedTraceEmployeeId == 'all' ? null : _selectedTraceEmployeeId,
      );
      if (!mounted) return;
      setState(() {
        _locationTraces = traces;
        _traceLoading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _traceError = 'Gagal memuat pantauan lokasi: $error';
        _traceLoading = false;
      });
    }
  }

  Future<void> _chooseTraceDate() async {
    final selected = await showDatePicker(
      context: context,
      initialDate: _traceDate,
      firstDate: DateTime(2020),
      lastDate: DateTime.now(),
    );
    if (selected == null) return;
    setState(() => _traceDate = selected);
    await _loadLocationTraces();
  }

  Future<void> _openTraceMap(LocationTrace trace) async {
    final uri = Uri.https('www.google.com', '/maps', {
      'q': '${trace.latitude},${trace.longitude}',
    });
    try {
      final opened = await launchUrl(
        uri,
        mode: LaunchMode.externalApplication,
      );
      if (!opened && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('Tautan Google Maps tidak dapat dibuka.')),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Gagal membuka Google Maps: $error')),
        );
      }
    }
  }

  Future<String> _resolveLegacyTraceAddress(LocationTrace trace) {
    final key =
        '${trace.latitude.toStringAsFixed(6)},${trace.longitude.toStringAsFixed(6)}';
    return _legacyTraceAddressLookups.putIfAbsent(
      key,
      () => LocationService.getAddressForCoordinates(
        trace.latitude,
        trace.longitude,
      ),
    );
  }

  Future<void> _updateEmployeeStatus(
    AuthUser employee,
    String status,
  ) async {
    try {
      await AuthService.updateEmployeeStatus(
        accessToken: widget.user.accessToken,
        accountId: employee.serverId,
        status: status,
      );
      await _load();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal memperbarui akun pegawai: $error')),
      );
    }
  }

  void _showPendingNotification(int count) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text(
            '$count permintaan akun baru menunggu persetujuan admin.',
          ),
          action: SnackBarAction(
            label: 'Lihat',
            onPressed: () => setState(() => _selectedMenu = 1),
          ),
        ),
      );
  }

  Future<void> _showAddEmployeeDialog() async {
    final formKey = GlobalKey<FormState>();
    final nameController = TextEditingController();
    final emailController = TextEditingController();
    final officeController = TextEditingController();
    final passwordController = TextEditingController();

    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Tambah Akun Pegawai'),
        content: SingleChildScrollView(
          child: Form(
            key: formKey,
            child: SizedBox(
              width: 420,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextFormField(
                    controller: nameController,
                    decoration: const InputDecoration(
                      labelText: 'Nama Lengkap',
                      border: OutlineInputBorder(),
                    ),
                    validator: (value) => value == null || value.trim().isEmpty
                        ? 'Nama wajib diisi'
                        : null,
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: emailController,
                    keyboardType: TextInputType.emailAddress,
                    decoration: const InputDecoration(
                      labelText: 'Email Login',
                      border: OutlineInputBorder(),
                    ),
                    validator: (value) {
                      final email = value?.trim() ?? '';
                      if (email.isEmpty) return 'Email wajib diisi';
                      if (!email.contains('@')) {
                        return 'Format email tidak valid';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: officeController,
                    decoration: const InputDecoration(
                      labelText: 'Kantor Kas',
                      border: OutlineInputBorder(),
                    ),
                    validator: (value) => value == null || value.trim().isEmpty
                        ? 'Kantor Kas wajib diisi'
                        : null,
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: passwordController,
                    obscureText: true,
                    decoration: const InputDecoration(
                      labelText: 'Password Awal',
                      border: OutlineInputBorder(),
                    ),
                    validator: (value) =>
                        AuthService.validatePassword(value ?? ''),
                  ),
                  const SizedBox(height: 8),
                  const Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'Minimal 12 karakter, berisi huruf besar, huruf kecil, angka, dan simbol.',
                      style: TextStyle(fontSize: 12, color: Colors.black54),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Batal'),
          ),
          ElevatedButton(
            onPressed: () async {
              if (!formKey.currentState!.validate()) return;
              try {
                await AuthService.createEmployee(
                  accessToken: widget.user.accessToken,
                  name: nameController.text,
                  email: emailController.text,
                  division: officeController.text,
                  password: passwordController.text,
                );
                if (dialogContext.mounted) {
                  Navigator.pop(dialogContext, true);
                }
              } catch (error) {
                if (!dialogContext.mounted) return;
                ScaffoldMessenger.of(dialogContext).showSnackBar(
                  SnackBar(content: Text(error.toString())),
                );
              }
            },
            child: const Text('Simpan Akun'),
          ),
        ],
      ),
    );

    WidgetsBinding.instance.addPostFrameCallback((_) {
      nameController.dispose();
      emailController.dispose();
      officeController.dispose();
      passwordController.dispose();
    });

    if (saved == true) {
      await _load();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Akun pegawai berhasil dibuat.'),
          backgroundColor: Color(0xFF00897B),
        ),
      );
    }
  }

  List<int> get _availableYears {
    final currentYear = DateTime.now().year;
    final years = <int>{
      for (var year = currentYear - 10; year <= currentYear + 5; year++) year,
      for (final record in _records)
        if (DateTime.tryParse(record.timestamp) != null)
          DateTime.parse(record.timestamp).year,
    };
    return years.toList()..sort((a, b) => b.compareTo(a));
  }

  List<AttendanceRecord> get _filtered {
    return _records.where((record) {
      final date = DateTime.tryParse(record.timestamp);
      return date != null && date.month == _month && date.year == _year;
    }).toList();
  }

  String _monthNameOf(int month) {
    const names = [
      'Januari',
      'Februari',
      'Maret',
      'April',
      'Mei',
      'Juni',
      'Juli',
      'Agustus',
      'September',
      'Oktober',
      'November',
      'Desember',
    ];
    return names[month - 1];
  }

  String get _monthName => _monthNameOf(_month);

  void _downloadExcel() {
    if (!kIsWeb) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Unduh Excel tersedia pada mode Web/browser.'),
        ),
      );
      return;
    }
    final excel = Excel.createExcel();
    final sheet = excel[excel.getDefaultSheet()!];
    sheet.appendRow([
      TextCellValue('Email'),
      TextCellValue('Nama'),
      TextCellValue('Jenis'),
      TextCellValue('Tanggal'),
      TextCellValue('Jam'),
      TextCellValue('Latitude'),
      TextCellValue('Longitude'),
      TextCellValue('Akurasi'),
      TextCellValue('Alamat'),
      TextCellValue('Keterangan'),
    ]);
    for (final record in _filtered) {
      sheet.appendRow([
        TextCellValue(record.employeeId ?? '-'),
        TextCellValue(record.employeeName ?? 'Tidak diketahui'),
        TextCellValue(record.type == 'CHECK_IN' ? 'MASUK' : 'PULANG'),
        TextCellValue(record.dateLabel),
        TextCellValue(record.timeLabel),
        TextCellValue(record.latitude.toStringAsFixed(6)),
        TextCellValue(record.longitude.toStringAsFixed(6)),
        TextCellValue(record.accuracy.toStringAsFixed(1)),
        TextCellValue(record.address),
        TextCellValue(
          AttendanceStatusService.calculateFromRecord(record).statusLabel,
        ),
      ]);
    }
    final bytes = excel.encode();
    if (bytes != null) {
      downloadWebBytes(
        Uint8List.fromList(bytes),
        'rekap_absensi_${_monthName}_$_year.xlsx',
        'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      );
    }
  }

  void _downloadPhotosZip() {
    if (!kIsWeb) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Unduh foto tersedia pada mode Web/browser.'),
        ),
      );
      return;
    }
    final archive = Archive();
    var photoCount = 0;
    for (var index = 0; index < _filtered.length; index++) {
      final record = _filtered[index];
      if (!record.imagePath.startsWith('data:image')) continue;
      final comma = record.imagePath.indexOf(',');
      if (comma < 0) continue;
      final bytes = base64Decode(record.imagePath.substring(comma + 1));
      final safeName = (record.employeeName ?? 'Pegawai')
          .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
      final status = record.type == 'CHECK_IN' ? 'MASUK' : 'PULANG';
      archive.addFile(
        ArchiveFile(
          '$safeName/${index + 1}_${status}_${record.timeLabel.replaceAll(':', '-')}.png',
          bytes.length,
          bytes,
        ),
      );
      photoCount++;
    }
    if (photoCount == 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Tidak ada foto pada periode terpilih.'),
        ),
      );
      return;
    }
    final zipBytes = ZipEncoder().encode(archive);
    if (zipBytes != null) {
      downloadWebBytes(
        Uint8List.fromList(zipBytes),
        'foto_absensi_${_monthName}_$_year.zip',
        'application/zip',
      );
    }
  }

  void _downloadCsv() {
    if (!kIsWeb) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Unduh tersedia pada mode Web/browser.')),
      );
      return;
    }
    String csv(String value) => '"${value.replaceAll('"', '""')}"';
    final lines = <String>[
      'Email,Nama,Jenis,Tanggal,Jam,Latitude,Longitude,Akurasi,Alamat,Keterangan',
    ];
    for (final record in _filtered) {
      lines.add([
        csv(record.employeeId ?? '-'),
        csv(record.employeeName ?? 'Tidak diketahui'),
        csv(record.type == 'CHECK_IN' ? 'MASUK' : 'PULANG'),
        csv(record.dateLabel),
        csv(record.timeLabel),
        record.latitude.toStringAsFixed(6),
        record.longitude.toStringAsFixed(6),
        record.accuracy.toStringAsFixed(1),
        csv(record.address),
        csv(AttendanceStatusService.calculateFromRecord(record).statusLabel),
      ].join(','));
    }
    downloadWebText(
      '\uFEFF${lines.join('\r\n')}',
      'rekap_absensi_$_monthName-$_year.csv',
      'text/csv;charset=utf-8',
    );
  }

  Widget _emptyMenuState(IconData icon, String message) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 52, color: const Color(0xFF90A4AE)),
            const SizedBox(height: 12),
            Text(message, textAlign: TextAlign.center),
          ],
        ),
      ),
    );
  }

  Widget _buildAttendanceTab() {
    final checkInCount = _filtered.where((r) => r.type == 'CHECK_IN').length;
    final checkOutCount = _filtered.where((r) => r.type == 'CHECK_OUT').length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: _StatCard(
                  title: 'Total Rekaman',
                  value: '${_filtered.length}',
                  icon: Icons.collections_bookmark_rounded,
                  color: const Color(0xFF1565C0),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _StatCard(
                  title: 'Absen Masuk',
                  value: '$checkInCount',
                  icon: Icons.login_rounded,
                  color: const Color(0xFF00897B),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _StatCard(
                  title: 'Absen Pulang',
                  value: '$checkOutCount',
                  icon: Icons.logout_rounded,
                  color: const Color(0xFFF59E0B),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Wrap(
                spacing: 10,
                runSpacing: 10,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: 150,
                    child: DropdownButtonFormField<int>(
                      initialValue: _month,
                      decoration: const InputDecoration(
                        labelText: 'Bulan',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                      items: List.generate(
                        12,
                        (i) => DropdownMenuItem(
                          value: i + 1,
                          child: Text(_monthNameOf(i + 1)),
                        ),
                      ),
                      onChanged: (value) =>
                          setState(() => _month = value ?? _month),
                    ),
                  ),
                  SizedBox(
                    width: 120,
                    child: DropdownButtonFormField<int>(
                      initialValue: _year,
                      decoration: const InputDecoration(
                        labelText: 'Tahun',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                      items: _availableYears
                          .map((year) => DropdownMenuItem(
                                value: year,
                                child: Text('$year'),
                              ))
                          .toList(),
                      onChanged: (value) =>
                          setState(() => _year = value ?? _year),
                    ),
                  ),
                  ElevatedButton.icon(
                    onPressed: _downloadExcel,
                    icon: const Icon(Icons.table_view_rounded),
                    label: const Text('Excel'),
                  ),
                  ElevatedButton.icon(
                    onPressed: _showAddEmployeeDialog,
                    icon: const Icon(Icons.person_add_alt_1_rounded),
                    label: const Text('Tambah Akun Pegawai'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _downloadPhotosZip,
                    icon: const Icon(Icons.folder_zip_outlined),
                    label: const Text('Semua Foto ZIP'),
                  ),
                  if (!kIsWeb)
                    TextButton.icon(
                      onPressed: _downloadCsv,
                      icon: const Icon(Icons.download_outlined),
                      label: const Text('CSV'),
                    ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                '$_monthName $_year • ${_filtered.length} data',
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF0A2540),
                ),
              ),
            ),
          ),
          Expanded(
            child: Card(
              margin: EdgeInsets.zero,
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _filtered.isEmpty
                      ? _emptyMenuState(
                          Icons.photo_camera_back_outlined,
                          'Tidak ada data absensi pada periode ini.',
                        )
                      : ListView.builder(
                          padding: const EdgeInsets.all(8),
                          itemCount: _filtered.length,
                          itemBuilder: (context, index) {
                            final record = _filtered[index];
                            final isIn = record.type == 'CHECK_IN';
                            final image =
                                record.imagePath.startsWith('data:image')
                                    ? Image.memory(
                                        base64Decode(
                                            record.imagePath.split(',').last),
                                        width: 54,
                                        height: 54,
                                        fit: BoxFit.cover,
                                      )
                                    : const Icon(Icons.photo_camera_outlined);
                            return Card(
                              elevation: 0.5,
                              color: const Color(0xFFF8FBFE),
                              margin: const EdgeInsets.only(bottom: 8),
                              child: ListTile(
                                contentPadding: const EdgeInsets.all(8),
                                leading: ClipRRect(
                                  borderRadius: BorderRadius.circular(10),
                                  child: SizedBox(
                                    width: 54,
                                    height: 54,
                                    child: image,
                                  ),
                                ),
                                title: Text(
                                  record.employeeName ??
                                      'Pegawai tidak diketahui',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                subtitle: Text(
                                  '${record.employeeId ?? '-'} • ${record.dateLabel} • ${record.timeLabel}\n${AttendanceStatusService.calculateFromRecord(record).statusLabel}\n${record.address}',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                trailing: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 9,
                                    vertical: 5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: isIn
                                        ? const Color(0xFFE0F2F1)
                                        : const Color(0xFFFFF3E0),
                                    borderRadius: BorderRadius.circular(20),
                                  ),
                                  child: Text(
                                    isIn ? 'MASUK' : 'PULANG',
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w800,
                                      color: isIn
                                          ? const Color(0xFF00897B)
                                          : const Color(0xFFE65100),
                                    ),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPendingAccountsTab() {
    return Column(
      children: [
        if (_pendingPollError != null)
          MaterialBanner(
            content: Text(_pendingPollError!),
            actions: [
              TextButton(
                onPressed: _pollPendingAccounts,
                child: const Text('Coba lagi'),
              ),
            ],
          ),
        Expanded(
          child: _pendingEmployees.isEmpty
              ? _emptyMenuState(
                  Icons.how_to_reg_outlined,
                  'Tidak ada permintaan akun yang menunggu ACC.',
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(16),
                  itemCount: _pendingEmployees.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final employee = _pendingEmployees[index];
                    return Card(
                      margin: EdgeInsets.zero,
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: const CircleAvatar(
                                child: Icon(Icons.person_outline),
                              ),
                              title: Text(employee.name),
                              subtitle: Text(
                                '${employee.email}\nKantor Kas: ${employee.division}',
                              ),
                              isThreeLine: true,
                            ),
                            Align(
                              alignment: Alignment.centerRight,
                              child: Wrap(
                                spacing: 8,
                                children: [
                                  TextButton(
                                    onPressed: () async {
                                      await _updateEmployeeStatus(
                                        employee,
                                        'REJECTED',
                                      );
                                    },
                                    child: const Text(
                                      'Tolak',
                                      style: TextStyle(color: Colors.red),
                                    ),
                                  ),
                                  ElevatedButton(
                                    onPressed: () async {
                                      await _updateEmployeeStatus(
                                        employee,
                                        'ACTIVE',
                                      );
                                    },
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: const Color(0xFF00897B),
                                      foregroundColor: Colors.white,
                                    ),
                                    child: const Text('ACC / Setujui'),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _pendingMenuIcon({bool selected = false}) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Icon(selected
            ? Icons.person_add_alt_1_rounded
            : Icons.person_add_alt_1_outlined),
        if (_pendingEmployees.isNotEmpty)
          Positioned(
            top: -8,
            right: -12,
            child: Container(
              constraints: const BoxConstraints(minWidth: 18, minHeight: 18),
              padding: const EdgeInsets.symmetric(horizontal: 4),
              alignment: Alignment.center,
              decoration: const BoxDecoration(
                color: Color(0xFFD32F2F),
                shape: BoxShape.circle,
              ),
              child: Text(
                _pendingEmployees.length > 99
                    ? '99+'
                    : '${_pendingEmployees.length}',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildEmployeesTab() {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Align(
            alignment: Alignment.centerRight,
            child: ElevatedButton.icon(
              onPressed: _showAddEmployeeDialog,
              icon: const Icon(Icons.person_add_alt_1_rounded),
              label: const Text('Tambah Akun Pegawai'),
            ),
          ),
        ),
        Expanded(
          child: _employees.isEmpty
              ? _emptyMenuState(
                  Icons.person_off_outlined,
                  'Belum ada akun pegawai aktif.',
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(16),
                  itemCount: _employees.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final employee = _employees[index];
                    return Card(
                      margin: EdgeInsets.zero,
                      child: ListTile(
                        leading: const CircleAvatar(
                          child: Icon(Icons.person_outline),
                        ),
                        title: Text(employee.name),
                        subtitle: Text(
                          '${employee.email}\nKantor Kas: ${employee.division}',
                        ),
                        isThreeLine: true,
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildLeaveRequestsTab() {
    if (_leaveRequests.isEmpty) {
      return _emptyMenuState(
        Icons.event_note_outlined,
        'Belum ada pengajuan izin.',
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: _leaveRequests.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (context, index) {
        final request = _leaveRequests[index];
        final start = DateTime.tryParse(request.startDate);
        final end = DateTime.tryParse(request.endDate);
        var dateLabel = request.startDate;
        if (start != null && end != null) {
          dateLabel =
              '${start.day} ${_monthNameOf(start.month)} ${start.year} - ${end.day} ${_monthNameOf(end.month)} ${end.year}';
        }
        return Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(
                    Icons.event_available_rounded,
                    color: Color(0xFF1565C0),
                  ),
                  title: Text(
                    request.employeeName?.isNotEmpty == true
                        ? request.employeeName!
                        : request.reason,
                  ),
                  subtitle: Text(
                    '${request.employeeId?.isNotEmpty == true ? '${request.employeeId} • ' : ''}${request.reason}\n$dateLabel\n${request.details.isNotEmpty ? request.details : '-'}',
                  ),
                  isThreeLine: true,
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: PopupMenuButton<String>(
                    onSelected: (status) async {
                      await LeaveRequestService.updateStatus(
                        id: request.id,
                        status: status,
                      );
                      await _load();
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(
                        value: 'Disetujui',
                        child: Text('Setujui'),
                      ),
                      PopupMenuItem(
                        value: 'Ditolak',
                        child: Text('Tolak'),
                      ),
                    ],
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: request.status == 'Disetujui'
                            ? const Color(0xFFE8F5E9)
                            : request.status == 'Ditolak'
                                ? const Color(0xFFFFEBEE)
                                : const Color(0xFFFFF3E0),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        request.status,
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildLocationMonitorTab() {
    final dateLabel = DateFormat('dd MMM yyyy').format(_traceDate);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: Wrap(
            spacing: 10,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              OutlinedButton.icon(
                onPressed: _chooseTraceDate,
                icon: const Icon(Icons.calendar_month_outlined),
                label: Text(dateLabel),
              ),
              SizedBox(
                width: 250,
                child: DropdownButtonFormField<String>(
                  initialValue: _selectedTraceEmployeeId,
                  decoration: const InputDecoration(
                    labelText: 'Pegawai',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                  items: [
                    const DropdownMenuItem(
                      value: 'all',
                      child: Text('Semua pegawai'),
                    ),
                    ..._employees.map(
                      (employee) => DropdownMenuItem(
                        value: employee.serverId,
                        child: Text(
                          employee.name,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ],
                  onChanged: (value) {
                    if (value == null) return;
                    setState(() => _selectedTraceEmployeeId = value);
                    _loadLocationTraces();
                  },
                ),
              ),
              IconButton(
                tooltip: 'Muat ulang',
                onPressed: _loadLocationTraces,
                icon: const Icon(Icons.refresh_rounded),
              ),
            ],
          ),
        ),
        if (_traceError != null)
          MaterialBanner(
            content: Text(_traceError!),
            actions: [
              TextButton(
                onPressed: _loadLocationTraces,
                child: const Text('Coba lagi'),
              ),
            ],
          ),
        Expanded(
          child: _traceLoading
              ? const Center(child: CircularProgressIndicator())
              : _locationTraces.isEmpty
                  ? _emptyMenuState(
                      Icons.location_searching_rounded,
                      'Tidak ada rekaman lokasi pada tanggal terpilih.',
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
                      itemCount: _locationTraces.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 8),
                      itemBuilder: (context, index) {
                        final trace = _locationTraces[index];
                        final address = trace.address.trim();
                        return Card(
                          margin: EdgeInsets.zero,
                          child: ListTile(
                            title: Text(
                              trace.employeeName,
                              style:
                                  const TextStyle(fontWeight: FontWeight.w700),
                            ),
                            isThreeLine: true,
                            trailing: IconButton(
                              tooltip: 'Buka Google Maps',
                              onPressed: () => _openTraceMap(trace),
                              icon: const Icon(
                                Icons.map_outlined,
                                color: Color(0xFF1565C0),
                              ),
                            ),
                            subtitle: address.isEmpty
                                ? FutureBuilder<String>(
                                    future: _resolveLegacyTraceAddress(trace),
                                    builder: (context, snapshot) {
                                      final resolvedAddress = snapshot.hasError
                                          ? 'Keterangan lokasi tidak dapat dimuat'
                                          : snapshot.data ??
                                              'Memuat keterangan lokasi…';
                                      return Text(
                                        '${trace.email} • ${trace.office}\n'
                                        '${DateFormat('HH:mm:ss').format(trace.recordedAt)} WIB\n'
                                        '$resolvedAddress\n'
                                        'Lat: ${trace.latitude.toStringAsFixed(6)}, Long: ${trace.longitude.toStringAsFixed(6)} • '
                                        'Akurasi ±${trace.accuracy.toStringAsFixed(1)} m',
                                      );
                                    },
                                  )
                                : Text(
                                    '${trace.email} • ${trace.office}\n'
                                    '${DateFormat('HH:mm:ss').format(trace.recordedAt)} WIB\n'
                                    '$address\n'
                                    'Lat: ${trace.latitude.toStringAsFixed(6)}, Long: ${trace.longitude.toStringAsFixed(6)} • '
                                    'Akurasi ±${trace.accuracy.toStringAsFixed(1)} m',
                                  ),
                          ),
                        );
                      },
                    ),
        ),
      ],
    );
  }

  @override
  void dispose() {
    _pendingPollTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const titles = [
      'Rekap Absensi',
      'Permintaan Akun',
      'Daftar Pegawai',
      'Pengajuan Izin',
      'Pantau Lokasi',
    ];
    final menu = switch (_selectedMenu) {
      0 => _buildAttendanceTab(),
      1 => _buildPendingAccountsTab(),
      2 => _buildEmployeesTab(),
      3 => _buildLeaveRequestsTab(),
      4 => _buildLocationMonitorTab(),
      _ => _buildAttendanceTab(),
    };

    return Scaffold(
      backgroundColor: const Color(0xFFF0F5FA),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  Color(0xFF0A2540),
                  Color(0xFF1565C0),
                  Color(0xFF1E88E5),
                ],
              ),
              borderRadius: BorderRadius.vertical(
                bottom: Radius.circular(28),
              ),
            ),
            child: SafeArea(
              bottom: false,
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          titles[_selectedMenu],
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 23,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 4),
                        const Text(
                          'Panel Administrasi • PT BPR BANK DAERAH PATI',
                          style: TextStyle(color: Colors.white70, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: widget.onLogout,
                    tooltip: 'Keluar',
                    style: IconButton.styleFrom(
                      backgroundColor: Colors.white24,
                      foregroundColor: Colors.white,
                    ),
                    icon: const Icon(Icons.logout_rounded),
                  ),
                ],
              ),
            ),
          ),
          Expanded(
            child: _loadError != null
                ? _emptyMenuState(Icons.error_outline, _loadError!)
                : _loading
                    ? const Center(child: CircularProgressIndicator())
                    : menu,
          ),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _selectedMenu,
        onDestinationSelected: (index) {
          setState(() => _selectedMenu = index);
          if (index == 4) _loadLocationTraces();
        },
        destinations: [
          NavigationDestination(
            icon: Icon(Icons.fact_check_outlined),
            selectedIcon: Icon(Icons.fact_check_rounded),
            label: 'Absensi',
          ),
          NavigationDestination(
            icon: _pendingMenuIcon(),
            selectedIcon: _pendingMenuIcon(selected: true),
            label: 'Permintaan',
          ),
          NavigationDestination(
            icon: Icon(Icons.groups_outlined),
            selectedIcon: Icon(Icons.groups_rounded),
            label: 'Pegawai',
          ),
          NavigationDestination(
            icon: Icon(Icons.event_note_outlined),
            selectedIcon: Icon(Icons.event_note_rounded),
            label: 'Izin',
          ),
          NavigationDestination(
            icon: Icon(Icons.location_searching_outlined),
            selectedIcon: Icon(Icons.location_searching_rounded),
            label: 'Lokasi',
          ),
        ],
      ),
    );
  }
}
