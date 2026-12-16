import 'dart:convert';

import 'package:geocoding/geocoding.dart';
import 'package:geolocator/geolocator.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

class LocationDataResult {
  final double latitude;
  final double longitude;
  final double accuracy;
  final double altitude;
  final String shortTitle;
  final String fullAddress;
  final String village;
  final String district;
  final String regency;
  final String province;
  final String country;
  final String postalCode;
  final String road;

  LocationDataResult({
    required this.latitude,
    required this.longitude,
    required this.accuracy,
    required this.altitude,
    required this.shortTitle,
    required this.fullAddress,
    required this.village,
    required this.district,
    required this.regency,
    required this.province,
    required this.country,
    required this.postalCode,
    required this.road,
  });
}

class _ResolvedAddress {
  final String shortTitle;
  final String fullAddress;
  final String village;
  final String district;
  final String regency;
  final String province;
  final String country;
  final String postalCode;
  final String road;

  const _ResolvedAddress({
    required this.shortTitle,
    required this.fullAddress,
    required this.village,
    required this.district,
    required this.regency,
    required this.province,
    required this.country,
    required this.postalCode,
    required this.road,
  });
}

class LocationService {
  static Future<LocationDataResult> getCurrentLocationDetails({
    bool resolveAddress = true,
  }) async {
    bool serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      throw Exception('Layanan GPS tidak aktif. Harap aktifkan lokasi.');
    }

    LocationPermission permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
      if (permission == LocationPermission.denied) {
        throw Exception('Izin lokasi ditolak.');
      }
    }

    if (permission == LocationPermission.deniedForever) {
      throw Exception(
          'Izin lokasi ditolak permanen. Buka pengaturan aplikasi.');
    }

    final Position position = await Geolocator.getCurrentPosition(
      desiredAccuracy: LocationAccuracy.bestForNavigation,
    );
    if (!kIsWeb &&
        defaultTargetPlatform == TargetPlatform.android &&
        position.isMocked) {
      throw Exception(
        'Lokasi tiruan (mock GPS) terdeteksi. Matikan aplikasi Fake GPS dan coba lagi.',
      );
    }

    final address = resolveAddress
        ? await _resolveAddress(
            position.latitude,
            position.longitude,
          ).timeout(
            const Duration(seconds: 8),
            onTimeout: () => const _ResolvedAddress(
              shortTitle: 'Lokasi Terdeteksi',
              fullAddress: 'Nama desa/kecamatan/kabupaten tidak tersedia',
              village: '',
              district: '',
              regency: '',
              province: '',
              country: '',
              postalCode: '',
              road: '',
            ),
          )
        : const _ResolvedAddress(
            shortTitle: 'Lokasi Terdeteksi',
            fullAddress: '',
            village: '',
            district: '',
            regency: '',
            province: '',
            country: '',
            postalCode: '',
            road: '',
          );

    return LocationDataResult(
      latitude: position.latitude,
      longitude: position.longitude,
      accuracy: position.accuracy,
      altitude: position.altitude,
      shortTitle: address.shortTitle,
      fullAddress: address.fullAddress,
      village: address.village,
      district: address.district,
      regency: address.regency,
      province: address.province,
      country: address.country,
      postalCode: address.postalCode,
      road: address.road,
    );
  }

  static Future<String> getAddressForCoordinates(
    double latitude,
    double longitude,
  ) async {
    final address = await _resolveAddress(latitude, longitude);
    return address.fullAddress;
  }

  static Future<_ResolvedAddress> _resolveAddress(
    double latitude,
    double longitude,
  ) async {
    String village = '';
    String district = '';
    String regency = '';
    String province = '';
    String country = '';
    String postalCode = '';
    String road = '';

    try {
      if (kIsWeb) {
        final address = await _fetchNominatimAddress(
          latitude,
          longitude,
          zoom: 18,
        );
        _applyNominatimAddress(
          address,
          onVillage: (value) => village = value,
          onDistrict: (value) => district = value,
          onRegency: (value) => regency = value,
          onProvince: (value) => province = value,
          onCountry: (value) => country = value,
          onPostalCode: (value) => postalCode = value,
          onRoad: (value) => road = value,
        );

        // Reverse geocoding may select a nearby road at high zoom. At zoom 13,
        // Nominatim commonly resolves the containing village/kelurahan instead.
        if (village.isEmpty || district.isEmpty) {
          final broaderAddress = await _fetchNominatimAddress(
            latitude,
            longitude,
            zoom: 13,
          );
          _applyNominatimAddress(
            broaderAddress,
            onVillage: (value) {
              if (village.isEmpty) village = value;
            },
            onDistrict: (value) {
              if (district.isEmpty) district = value;
            },
            onRegency: (value) {
              if (regency.isEmpty) regency = value;
            },
            onProvince: (value) {
              if (province.isEmpty) province = value;
            },
            onCountry: (value) {
              if (country.isEmpty) country = value;
            },
            onPostalCode: (value) {
              if (postalCode.isEmpty) postalCode = value;
            },
            onRoad: (value) {
              if (road.isEmpty) road = value;
            },
          );
        }
      } else {
        final placemarks = await placemarkFromCoordinates(
          latitude,
          longitude,
        );

        if (placemarks.isNotEmpty) {
          final place = placemarks.first;
          village = _firstNonEmpty([
            place.subLocality,
            place.locality,
          ]);
          district = _firstNonEmpty([
            place.locality,
            place.subAdministrativeArea,
          ]);
          regency = _firstNonEmpty([
            place.subAdministrativeArea,
            place.locality,
          ]);
          province = place.administrativeArea ?? '';
          country = place.country ?? '';
          postalCode = place.postalCode ?? '';
          road = place.street ?? '';
        }
      }
    } catch (error) {
      debugPrint('Reverse geocoding gagal: $error');
    }

    if (kIsWeb && district.isEmpty) {
      try {
        final result = await _fetchBigDataCloudAddress(
          latitude,
          longitude,
        );
        district = _findAdministrativeName(
          result,
          (description) => description.contains('kecamatan'),
        );
        final officialRegency = _findAdministrativeName(
          result,
          (description) => description.contains('kabupaten'),
        );
        if (officialRegency.isNotEmpty) regency = officialRegency;
      } catch (error) {
        debugPrint('Pencarian kecamatan cadangan gagal: $error');
      }
    }

    final regionParts = <String>[
      if (road.isNotEmpty) road,
      if (district.isNotEmpty) 'Kecamatan $district',
      if (regency.isNotEmpty) 'Kabupaten/Kota $regency',
      if (province.isNotEmpty) 'Provinsi $province',
      if (postalCode.isNotEmpty) postalCode,
      if (country.isNotEmpty) country,
    ];
    final fullAddress = regionParts.isNotEmpty
        ? regionParts.join(', ')
        : 'Nama desa/kecamatan/kabupaten tidak tersedia';
    final shortTitle = village.isNotEmpty ? village : 'Lokasi Terdeteksi';

    return _ResolvedAddress(
      shortTitle: shortTitle,
      fullAddress: fullAddress,
      village: village,
      district: district,
      regency: regency,
      province: province,
      country: country,
      postalCode: postalCode,
      road: road,
    );
  }

  static Future<Map<String, dynamic>> _fetchNominatimAddress(
    double latitude,
    double longitude, {
    required int zoom,
  }) async {
    final response = await http.get(
      Uri.https('nominatim.openstreetmap.org', '/reverse', {
        'format': 'jsonv2',
        'lat': latitude.toString(),
        'lon': longitude.toString(),
        'zoom': zoom.toString(),
        'addressdetails': '1',
      }),
      headers: const {'Accept': 'application/json'},
    ).timeout(const Duration(seconds: 8));

    if (response.statusCode != 200) {
      throw Exception(
        'Layanan pencarian alamat mengembalikan ${response.statusCode}.',
      );
    }

    final result = jsonDecode(response.body) as Map<String, dynamic>;
    return result['address'] as Map<String, dynamic>? ?? {};
  }

  static Future<Map<String, dynamic>> _fetchBigDataCloudAddress(
    double latitude,
    double longitude,
  ) async {
    final response = await http.get(
      Uri.https('api.bigdatacloud.net', '/data/reverse-geocode-client', {
        'latitude': latitude.toString(),
        'longitude': longitude.toString(),
        'localityLanguage': 'id',
      }),
      headers: const {'Accept': 'application/json'},
    ).timeout(const Duration(seconds: 8));

    if (response.statusCode != 200) {
      throw Exception(
        'Layanan pencarian kecamatan mengembalikan ${response.statusCode}.',
      );
    }

    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  static String _findAdministrativeName(
    Map<String, dynamic> result,
    bool Function(String description) matchesDescription,
  ) {
    final localityInfo = result['localityInfo'];
    if (localityInfo is! Map<String, dynamic>) return '';
    final groups = [
      localityInfo['administrative'],
      localityInfo['informative'],
    ];

    for (final group in groups) {
      if (group is! List) continue;
      for (final item in group) {
        if (item is! Map) continue;
        final description = item['description'];
        final name = item['name'];
        if (description is String &&
            name is String &&
            matchesDescription(description.toLowerCase())) {
          return name.trim();
        }
      }
    }
    return '';
  }

  static void _applyNominatimAddress(
    Map<String, dynamic> address, {
    required void Function(String) onVillage,
    required void Function(String) onDistrict,
    required void Function(String) onRegency,
    required void Function(String) onProvince,
    required void Function(String) onCountry,
    required void Function(String) onPostalCode,
    required void Function(String) onRoad,
  }) {
    onVillage(_firstAddressValue(address, [
      'village',
      'hamlet',
      'neighbourhood',
      'quarter',
      'suburb',
      'residential',
      'city_block',
      'isolated_dwelling',
      'locality',
    ]));
    onDistrict(_firstAddressValue(address, [
      'district',
      'city_district',
      'borough',
    ]));
    onRegency(_firstAddressValue(address, [
      'regency',
      'state_district',
      'county',
      'municipality',
      'city',
      'town',
    ]));
    onProvince(_firstAddressValue(address, ['state', 'province']));
    onCountry(_firstAddressValue(address, ['country']));
    onPostalCode(_firstAddressValue(address, ['postcode']));
    onRoad(_firstAddressValue(address, [
      'road',
      'pedestrian',
      'footway',
      'residential',
    ]));
  }

  static String _firstAddressValue(
    Map<String, dynamic> address,
    List<String> keys,
  ) {
    for (final key in keys) {
      final value = address[key];
      if (value is String && value.trim().isNotEmpty) return value.trim();
    }
    return '';
  }

  static String _firstNonEmpty(List<String?> values) {
    for (final value in values) {
      if (value != null && value.trim().isNotEmpty) return value.trim();
    }
    return '';
  }

  static String formatLatLngDMS(double lat, double lng) {
    final latDir = lat >= 0 ? 'N' : 'S';
    final lngDir = lng >= 0 ? 'E' : 'W';
    return '${lat.abs().toStringAsFixed(6)} $latDir, ${lng.abs().toStringAsFixed(6)} $lngDir';
  }

  static String getCardinalDirection(double? heading) {
    if (heading == null) return '-';
    const directions = ['N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW'];
    final index = ((heading + 22.5) % 360 / 45).floor();
    return '${heading.toStringAsFixed(0)}° ${directions[index]}';
  }
}
