import 'dart:math' as math;

import '../models/office_unit.dart';
import 'location_service.dart';

class GeofenceService {
  static const maximumAccuracyMeters = 300.0;
  static const _earthRadiusMeters = 6371000.0;

  static double distanceMeters(
    double latitude,
    double longitude,
    double targetLatitude,
    double targetLongitude,
  ) {
    final latitudeDelta = _degreesToRadians(targetLatitude - latitude);
    final longitudeDelta = _degreesToRadians(targetLongitude - longitude);
    final haversine = math.pow(math.sin(latitudeDelta / 2), 2) +
        math.cos(_degreesToRadians(latitude)) *
            math.cos(_degreesToRadians(targetLatitude)) *
            math.pow(math.sin(longitudeDelta / 2), 2);
    final boundedHaversine = haversine.clamp(0.0, 1.0);
    return _earthRadiusMeters *
        2 *
        math.atan2(
          math.sqrt(boundedHaversine),
          math.sqrt(1 - boundedHaversine),
        );
  }

  static String? validate({
    required LocationDataResult location,
    required OfficeUnit unit,
  }) {
    if (!location.accuracy.isFinite ||
        location.accuracy < 0 ||
        location.accuracy > maximumAccuracyMeters) {
      return 'Absensi NON VALID: akurasi GPS harus 300 meter atau lebih baik.';
    }

    final distance = distanceMeters(
      location.latitude,
      location.longitude,
      unit.latitude,
      unit.longitude,
    );
    if (distance > unit.radius) {
      return 'Absensi NON VALID: jarak ${distance.toStringAsFixed(1)} m '
          'dari ${unit.name} melebihi radius ${unit.radius.toStringAsFixed(0)} m.';
    }
    return null;
  }

  static double _degreesToRadians(double degrees) => degrees * math.pi / 180;
}
