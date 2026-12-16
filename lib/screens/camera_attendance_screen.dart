import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_compass/flutter_compass.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/attendance_record.dart';
import '../models/office_unit.dart';
import '../services/attendance_api_service.dart';
import '../services/database_service.dart';
import '../services/attendance_status_service.dart';
import '../services/location_service.dart';
import '../services/geofence_service.dart';
import '../services/web_attendance_service.dart';
import '../widgets/gps_watermark_overlay.dart';

class CameraAttendanceScreen extends StatefulWidget {
  final String attendanceType; // 'CHECK_IN' atau 'CHECK_OUT'
  final String employeeId;
  final String employeeName;
  final String accessToken;
  final OfficeUnit unit;
  final LocationDataResult initialLocation;

  const CameraAttendanceScreen({
    super.key,
    required this.attendanceType,
    required this.employeeId,
    required this.employeeName,
    required this.accessToken,
    required this.unit,
    required this.initialLocation,
  });

  @override
  State<CameraAttendanceScreen> createState() => _CameraAttendanceScreenState();
}

class _CameraAttendanceScreenState extends State<CameraAttendanceScreen> {
  CameraController? _cameraController;
  List<CameraDescription> _cameras = [];
  int _selectedCameraIndex = 0;

  LocationDataResult? _locationData;
  double? _compassHeading;
  StreamSubscription<CompassEvent>? _compassSub;
  Timer? _clockTimer;

  String _dateText = '';
  String _timeText = '';
  String? _captureStatusLabel;
  int? _captureStatusCode;
  bool _isInitializing = true;
  bool _isCapturing = false;
  File? _capturedRawFile;
  Uint8List? _capturedRawBytes;
  AttendanceRecord? _pendingRecord;
  Uint8List? _pendingWatermarkedBytes;
  String? _errorMessage;

  final GlobalKey _repaintBoundaryKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    _updateClock();
    _clockTimer =
        Timer.periodic(const Duration(seconds: 1), (_) => _updateClock());
    _initAllSensors();
  }

  DateTime _toJakartaTime(DateTime time) =>
      time.toUtc().add(const Duration(hours: 7));

  String _formatDate(DateTime now) {
    const weekdays = [
      'Senin',
      'Selasa',
      'Rabu',
      'Kamis',
      'Jumat',
      'Sabtu',
      'Minggu',
    ];
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'Mei',
      'Jun',
      'Jul',
      'Agu',
      'Sep',
      'Okt',
      'Nov',
      'Des',
    ];
    final weekday = weekdays[now.weekday - 1];
    final month = months[now.month - 1];
    return '$weekday, ${now.day.toString().padLeft(2, '0')} $month ${now.year}';
  }

  void _updateClock() {
    final now = _toJakartaTime(DateTime.now());
    if (mounted) {
      setState(() {
        _dateText = _formatDate(now);
        _timeText = DateFormat('HH:mm').format(now);
      });
    }
  }

  bool get _hasSecureCameraOrigin {
    if (!kIsWeb) return true;
    final uri = Uri.base;
    final host = uri.host.toLowerCase();
    return uri.scheme == 'https' ||
        host == 'localhost' ||
        host.endsWith('.localhost') ||
        host == '127.0.0.1' ||
        host == '::1';
  }

  Future<void> _initAllSensors() async {
    try {
      if (!_hasSecureCameraOrigin) {
        throw Exception(
          'Kamera Web memerlukan HTTPS. Alamat HTTP melalui IP jaringan '
          'tidak diizinkan browser. Gunakan HTTPS dengan sertifikat tepercaya, '
          'atau buka http://localhost:5000 pada komputer server.',
        );
      }

      final validationError = GeofenceService.validate(
        location: widget.initialLocation,
        unit: widget.unit,
      );
      if (validationError != null) throw StateError(validationError);
      _locationData = widget.initialLocation;

      // 1. Inisialisasi Kamera
      _cameras = await availableCameras();
      if (_cameras.isEmpty) {
        throw Exception('Kamera tidak ditemukan pada perangkat.');
      }
      await _startCamera(_selectedCameraIndex);

      // 2. Listener Kompas
      _compassSub = FlutterCompass.events?.listen((event) {
        if (mounted) {
          setState(() {
            _compassHeading = event.heading;
          });
        }
      });

      if (mounted) {
        setState(() {
          _isInitializing = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = e.toString().replaceAll('Exception: ', '');
          _isInitializing = false;
        });
      }
    }
  }

  Future<void> _startCamera(int index) async {
    if (_cameraController != null) {
      await _cameraController!.dispose();
    }
    final controller = CameraController(
      _cameras[index],
      ResolutionPreset.high,
      enableAudio: false,
    );
    await controller.initialize();
    if (!mounted) {
      await controller.dispose();
      return;
    }
    setState(() {
      _cameraController = controller;
    });
  }

  Future<void> _switchCamera() async {
    if (_cameras.length < 2) return;
    _selectedCameraIndex = (_selectedCameraIndex + 1) % _cameras.length;
    await _startCamera(_selectedCameraIndex);
  }

  Future<void> _captureAndBurnWatermark() async {
    if (_cameraController == null || !_cameraController!.value.isInitialized)
      return;
    if (_locationData == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Menunggu kunci lokasi GPS...')),
      );
      return;
    }

    setState(() => _isCapturing = true);

    try {
      final freshLocation = await LocationService.getCurrentLocationDetails();
      final locationError = GeofenceService.validate(
        location: freshLocation,
        unit: widget.unit,
      );
      if (locationError != null) throw StateError(locationError);
      if (!mounted) return;
      setState(() => _locationData = freshLocation);

      final captureTimestamp = DateTime.now();
      final captureTimeWib = _toJakartaTime(captureTimestamp);
      final hasPermit = await AttendanceStatusService.hasApprovedPermitOnDate(
        employeeId: widget.employeeId,
        employeeName: widget.employeeName,
        date: captureTimeWib,
      );
      final attendanceStatus = AttendanceStatusService.calculate(
        type: widget.attendanceType,
        attendanceTime: captureTimeWib,
        hasPermit: hasPermit,
      );
      if (!mounted) return;
      setState(() {
        _captureStatusLabel = attendanceStatus.statusLabel;
        _captureStatusCode = attendanceStatus.statusCode;
        _dateText = _formatDate(captureTimeWib);
        _timeText = DateFormat('HH:mm').format(captureTimeWib);
      });

      // 1. Ambil foto langsung dari kamera
      final XFile photo = await _cameraController!.takePicture();
      if (kIsWeb) {
        final bytes = await photo.readAsBytes();
        setState(() => _capturedRawBytes = bytes);
      } else {
        setState(() => _capturedRawFile = File(photo.path));
      }

      // Tunggu preview foto dan watermark benar-benar ter-render.
      await WidgetsBinding.instance.endOfFrame;
      await Future.delayed(const Duration(milliseconds: 100));
      if (!mounted) return;

      // 2. Tangkap gabungan Foto + Overlay GPS menjadi gambar permanen (PNG/JPG)
      final boundaryContext = _repaintBoundaryKey.currentContext;
      if (boundaryContext == null) {
        throw Exception('Pratinjau kamera belum siap. Coba tekan tombol lagi.');
      }
      final renderObject = boundaryContext.findRenderObject();
      if (renderObject is! RenderRepaintBoundary) {
        throw Exception('Area pratinjau kamera belum siap.');
      }
      final RenderRepaintBoundary boundary = renderObject;
      final ui.Image image = await boundary.toImage(pixelRatio: 2.5);
      final ByteData? byteData =
          await image.toByteData(format: ui.ImageByteFormat.png);

      if (byteData == null) {
        throw Exception('Gagal memproses watermark foto.');
      }

      final Uint8List pngBytes = byteData.buffer.asUint8List();

      final now = captureTimestamp;
      final record = AttendanceRecord(
        type: widget.attendanceType,
        timestamp: now.toIso8601String(),
        dateLabel: DateFormat('EEEE, dd MMMM yyyy').format(captureTimestamp),
        timeLabel: DateFormat('HH:mm').format(captureTimeWib),
        latitude: _locationData!.latitude,
        longitude: _locationData!.longitude,
        accuracy: _locationData!.accuracy,
        altitude: _locationData!.altitude,
        heading: _compassHeading,
        address: _locationData!.fullAddress,
        employeeId: widget.employeeId,
        employeeName: widget.employeeName,
        hasPermit: attendanceStatus.hasPermit,
        lateMinutes: attendanceStatus.lateMinutes,
        earlyLeaveMinutes: attendanceStatus.earlyLeaveMinutes,
        statusLabel: attendanceStatus.statusLabel,
        statusCode: attendanceStatus.statusCode,
        validity: 'VALID',
        imagePath:
            kIsWeb ? 'data:image/png;base64,${base64Encode(pngBytes)}' : '',
      );

      setState(() {
        _pendingRecord = record;
        _pendingWatermarkedBytes = pngBytes;
        _isCapturing = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _capturedRawFile = null;
          _capturedRawBytes = null;
          _captureStatusLabel = null;
          _captureStatusCode = null;
          _pendingRecord = null;
          _pendingWatermarkedBytes = null;
          _isCapturing = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Gagal mengambil foto: $e')),
        );
      }
    }
  }

  Future<void> _discardPendingPhoto() async {
    if (_pendingRecord == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Buang hasil foto?'),
        content: const Text(
          'Foto ini belum disimpan. Hapus foto dan kembali tanpa mencatat absensi?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Batal'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: TextButton.styleFrom(foregroundColor: Colors.red),
            child: const Text('Hapus'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    Navigator.pop(context, false);
  }

  Future<void> _submitPendingAttendance() async {
    final record = _pendingRecord;
    final pngBytes = _pendingWatermarkedBytes;
    if (record == null || pngBytes == null || _isCapturing) return;

    setState(() => _isCapturing = true);
    try {
      final imageData = 'data:image/png;base64,${base64Encode(pngBytes)}';
      final response = await AttendanceApiService.submit(
        accessToken: widget.accessToken,
        record: record,
        imageData: imageData,
      );
      if (response['status'] != 'success' || response['validity'] != 'VALID') {
        throw const FormatException(
          'Server tidak mengonfirmasi absensi sebagai VALID.',
        );
      }

      if (kIsWeb) {
        await WebAttendanceService.insertRecord(record);
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: Colors.teal,
            content: Text(
              'Absensi ${widget.attendanceType == 'CHECK_IN' ? 'Masuk' : 'Pulang'} berhasil disimpan permanen di Web.',
            ),
          ),
        );
        Navigator.pop(context, true);
        return;
      }

      final directory = await getApplicationDocumentsDirectory();
      final fileName =
          'ABSEN_${widget.attendanceType}_${DateTime.now().millisecondsSinceEpoch}.png';
      final savedPath = p.join(directory.path, fileName);
      await File(savedPath).writeAsBytes(pngBytes);

      final androidRecord = AttendanceRecord(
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
        employeeId: record.employeeId,
        employeeName: record.employeeName,
        hasPermit: record.hasPermit,
        lateMinutes: record.lateMinutes,
        earlyLeaveMinutes: record.earlyLeaveMinutes,
        statusLabel: record.statusLabel,
        statusCode: record.statusCode,
        validity: record.validity,
        imagePath: savedPath,
      );
      await DatabaseService.instance.insertRecord(androidRecord);

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: Colors.teal,
          content: Text(
            'Absensi ${widget.attendanceType == 'CHECK_IN' ? 'Masuk' : 'Pulang'} berhasil disimpan!',
          ),
        ),
      );
      Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      setState(() => _isCapturing = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal menyimpan absensi: $error')),
      );
    }
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    _compassSub?.cancel();
    _cameraController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isCheckIn = widget.attendanceType == 'CHECK_IN';

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(
          isCheckIn ? 'Foto Absensi Masuk' : 'Foto Absensi Pulang',
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Perbarui GPS',
            onPressed: _isCapturing || _pendingRecord != null
                ? null
                : () async {
                    try {
                      final location =
                          await LocationService.getCurrentLocationDetails();
                      final error = GeofenceService.validate(
                        location: location,
                        unit: widget.unit,
                      );
                      if (error != null) throw StateError(error);
                      if (mounted) setState(() => _locationData = location);
                    } catch (error) {
                      if (!mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('$error')),
                      );
                    }
                  },
          ),
        ],
      ),
      body: _errorMessage != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.gps_off,
                        color: Colors.blueAccent, size: 56),
                    const SizedBox(height: 12),
                    Text(
                      _errorMessage!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white, fontSize: 15),
                    ),
                    const SizedBox(height: 20),
                    ElevatedButton(
                      onPressed: () {
                        setState(() {
                          _errorMessage = null;
                          _isInitializing = true;
                        });
                        _initAllSensors();
                      },
                      child: const Text('Coba Lagi'),
                    ),
                  ],
                ),
              ),
            )
          : Column(
              children: [
                // Area Preview Kamera + Watermark GPS (RepaintBoundary)
                Expanded(
                  child: Center(
                    child: AspectRatio(
                      aspectRatio: 3 / 4,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(16),
                        child: RepaintBoundary(
                          key: _repaintBoundaryKey,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              if (_pendingWatermarkedBytes != null)
                                Image.memory(
                                  _pendingWatermarkedBytes!,
                                  fit: BoxFit.cover,
                                )
                              else if (_capturedRawBytes != null)
                                Image.memory(_capturedRawBytes!,
                                    fit: BoxFit.cover)
                              else if (_capturedRawFile != null)
                                Image.file(_capturedRawFile!, fit: BoxFit.cover)
                              else if (_cameraController != null &&
                                  _cameraController!.value.isInitialized)
                                CameraPreview(_cameraController!)
                              else
                                const Center(
                                  child: CircularProgressIndicator(
                                    color: Colors.blue,
                                  ),
                                ),

                              // Overlay Telemetry GPS Real-Time
                              if (_pendingWatermarkedBytes == null)
                                GpsWatermarkOverlay(
                                  location: _locationData,
                                  heading: _compassHeading,
                                  dateText: _dateText,
                                  timeText: _timeText,
                                  attendanceType: widget.attendanceType,
                                  employeeId: widget.employeeId,
                                  employeeName: widget.employeeName,
                                  statusLabel: _captureStatusLabel,
                                  statusCode: _captureStatusCode,
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),

                // Status Bar GPS & Kontrol Shutter (Style Gambar 3)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
                  decoration: const BoxDecoration(
                    color: Color(0xFF121212),
                    borderRadius:
                        BorderRadius.vertical(top: Radius.circular(24)),
                  ),
                  child: Column(
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            _locationData != null
                                ? Icons.gps_fixed
                                : Icons.gps_not_fixed,
                            color: _locationData != null
                                ? Colors.greenAccent
                                : Colors.blueAccent,
                            size: 16,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            _locationData != null
                                ? 'GPS Terkunci (Akurasi Â±${_locationData!.accuracy.toStringAsFixed(1)}m)'
                                : kIsWeb
                                    ? 'Mendeteksi lokasi melalui browser...'
                                    : 'Mengunci sinyal satelit GPS...',
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            kIsWeb
                                ? Icons.info_outline
                                : Icons.verified_user_outlined,
                            color:
                                kIsWeb ? Colors.blueAccent : Colors.greenAccent,
                            size: 14,
                          ),
                          const SizedBox(width: 5),
                          Flexible(
                            child: Text(
                              kIsWeb
                                  ? 'Web tidak dapat memverifikasi Fake GPS.'
                                  : 'Pemeriksaan mock GPS aktif saat menyimpan.',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                color: Colors.white60,
                                fontSize: 10,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      if (_pendingRecord != null)
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed:
                                    _isCapturing ? null : _discardPendingPhoto,
                                icon: const Icon(Icons.delete_outline),
                                label: const Text('Hapus'),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: Colors.white,
                                  side: const BorderSide(color: Colors.white54),
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: ElevatedButton.icon(
                                onPressed: _isCapturing
                                    ? null
                                    : _submitPendingAttendance,
                                icon: _isCapturing
                                    ? const SizedBox(
                                        width: 18,
                                        height: 18,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: Colors.white,
                                        ),
                                      )
                                    : const Icon(Icons.cloud_upload_outlined),
                                label: Text(
                                  _isCapturing
                                      ? 'Menyimpan...'
                                      : 'Simpan Absen',
                                ),
                              ),
                            ),
                          ],
                        )
                      else
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceAround,
                          children: [
                            IconButton(
                              onPressed: _isCapturing ? null : _switchCamera,
                              icon: const Icon(
                                Icons.cameraswitch_rounded,
                                color: Colors.white,
                                size: 30,
                              ),
                            ),
                            GestureDetector(
                              onTap: (_isCapturing || _isInitializing)
                                  ? null
                                  : _captureAndBurnWatermark,
                              child: Container(
                                width: 72,
                                height: 72,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: const Color(0xFFFF9800),
                                    width: 4,
                                  ),
                                ),
                                padding: const EdgeInsets.all(5),
                                child: Container(
                                  decoration: BoxDecoration(
                                    color: _isCapturing
                                        ? Colors.grey
                                        : const Color(0xFFFF9800),
                                    shape: BoxShape.circle,
                                  ),
                                  child: _isCapturing
                                      ? const Padding(
                                          padding: EdgeInsets.all(16),
                                          child: CircularProgressIndicator(
                                            color: Colors.white,
                                            strokeWidth: 2.5,
                                          ),
                                        )
                                      : const Icon(
                                          Icons.camera_alt_rounded,
                                          color: Colors.white,
                                          size: 32,
                                        ),
                                ),
                              ),
                            ),
                            IconButton(
                              onPressed: _isCapturing
                                  ? null
                                  : () => Navigator.pop(context),
                              icon: const Icon(
                                Icons.close_rounded,
                                color: Colors.white,
                                size: 30,
                              ),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
              ],
            ),
    );
  }
}
