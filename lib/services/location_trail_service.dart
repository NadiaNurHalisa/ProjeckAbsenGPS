import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:permission_handler/permission_handler.dart';

import '../models/location_trace.dart';
import 'api_service.dart';
import 'location_service.dart';

class LocationTrailService {
  static const _recordInterval = Duration(minutes: 10);
  static StreamSubscription<Position>? _positionSubscription;
  static Timer? _webTimer;
  static Timer? _shiftEndTimer;
  static String? _accessToken;
  static DateTime? _lastAttemptAt;
  static void Function(String message)? onError;
  static void Function(bool active)? onTrackingStateChanged;

  static bool get isTracking =>
      _positionSubscription != null || _webTimer != null;

  static Future<void> start({
    required String accessToken,
    void Function(String message)? onTrackingError,
    void Function(bool active)? onStateChanged,
  }) async {
    if (accessToken.isEmpty) throw StateError('Token sesi tidak tersedia.');
    if (!_isWithinWorkHours(_jakartaNow())) {
      await stop();
      return;
    }
    if (isTracking && _accessToken == accessToken) return;

    await stop();
    _accessToken = accessToken;
    _lastAttemptAt = null;
    onError = onTrackingError;
    onTrackingStateChanged = onStateChanged;

    try {
      await _requestLocationPermissions();
      if (!_isWithinWorkHours(_jakartaNow())) {
        await stop();
        return;
      }
      _shiftEndTimer = Timer.periodic(const Duration(minutes: 1), (_) {
        if (!_isWithinWorkHours(_jakartaNow())) unawaited(stop());
      });
      if (kIsWeb) {
        await _captureWebLocation();
        _webTimer = Timer.periodic(
          _recordInterval,
          (_) => unawaited(_captureWebLocation()),
        );
        onTrackingStateChanged?.call(true);
        return;
      }

      final settings = defaultTargetPlatform == TargetPlatform.android
          ? AndroidSettings(
              accuracy: LocationAccuracy.high,
              distanceFilter: 0,
              intervalDuration: _recordInterval,
              foregroundNotificationConfig: const ForegroundNotificationConfig(
                notificationTitle: 'Pelacakan lokasi kerja aktif',
                notificationText:
                    'Lokasi direkam setiap 10 menit pada jam kerja.',
                notificationChannelName: 'Pelacakan lokasi kerja',
                enableWakeLock: true,
                setOngoing: true,
              ),
            )
          : const LocationSettings(
              accuracy: LocationAccuracy.high,
              distanceFilter: 0,
            );
      _positionSubscription = Geolocator.getPositionStream(
        locationSettings: settings,
      ).listen(
        (position) => unawaited(_recordPosition(position)),
        onError: (Object error, StackTrace stackTrace) {
          _reportError('Pelacakan lokasi terhenti: $error');
          unawaited(stop());
        },
      );
      onTrackingStateChanged?.call(true);
    } catch (_) {
      await stop();
      rethrow;
    }
  }

  static Future<void> stop() async {
    final wasTracking = isTracking;
    _webTimer?.cancel();
    _webTimer = null;
    _shiftEndTimer?.cancel();
    _shiftEndTimer = null;
    final subscription = _positionSubscription;
    _positionSubscription = null;
    if (subscription != null) await subscription.cancel();
    _accessToken = null;
    _lastAttemptAt = null;
    onError = null;
    if (wasTracking) onTrackingStateChanged?.call(false);
    onTrackingStateChanged = null;
  }

  static Future<void> captureNow() async {
    if (kIsWeb && _accessToken != null) await _captureWebLocation();
  }

  static Future<List<LocationTrace>> getTraces({
    required String accessToken,
    required DateTime date,
    String? employeeId,
  }) async {
    final response = await ApiService.get(
      '/admin/location-traces',
      token: accessToken,
      queryParameters: {
        'date':
            '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}',
        if (employeeId != null && employeeId.isNotEmpty)
          'employeeId': employeeId,
      },
    );
    final traces = response['traces'];
    if (traces is! List) {
      throw const ApiException('Riwayat lokasi dari server tidak valid.');
    }
    return traces
        .whereType<Map<String, dynamic>>()
        .map(LocationTrace.fromJson)
        .toList();
  }

  static Future<bool> synchronizeAttendanceSession({
    required String accessToken,
    required bool hasLocalCheckIn,
    required bool hasLocalCheckOut,
  }) async {
    final response = await ApiService.get(
      '/attendance/session',
      token: accessToken,
    );
    var checkedIn = response['checkedIn'] == true;
    var active = response['active'] == true;

    if (!checkedIn && hasLocalCheckIn && !hasLocalCheckOut) {
      await ApiService.post(
        '/attendance/check-in',
        token: accessToken,
      );
      checkedIn = true;
      active = true;
    }
    if (active && hasLocalCheckOut) {
      await ApiService.post(
        '/attendance/check-out',
        token: accessToken,
      );
      active = false;
    }
    return checkedIn && active;
  }

  static Future<void> _requestLocationPermissions() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      throw StateError('Layanan GPS tidak aktif. Harap aktifkan lokasi.');
    }

    if (kIsWeb) {
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        throw StateError('Izin lokasi browser ditolak.');
      }
      return;
    }

    if (defaultTargetPlatform == TargetPlatform.android) {
      var whileInUse = await Permission.locationWhenInUse.status;
      if (!whileInUse.isGranted) {
        whileInUse = await Permission.locationWhenInUse.request();
      }
      if (!whileInUse.isGranted) {
        throw StateError('Izin lokasi saat aplikasi digunakan diperlukan.');
      }

      var always = await Permission.locationAlways.status;
      if (!always.isGranted) {
        always = await Permission.locationAlways.request();
      }
      if (!always.isGranted) {
        throw StateError(
          'Izinkan lokasi "Setiap saat" pada Pengaturan aplikasi agar pelacakan tetap berjalan di latar belakang.',
        );
      }

      final notification = await Permission.notification.request();
      if (!notification.isGranted) {
        throw StateError(
          'Izin notifikasi diperlukan agar status pelacakan latar belakang terlihat.',
        );
      }
      return;
    }

    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever) {
      throw StateError('Izin lokasi ditolak.');
    }
  }

  static Future<void> _captureWebLocation() async {
    if (!_isWithinWorkHours(_jakartaNow())) {
      await stop();
      return;
    }
    try {
      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
        ),
      );
      await _recordPosition(position);
    } catch (error) {
      _reportError('Gagal mengambil lokasi browser: $error');
    }
  }

  static Future<void> _recordPosition(Position position) async {
    final now = _jakartaNow();
    if (!_isWithinWorkHours(now)) {
      await stop();
      return;
    }
    if (defaultTargetPlatform == TargetPlatform.android && position.isMocked) {
      _reportError('Lokasi tiruan terdeteksi; rekaman ini tidak dikirim.');
      return;
    }
    final lastAttempt = _lastAttemptAt;
    if (lastAttempt != null && now.difference(lastAttempt) < _recordInterval) {
      return;
    }
    final token = _accessToken;
    if (token == null) return;

    _lastAttemptAt = now;
    try {
      final address = await LocationService.getAddressForCoordinates(
        position.latitude,
        position.longitude,
      );
      await ApiService.post(
        '/location-traces',
        token: token,
        body: {
          'recordedAt': DateTime.now().toUtc().toIso8601String(),
          'latitude': position.latitude,
          'longitude': position.longitude,
          'accuracy': position.accuracy,
          'address': address,
        },
      );
    } catch (error) {
      _reportError('Gagal mengirim rekaman lokasi ke server: $error');
    }
  }

  static DateTime _jakartaNow() =>
      DateTime.now().toUtc().add(const Duration(hours: 7));

  static bool _isWithinWorkHours(DateTime jakartaTime) {
    final minuteOfDay = jakartaTime.hour * 60 + jakartaTime.minute;
    return minuteOfDay >= 7 * 60 + 30 && minuteOfDay < 16 * 60 + 30;
  }

  static void _reportError(String message) {
    debugPrint(message);
    onError?.call(message);
  }
}
