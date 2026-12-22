
import 'dart:async';
import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:excel/excel.dart';
import 'package:flutter/foundation.dart';
// Keep compatibility with the project's Flutter versions before material_ui.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/attendance_record.dart';
import '../models/auth_user.dart';
import '../models/leave_request.dart';
import '../models/location_trace.dart';
import '../models/office_unit.dart';
import '../services/attendance_api_service.dart';
import '../services/attendance_status_service.dart';
import '../services/auth_service.dart';
import '../services/leave_request_service.dart';
import '../services/location_service.dart';
import '../services/location_trail_service.dart';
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
  final Map<int, Future<String>> _recordPhotoLookups = {};
  List<LeaveRequest> _leaveRequests = [];
  List<AuthUser> _employees = [];
  List<AuthUser> _pendingEmployees = [];
  List<MasterEmployee> _availableMasterEmployees = [];
  List<OfficeUnit> _units = [];
  String _selectedExportUnitCode = 'all';
  final Map<String, String> _pendingUnitSelections = {};
  List<LocationTrace> _locationTraces = [];
  final Map<String, Future<String>> _legacyTraceAddressLookups = {};
  DateTime _traceDate = DateTime.now();
  String _selectedTraceEmployeeId = 'all';
  bool _traceLoading = false;
  String? _traceError;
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

  // =====================================================
  // MEMUAT SELURUH DATA PANEL ADMIN
  // =====================================================

  Future<void> _load() async {
    if (mounted) {
      setState(() {
        _loading = true;
        _loadError = null;
      });
    }

    try {
      final records = await AttendanceApiService.getRecords(
        accessToken: widget.user.accessToken,
      );

      final leaveRequests = await LeaveRequestService.getAll();

      final employees =
          await AuthService.getEmployees(accessToken: widget.user.accessToken);

      final pendingEmployees = await AuthService.getPendingEmployees(
        accessToken: widget.user.accessToken,
      );

      // Mengambil master pegawai yang belum mempunyai akun.
      final availableMasterEmployees =
          await AuthService.getAvailableMasterEmployees(
        accessToken: widget.user.accessToken,
      );

      final units = await AuthService.getUnits();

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
        _availableMasterEmployees = availableMasterEmployees;
        _units = units;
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

  // =====================================================
  // MEMERIKSA PERMINTAAN AKUN SECARA BERKALA
  // =====================================================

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

  // =====================================================
  // MEMUAT PANTAUAN LOKASI
  // =====================================================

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
            content: Text('Tautan Google Maps tidak dapat dibuka.'),
          ),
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

  // =====================================================
  // UPDATE STATUS PEGAWAI
  // =====================================================

  Future<void> _updateEmployeeStatus(
    AuthUser employee,
    String status, {
    String? unitCode,
  }) async {
    try {
      await AuthService.updateEmployeeStatus(
        accessToken: widget.user.accessToken,
        accountId: employee.serverId,
        status: status,
        unitCode: unitCode,
      );

      await _load();
    } catch (error) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal memperbarui akun pegawai: $error')),
      );
    }
  }

  // =====================================================
  // EDIT AKUN PEGAWAI
  // =====================================================

  Future<void> _showEditEmployeeDialog(AuthUser employee) async {
    final formKey = GlobalKey<FormState>();

    final nameController = TextEditingController(text: employee.name);

    final employeeIdController =
        TextEditingController(text: employee.username);

    String? selectedUnitCode =
        employee.unitCode.isEmpty ? null : employee.unitCode;

    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Edit Akun Pegawai'),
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
                    controller: employeeIdController,
                    decoration: const InputDecoration(
                      labelText: 'ID Pegawai',
                      border: OutlineInputBorder(),
                    ),
                    validator: (value) {
                      return value == null || value.trim().isEmpty
                          ? 'ID Pegawai wajib diisi'
                          : null;
                    },
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: _units.any(
                      (unit) => unit.code == selectedUnitCode,
                    )
                        ? selectedUnitCode
                        : null,
                    decoration: const InputDecoration(
                      labelText: 'Unit Penugasan',
                      border: OutlineInputBorder(),
                    ),
                    items: _units
                        .map(
                          (unit) => DropdownMenuItem<String>(
                            value: unit.code,
                            child: Text(unit.name),
                          ),
                        )
                        .toList(),
                    onChanged: (value) => selectedUnitCode = value,
                    validator: (value) =>
                        value == null ? 'Unit penugasan wajib dipilih' : null,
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
                await AuthService.updateEmployeeDetails(
                  accessToken: widget.user.accessToken,
                  accountId: employee.serverId,
                  name: nameController.text,
                  employeeId: employeeIdController.text,
                  division: _units
                      .firstWhere((unit) => unit.code == selectedUnitCode)
                      .name,
                  unitCode: selectedUnitCode!,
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
            child: const Text('Simpan Perubahan'),
          ),
        ],
      ),
    );

    WidgetsBinding.instance.addPostFrameCallback((_) {
      nameController.dispose();
      employeeIdController.dispose();
    });

    if (saved == true) {
      await _load();

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Data pegawai berhasil diperbarui.'),
          backgroundColor: Color(0xFF00897B),
        ),
      );
    }
  }

  // =====================================================
  // NONAKTIFKAN AKUN PEGAWAI
  // =====================================================

  Future<void> _confirmDeactivateEmployee(AuthUser employee) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Hapus Akun Pegawai?'),
        content: Text(
          'Akun ${employee.name} akan dinonaktifkan dan dihapus dari daftar aktif. '
          'Riwayat absensi, izin, dan lokasi tetap disimpan.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Batal'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: TextButton.styleFrom(foregroundColor: Colors.red),
            child: const Text('Hapus Akun'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    try {
      await AuthService.updateEmployeeStatus(
        accessToken: widget.user.accessToken,
        accountId: employee.serverId,
        status: 'INACTIVE',
      );

      await _load();

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Akun dinonaktifkan. Riwayat pegawai tetap tersimpan.',
          ),
          backgroundColor: Color(0xFF00897B),
        ),
      );
    } catch (error) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal menghapus akun pegawai: $error')),
      );
    }
  }

  // =====================================================
  // NOTIFIKASI PERMINTAAN AKUN
  // =====================================================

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

  // =====================================================
  // PILIH MASTER PEGAWAI
  //
  // Dipakai oleh tombol pintasan pada tab Absensi.
  // =====================================================

  Future<void> _showSelectMasterEmployeeDialog() async {
    if (_availableMasterEmployees.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Tidak ada data master pegawai yang belum memiliki akun.',
          ),
        ),
      );
      return;
    }

    final selectedEmployee = await showDialog<MasterEmployee>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Pilih Pegawai dari Database'),
        content: SizedBox(
          width: 420,
          height: 420,
          child: ListView.separated(
            itemCount: _availableMasterEmployees.length,
            separatorBuilder: (_, __) => const Divider(height: 1),
            itemBuilder: (context, index) {
              final employee = _availableMasterEmployees[index];

              return ListTile(
                leading: const CircleAvatar(
                  child: Icon(Icons.person_outline),
                ),
                title: Text(employee.name),
                subtitle: Text(
                  'No. Staff: ${employee.employeeId}\n'
                  'Departemen: ${employee.department.trim().isEmpty ? '-' : employee.department}',
                ),
                isThreeLine: true,
                onTap: () {
                  Navigator.pop(dialogContext, employee);
                },
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Tutup'),
          ),
        ],
      ),
    );

    if (selectedEmployee != null) {
      await _showAddEmployeeDialog(selectedEmployee: selectedEmployee);
    }
  }

  // =====================================================
  // FORM AKTIVASI MASTER PEGAWAI
  //
  // Nama dan No. Staff dari database.
  // Departemen ditampilkan dari database.
  // Unit dan password diisi oleh admin.
  // =====================================================

  
Future<void> _showAddEmployeeDialog({
  MasterEmployee? selectedEmployee,
}) async {
  final formKey = GlobalKey<FormState>();

  final nameController = TextEditingController(
    text: selectedEmployee?.name ?? '',
  );

  final employeeIdController = TextEditingController(
    text: selectedEmployee?.employeeId ?? '',
  );

  final passwordController = TextEditingController();

  String? selectedUnitCode;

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
                // NAMA PEGAWAI - BISA DIINPUT MANUAL
                TextFormField(
                  controller: nameController,
                  decoration: const InputDecoration(
                    labelText: 'Nama Lengkap',
                    helperText: 'Masukkan nama pegawai.',
                    border: OutlineInputBorder(),
                    prefixIcon: Icon(Icons.person_outline),
                  ),
                  validator: (value) {
                    if (value == null || value.trim().isEmpty) {
                      return 'Nama wajib diisi.';
                    }
                    return null;
                  },
                ),

                const SizedBox(height: 12),

                // NO STAFF - BISA DIINPUT MANUAL
                TextFormField(
                  controller: employeeIdController,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'No. Staff / ID Pegawai',
                    helperText: 'Masukkan No. Staff pegawai.',
                    border: OutlineInputBorder(),
                    prefixIcon: Icon(Icons.badge_outlined),
                  ),
                  validator: (value) {
                    final employeeId = value?.trim() ?? '';

                    if (employeeId.isEmpty) {
                      return 'No. Staff wajib diisi.';
                    }

                    if (!RegExp(r'^[0-9]+$').hasMatch(employeeId)) {
                      return 'No. Staff harus berupa angka.';
                    }

                    return null;
                  },
                ),

                const SizedBox(height: 12),

                // UNIT PENUGASAN
                DropdownButtonFormField<String>(
                  initialValue: selectedUnitCode,
                  decoration: const InputDecoration(
                    labelText: 'Unit Penugasan',
                    border: OutlineInputBorder(),
                    prefixIcon: Icon(Icons.business_outlined),
                  ),
                  items: _units.map(
                    (unit) => DropdownMenuItem<String>(
                      value: unit.code,
                      child: Text(unit.name),
                    ),
                  ).toList(),
                  onChanged: (value) {
                    selectedUnitCode = value;
                  },
                  validator: (value) {
                    if (value == null) {
                      return 'Unit penugasan wajib dipilih.';
                    }
                    return null;
                  },
                ),

                const SizedBox(height: 12),

                // PASSWORD AWAL
                TextFormField(
                  controller: passwordController,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'Password Awal',
                    border: OutlineInputBorder(),
                    prefixIcon: Icon(Icons.lock_outline),
                  ),
                  validator: (value) {
                    return AuthService.validatePassword(value ?? '');
                  },
                ),

                const SizedBox(height: 8),

                const Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'Minimal 12 karakter, berisi huruf besar, '
                    'huruf kecil, angka, dan simbol.',
                    style: TextStyle(
                      fontSize: 12,
                      color: Colors.black54,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            Navigator.pop(dialogContext, false);
          },
          child: const Text('Batal'),
        ),
        ElevatedButton(
          onPressed: () async {
            if (!formKey.currentState!.validate()) {
              return;
            }

            try {
              await AuthService.createEmployee(
                accessToken: widget.user.accessToken,
                name: nameController.text.trim(),
                employeeId: employeeIdController.text.trim(),
                unitCode: selectedUnitCode!,
                password: passwordController.text,
              );

              if (dialogContext.mounted) {
                Navigator.pop(dialogContext, true);
              }
            } catch (error) {
              if (!dialogContext.mounted) return;

              ScaffoldMessenger.of(dialogContext).showSnackBar(
                SnackBar(
                  content: Text(
                    'Gagal membuat akun pegawai: $error',
                  ),
                ),
              );
            }
          },
          child: const Text('Simpan Akun'),
        ),
      ],
    ),
  );

  nameController.dispose();
  employeeIdController.dispose();
  passwordController.dispose();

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


  // =====================================================
  // PENGURUTAN DATA ABSENSI
  // =====================================================

  List<AttendanceRecord> get _sortedRecords {
    final records = _records
        .where((record) => DateTime.tryParse(record.timestamp) != null)
        .toList();

    records.sort((a, b) =>
        DateTime.parse(b.timestamp).compareTo(DateTime.parse(a.timestamp)));

    return records;
  }

  Map<DateTime, List<AttendanceRecord>> get _recordsByMonth {
    final groups = <DateTime, List<AttendanceRecord>>{};

    for (final record in _sortedRecords) {
      final date = DateTime.parse(record.timestamp)
          .toUtc()
          .add(const Duration(hours: 7));

      final month = DateTime(date.year, date.month);

      (groups[month] ??= []).add(record);
    }

    return groups;
  }

  Map<String, List<AttendanceRecord>> _recordsByUnit(
    List<AttendanceRecord> records,
  ) {
    final groups = <String, List<AttendanceRecord>>{};

    for (final record in records) {
      final unitName = record.unitName?.trim();

      final label = unitName == null || unitName.isEmpty
          ? 'Unit tidak diketahui'
          : unitName;

      (groups[label] ??= []).add(record);
    }

    return Map.fromEntries(
      groups.entries.toList()
        ..sort((first, second) => first.key.compareTo(second.key)),
    );
  }

  String _monthKey(DateTime month) =>
      '${month.year}-${month.month.toString().padLeft(2, '0')}';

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

  // =====================================================
  // EKSPOR EXCEL
  // =====================================================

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
      TextCellValue('Kode Status'),
      TextCellValue('Validitas'),
      TextCellValue('Alamat'),
      TextCellValue('Keterangan'),
    ]);

    for (final record in _sortedRecords) {
      sheet.appendRow([
        TextCellValue(record.employeeId ?? '-'),
        TextCellValue(record.employeeName ?? 'Tidak diketahui'),
        TextCellValue(record.type == 'CHECK_IN' ? 'MASUK' : 'PULANG'),
        TextCellValue(record.dateLabel),
        TextCellValue(record.timeLabel),
        TextCellValue(record.latitude.toStringAsFixed(6)),
        TextCellValue(record.longitude.toStringAsFixed(6)),
        TextCellValue(record.accuracy.toStringAsFixed(1)),
        TextCellValue('${record.statusCode ?? '-'}'),
        TextCellValue(record.validity ?? 'VALID'),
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
        'rekap_absensi.xlsx',
        'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      );
    }
  }

  // =====================================================
  // EKSPOR FOTO ABSENSI ZIP
  // =====================================================

  Future<void> _downloadPhotosZip() async {
    if (!kIsWeb) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Unduh foto tersedia pada mode Web/browser.'),
        ),
      );
      return;
    }

    final archive = Archive();

    final records = _sortedRecords;

    var photoCount = 0;

    for (var index = 0; index < records.length; index++) {
      final record = records[index];

      var imageData = record.imagePath;

      if (!imageData.startsWith('data:image') && record.id != null) {
        try {
          imageData = await AttendanceApiService.getPhoto(
            accessToken: widget.user.accessToken,
            recordId: record.id!,
          );
        } catch (error) {
          if (!mounted) return;

          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Gagal memuat foto: $error')),
          );

          return;
        }
      }

      if (!imageData.startsWith('data:image')) continue;

      final comma = imageData.indexOf(',');

      if (comma < 0) continue;

      final bytes = base64Decode(imageData.substring(comma + 1));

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

    if (!mounted) return;

    if (photoCount == 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Tidak ada foto absensi untuk diunduh.'),
        ),
      );
      return;
    }

    final zipBytes = ZipEncoder().encode(archive);

    if (zipBytes != null) {
      downloadWebBytes(
        Uint8List.fromList(zipBytes),
        'foto_absensi.zip',
        'application/zip',
      );
    }
  }

  // =====================================================
  // EKSPOR REKAP BULANAN DOCX
  // =====================================================

  Future<void> _downloadMonthlyDocx(DateTime month) async {
    if (!kIsWeb) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Unduh dokumen bulanan tersedia di Web/browser.'),
        ),
      );
      return;
    }

    final monthKey = _monthKey(month);

    try {
      final bytes = await AttendanceApiService.downloadMonthlyDocx(
        accessToken: widget.user.accessToken,
        month: monthKey,
        unitCode: _selectedExportUnitCode,
      );

      downloadWebBytes(
        bytes,
        'rekap_absensi_$monthKey.docx',
        'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
      );
    } catch (error) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal mengunduh rekap DOCX: $error')),
      );
    }
  }

  // =====================================================
  // EKSPOR REKAP PER PEGAWAI ZIP
  // =====================================================

  Future<void> _downloadMonthlyEmployeeDocsZip(DateTime month) async {
    if (!kIsWeb) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Unduh ZIP rekap tersedia di Web/browser.'),
        ),
      );
      return;
    }

    final monthKey = _monthKey(month);

    try {
      final bytes = await AttendanceApiService.downloadMonthlyEmployeeDocsZip(
        accessToken: widget.user.accessToken,
        month: monthKey,
        unitCode: _selectedExportUnitCode,
      );

      downloadWebBytes(
        bytes,
        'rekap_absensi_per_pegawai_$monthKey.zip',
        'application/zip',
      );
    } catch (error) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal mengunduh ZIP rekap: $error')),
      );
    }
  }

  // =====================================================
  // EKSPOR FOTO BULANAN ZIP
  // =====================================================

  Future<void> _downloadMonthlyPhotosZip(DateTime month) async {
    if (!kIsWeb) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Unduh ZIP bulanan tersedia di Web/browser.'),
        ),
      );
      return;
    }

    final monthKey = _monthKey(month);

    try {
      final bytes = await AttendanceApiService.downloadMonthlyPhotosZip(
        accessToken: widget.user.accessToken,
        month: monthKey,
        unitCode: _selectedExportUnitCode,
      );

      downloadWebBytes(
        bytes,
        'foto_absensi_$monthKey.zip',
        'application/zip',
      );
    } catch (error) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal mengunduh ZIP foto: $error')),
      );
    }
  }

  // =====================================================
  // EKSPOR CSV
  // =====================================================

  void _downloadCsv() {
    if (!kIsWeb) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Unduh tersedia pada mode Web/browser.'),
        ),
      );
      return;
    }

    String csv(String value) => '"${value.replaceAll('"', '""')}"';

    final lines = <String>[
      'Email,Nama,Jenis,Tanggal,Jam,Latitude,Longitude,Akurasi,Kode Status,Validitas,Alamat,Keterangan',
    ];

    for (final record in _sortedRecords) {
      lines.add([
        csv(record.employeeId ?? '-'),
        csv(record.employeeName ?? 'Tidak diketahui'),
        csv(record.type == 'CHECK_IN' ? 'MASUK' : 'PULANG'),
        csv(record.dateLabel),
        csv(record.timeLabel),
        record.latitude.toStringAsFixed(6),
        record.longitude.toStringAsFixed(6),
        record.accuracy.toStringAsFixed(1),
        '${record.statusCode ?? '-'}',
        csv(record.validity ?? 'VALID'),
        csv(record.address),
        csv(AttendanceStatusService.calculateFromRecord(record).statusLabel),
      ].join(','));
    }

    downloadWebText(
      '\uFEFF${lines.join('\r\n')}',
      'rekap_absensi.csv',
      'text/csv;charset=utf-8',
    );
  }

  // =====================================================
  // EMPTY STATE
  // =====================================================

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

  // =====================================================
  // TAB ABSENSI
  // =====================================================

  Widget _buildAttendanceTab() {
    final records = _sortedRecords;

    final monthlyGroups = _recordsByMonth.entries.toList();

    final checkInCount =
        records.where((r) => r.type == 'CHECK_IN').length;

    final checkOutCount =
        records.where((r) => r.type == 'CHECK_OUT').length;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: _StatCard(
                  title: 'Total Rekaman',
                  value: '${records.length}',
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
                    width: 220,
                    child: DropdownButtonFormField<String>(
                      initialValue: _selectedExportUnitCode,
                      decoration: const InputDecoration(
                        labelText: 'Unit unduhan bulanan',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                      items: [
                        const DropdownMenuItem(
                          value: 'all',
                          child: Text('Semua unit'),
                        ),
                        ..._units.map(
                          (unit) => DropdownMenuItem(
                            value: unit.code,
                            child: Text(
                              unit.name,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                      ],
                      onChanged: (unitCode) {
                        if (unitCode != null) {
                          setState(() => _selectedExportUnitCode = unitCode);
                        }
                      },
                    ),
                  ),
                  ElevatedButton.icon(
                    onPressed: _downloadExcel,
                    icon: const Icon(Icons.table_view_rounded),
                    label: const Text('Excel'),
                  ),
                  ElevatedButton.icon(
                    onPressed: _showSelectMasterEmployeeDialog,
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
                'Riwayat Absensi • ${records.length} data',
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
                  : monthlyGroups.isEmpty
                      ? _emptyMenuState(
                          Icons.photo_camera_back_outlined,
                          'Belum ada data absensi.',
                        )
                      : ListView.builder(
                          padding: const EdgeInsets.all(8),
                          itemCount: monthlyGroups.length,
                          itemBuilder: (context, index) {
                            final group = monthlyGroups[index];
                            final month = group.key;
                            final monthRecords = group.value;
                            final unitGroups = _recordsByUnit(monthRecords);

                            return Card(
                              margin: const EdgeInsets.only(bottom: 8),
                              child: ExpansionTile(
                                initiallyExpanded: true,
                                leading: const Icon(
                                  Icons.calendar_month_rounded,
                                  color: Color(0xFF1565C0),
                                ),
                                title: Text(
                                  '${_monthNameOf(month.month)} ${month.year}',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                subtitle: Text('${monthRecords.length} data'),
                                children: [
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                      16,
                                      8,
                                      16,
                                      12,
                                    ),
                                    child: Wrap(
                                      spacing: 10,
                                      runSpacing: 8,
                                      children: [
                                        ElevatedButton.icon(
                                          onPressed: () =>
                                              _downloadMonthlyDocx(month),
                                          icon: const Icon(
                                            Icons.description_outlined,
                                          ),
                                          label: const Text('Rekap DOCX'),
                                        ),
                                        OutlinedButton.icon(
                                          onPressed: () =>
                                              _downloadMonthlyEmployeeDocsZip(
                                            month,
                                          ),
                                          icon: const Icon(
                                            Icons.folder_zip_outlined,
                                          ),
                                          label: const Text(
                                            'DOCX per pegawai ZIP',
                                          ),
                                        ),
                                        OutlinedButton.icon(
                                          onPressed: () =>
                                              _downloadMonthlyPhotosZip(month),
                                          icon: const Icon(
                                            Icons.folder_zip_outlined,
                                          ),
                                          label: const Text('Foto bulan ZIP'),
                                        ),
                                      ],
                                    ),
                                  ),
                                  for (final unitGroup in unitGroups.entries)
                                    ExpansionTile(
                                      initiallyExpanded: true,
                                      leading: Image.asset(
                                        'assets/images/bdp_logo.png',
                                        width: 24,
                                        height: 24,
                                        fit: BoxFit.contain,
                                      ),
                                      title: Text(
                                        unitGroup.key,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      subtitle: Text(
                                        '${unitGroup.value.length} data',
                                      ),
                                      children: [
                                        for (final record in unitGroup.value)
                                          _buildAttendanceRecordTile(record),
                                      ],
                                    ),
                                ],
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

  // =====================================================
  // DETAIL REKAMAN ABSENSI
  // =====================================================

  Widget _buildAttendanceRecordTile(AttendanceRecord record) {
    final isIn = record.type == 'CHECK_IN';

    final image = record.imagePath.startsWith('data:image')
        ? Image.memory(
            base64Decode(record.imagePath.split(',').last),
            width: 54,
            height: 54,
            fit: BoxFit.cover,
          )
        : const Icon(Icons.photo_camera_outlined);

    return Card(
      elevation: 0.5,
      color: const Color(0xFFF8FBFE),
      margin: const EdgeInsets.fromLTRB(8, 0, 8, 8),
      child: ListTile(
        onTap: () => _showAttendanceDetails(record),
        contentPadding: const EdgeInsets.all(8),
        leading: ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: SizedBox(width: 54, height: 54, child: image),
        ),
        title: Text(
          record.employeeName ?? 'Pegawai tidak diketahui',
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
        subtitle: Text(
          '${record.employeeId ?? '-'} • ${record.dateLabel} • ${record.timeLabel}\n'
          '${AttendanceStatusService.calculateFromRecord(record).statusLabel} '
          '• Validitas: ${record.validity ?? 'VALID'}\n'
          '${record.address}',
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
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
  }

  Future<String> _attendancePhoto(AttendanceRecord record) {
    if (record.imagePath.startsWith('data:image')) {
      return Future.value(record.imagePath);
    }

    final recordId = record.id;

    if (recordId == null) {
      return Future.error(
        StateError('ID foto absensi tidak tersedia.'),
      );
    }

    return _recordPhotoLookups.putIfAbsent(
      recordId,
      () => AttendanceApiService.getPhoto(
        accessToken: widget.user.accessToken,
        recordId: recordId,
      ),
    );
  }

  void _showAttendanceDetails(AttendanceRecord record) {
    final photoFuture = _attendancePhoto(record);

    final status = AttendanceStatusService.calculateFromRecord(record);

    final validity = (record.validity ?? 'VALID').toUpperCase();

    showDialog<void>(
      context: context,
      builder: (dialogContext) => Dialog(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 680,
            maxHeight: MediaQuery.sizeOf(dialogContext).height * 0.9,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: 360,
                  child: FutureBuilder<String>(
                    future: photoFuture,
                    builder: (context, snapshot) {
                      if (snapshot.hasError) {
                        return Center(
                          child: Padding(
                            padding: const EdgeInsets.all(20),
                            child: Text(
                              'Gagal memuat foto: ${snapshot.error}',
                              textAlign: TextAlign.center,
                            ),
                          ),
                        );
                      }

                      if (!snapshot.hasData) {
                        return const Center(
                          child: CircularProgressIndicator(),
                        );
                      }

                      final separator = snapshot.data!.indexOf(',');

                      if (separator < 0) {
                        return const Center(
                          child: Text('Format foto absensi tidak valid.'),
                        );
                      }

                      return Image.memory(
                        base64Decode(snapshot.data!.substring(separator + 1)),
                        fit: BoxFit.contain,
                      );
                    },
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        record.employeeName ?? 'Pegawai tidak diketahui',
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${record.employeeId ?? '-'} • ${record.dateLabel} • ${record.timeLabel} WIB',
                      ),
                      const SizedBox(height: 10),
                      Text(
                        record.type == 'CHECK_IN'
                            ? 'Jenis: Absen Masuk'
                            : 'Jenis: Absen Pulang',
                      ),
                      Text(
                        'Status ${record.statusCode ?? '-'}: ${status.statusLabel}',
                      ),
                      Text(
                        'Validitas: $validity',
                        style: TextStyle(
                          color: validity == 'VALID'
                              ? const Color(0xFF2E7D32)
                              : Colors.red,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Koordinat: ${record.latitude.toStringAsFixed(6)}, '
                        '${record.longitude.toStringAsFixed(6)} • '
                        'Akurasi: ${record.accuracy.toStringAsFixed(1)} m',
                      ),
                      const SizedBox(height: 4),
                      Text(record.address),
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton(
                          onPressed: () => Navigator.pop(dialogContext),
                          child: const Text('Tutup'),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // =====================================================
  // TAB PERMINTAAN AKUN
  // =====================================================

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
                                'ID Pegawai: ${employee.username}\n'
                                'Unit: ${employee.division}',
                              ),
                              isThreeLine: true,
                            ),
                            DropdownButtonFormField<String>(
                              initialValue: _units.any(
                                (unit) =>
                                    unit.code ==
                                    (_pendingUnitSelections[
                                            employee.serverId] ??
                                        employee.unitCode),
                              )
                                  ? (_pendingUnitSelections[
                                          employee.serverId] ??
                                      employee.unitCode)
                                  : null,
                              decoration: const InputDecoration(
                                labelText: 'Unit Penugasan',
                                border: OutlineInputBorder(),
                              ),
                              items: _units
                                  .map(
                                    (unit) => DropdownMenuItem<String>(
                                      value: unit.code,
                                      child: Text(unit.name),
                                    ),
                                  )
                                  .toList(),
                              onChanged: (value) {
                                if (value == null) return;

                                setState(() {
                                  _pendingUnitSelections[employee.serverId] =
                                      value;
                                });
                              },
                            ),
                            const SizedBox(height: 8),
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
                                      final unitCode = _pendingUnitSelections[
                                              employee.serverId] ??
                                          employee.unitCode;

                                      if (unitCode.isEmpty) {
                                        ScaffoldMessenger.of(context)
                                            .showSnackBar(
                                          const SnackBar(
                                            content: Text(
                                              'Pilih unit penugasan sebelum ACC.',
                                            ),
                                          ),
                                        );
                                        return;
                                      }

                                      await _updateEmployeeStatus(
                                        employee,
                                        'ACTIVE',
                                        unitCode: unitCode,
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
        Icon(
          selected
              ? Icons.person_add_alt_1_rounded
              : Icons.person_add_alt_1_outlined,
        ),
        if (_pendingEmployees.isNotEmpty)
          Positioned(
            top: -8,
            right: -12,
            child: Container(
              constraints: const BoxConstraints(
                minWidth: 18,
                minHeight: 18,
              ),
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

  // =====================================================
  // TAB DAFTAR PEGAWAI
  //
  // Bagian pertama:
  // Master pegawai dari database yang belum memiliki akun.
  //
  // Bagian kedua:
  // Akun pegawai yang sudah ACTIVE.
  // =====================================================

  
Widget _buildEmployeesTab() {
  return Column(
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
        child: Align(
          alignment: Alignment.centerRight,
          child: ElevatedButton.icon(
            onPressed: () => _showAddEmployeeDialog(),
            icon: const Icon(Icons.person_add_alt_1_rounded),
            label: const Text('Tambah Akun Pegawai'),
          ),
        ),
      ),

      Expanded(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            // =========================================
            // MASTER PEGAWAI YANG BELUM MEMILIKI AKUN
            // =========================================

            Text(
              'Master Pegawai - Belum Memiliki Akun '
              '(${_availableMasterEmployees.length})',
              style: const TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 15,
                color: Color(0xFF0A2540),
              ),
            ),

            const SizedBox(height: 10),

            if (_availableMasterEmployees.isEmpty)
              const Card(
                child: ListTile(
                  leading: Icon(
                    Icons.info_outline,
                    color: Colors.orange,
                  ),
                  title: Text(
                    'Tidak ada master pegawai yang tersedia.',
                  ),
                  subtitle: Text(
                    'Pastikan data master sudah diimpor '
                    'dan endpoint master pegawai mengembalikan data.',
                  ),
                ),
              )
            else
              ..._availableMasterEmployees.map((employee) {
                return Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    leading: const CircleAvatar(
                      backgroundColor: Color(0xFFE3F2FD),
                      child: Icon(
                        Icons.person_outline,
                        color: Color(0xFF1565C0),
                      ),
                    ),
                    title: Text(
                      employee.name,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    subtitle: Text(
                      'No. Staff: ${employee.employeeId}\n'
                      'Departemen: ${employee.department.isEmpty ? '-' : employee.department}',
                    ),
                    isThreeLine: true,
                    trailing: const Icon(
                      Icons.arrow_forward_ios_rounded,
                      size: 16,
                    ),
                    onTap: () {
                      _showAddEmployeeDialog(
                        selectedEmployee: employee,
                      );
                    },
                  ),
                );
              }),

            const SizedBox(height: 20),

            const Divider(),

            const SizedBox(height: 8),

            // =========================================
            // AKUN PEGAWAI YANG SUDAH AKTIF
            // =========================================

            Text(
              'Akun Pegawai Aktif (${_employees.length})',
              style: const TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 15,
                color: Color(0xFF0A2540),
              ),
            ),

            const SizedBox(height: 10),

            if (_employees.isEmpty)
              const Card(
                child: ListTile(
                  leading: Icon(
                    Icons.person_off_outlined,
                    color: Colors.grey,
                  ),
                  title: Text(
                    'Belum ada akun pegawai aktif.',
                  ),
                ),
              )
            else
              ..._employees.map((employee) {
                return Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    leading: const CircleAvatar(
                      child: Icon(Icons.person_outline),
                    ),
                    title: Text(
                      employee.name,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    subtitle: Text(
                      'No. Staff: ${employee.username}\n'
                      'Unit: ${employee.division} (${employee.unitCode})',
                    ),
                    isThreeLine: true,
                    trailing: PopupMenuButton<String>(
                      tooltip: 'Aksi pegawai',
                      onSelected: (action) {
                        if (action == 'edit') {
                          _showEditEmployeeDialog(employee);
                        } else if (action == 'delete') {
                          _confirmDeactivateEmployee(employee);
                        }
                      },
                      itemBuilder: (context) => [
                        const PopupMenuItem(
                          value: 'edit',
                          child: Row(
                            children: [
                              Icon(Icons.edit_outlined),
                              SizedBox(width: 12),
                              Text('Edit'),
                            ],
                          ),
                        ),
                        PopupMenuItem(
                          value: 'delete',
                          child: Row(
                            children: [
                              Icon(
                                Icons.delete_outline,
                                color: Colors.red,
                              ),
                              const SizedBox(width: 12),
                              const Text(
                                'Hapus',
                                style: TextStyle(color: Colors.red),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }),
          ],
        ),
      ),
    ],
  );
}


  // =====================================================
  // TAB PENGAJUAN IZIN
  // =====================================================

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
                    '${request.employeeId?.isNotEmpty == true ? '${request.employeeId} • ' : ''}'
                    '${request.reason}\n'
                    '$dateLabel\n'
                    '${request.details.isNotEmpty ? request.details : '-'}',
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

  // =====================================================
  // TAB PANTAU LOKASI
  // =====================================================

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
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                              ),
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
                                        'Lat: ${trace.latitude.toStringAsFixed(6)}, '
                                        'Long: ${trace.longitude.toStringAsFixed(6)} • '
                                        'Akurasi ±${trace.accuracy.toStringAsFixed(1)} m',
                                      );
                                    },
                                  )
                                : Text(
                                    '${trace.email} • ${trace.office}\n'
                                    '${DateFormat('HH:mm:ss').format(trace.recordedAt)} WIB\n'
                                    '$address\n'
                                    'Lat: ${trace.latitude.toStringAsFixed(6)}, '
                                    'Long: ${trace.longitude.toStringAsFixed(6)} • '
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

  // =====================================================
  // DISPOSE
  // =====================================================

  @override
  void dispose() {
    _pendingPollTimer?.cancel();
    super.dispose();
  }

  // =====================================================
  // BUILD UTAMA
  // =====================================================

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
                          style: TextStyle(
                            color: Colors.white70,
                            fontSize: 12,
                          ),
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
                ? _emptyMenuState(
                    Icons.error_outline,
                    _loadError!,
                  )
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
          const NavigationDestination(
            icon: Icon(Icons.fact_check_outlined),
            selectedIcon: Icon(Icons.fact_check_rounded),
            label: 'Absensi',
          ),
          NavigationDestination(
            icon: _pendingMenuIcon(),
            selectedIcon: _pendingMenuIcon(selected: true),
            label: 'Permintaan',
          ),
          const NavigationDestination(
            icon: Icon(Icons.groups_outlined),
            selectedIcon: Icon(Icons.groups_rounded),
            label: 'Pegawai',
          ),
          const NavigationDestination(
            icon: Icon(Icons.event_note_outlined),
            selectedIcon: Icon(Icons.event_note_rounded),
            label: 'Izin',
          ),
          const NavigationDestination(
            icon: Icon(Icons.location_searching_outlined),
            selectedIcon: Icon(Icons.location_searching_rounded),
            label: 'Lokasi',
          ),
        ],
      ),
    );
  }
}
