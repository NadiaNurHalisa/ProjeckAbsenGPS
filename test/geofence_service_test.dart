import 'package:flutter_test/flutter_test.dart';
import 'package:gps_attendance_app/models/office_unit.dart';
import 'package:gps_attendance_app/services/geofence_service.dart';
import 'package:gps_attendance_app/services/location_service.dart';

void main() {
  const puri = OfficeUnit(
    code: 'PURI',
    name: 'Kas Puri',
    latitude: -6.747130,
    longitude: 111.028010,
    radius: 100,
  );

  LocationDataResult location({
    double latitude = -6.747130,
    double longitude = 111.028010,
    double accuracy = 25,
  }) {
    return LocationDataResult(
      latitude: latitude,
      longitude: longitude,
      accuracy: accuracy,
      altitude: 0,
      shortTitle: 'Puri',
      fullAddress: 'Puri, Pati',
      village: '',
      district: '',
      regency: '',
      province: '',
      country: '',
      postalCode: '',
      road: '',
    );
  }

  test('accepts a precise position at its assigned unit', () {
    expect(
      GeofenceService.validate(location: location(), unit: puri),
      isNull,
    );
  });

  test('accepts GPS accuracy at the configured 300 meter limit', () {
    expect(
      GeofenceService.validate(
        location: location(accuracy: 300),
        unit: puri,
      ),
      isNull,
    );
  });

  test('rejects positions outside radius and inaccurate fixes', () {
    expect(
      GeofenceService.validate(
        location: location(latitude: -6.750000),
        unit: puri,
      ),
      contains('NON VALID'),
    );
    expect(
      GeofenceService.validate(
        location: location(accuracy: 300.1),
        unit: puri,
      ),
      contains('akurasi GPS'),
    );
  });
}
