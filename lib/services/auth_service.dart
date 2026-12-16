import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/auth_user.dart';
import '../models/office_unit.dart';
import 'api_service.dart';

class AuthService {
  static const _sessionTokenKey = 'gps_attendance_api_token';
  static const _secureStorage = FlutterSecureStorage();
  static List<OfficeUnit>? _cachedUnits;

  static bool get _useSecureStorage {
    if (!kIsWeb) return true;
    final uri = Uri.base;
    return uri.scheme == 'https' ||
        uri.host == 'localhost' ||
        uri.host == '127.0.0.1' ||
        uri.host == '::1';
  }

  static Future<String?> _readSessionToken() async {
    if (_useSecureStorage) {
      return _secureStorage.read(key: _sessionTokenKey);
    }
    return (await SharedPreferences.getInstance()).getString(_sessionTokenKey);
  }

  static Future<void> _writeSessionToken(String token) async {
    if (_useSecureStorage) {
      await _secureStorage.write(key: _sessionTokenKey, value: token);
      return;
    }
    await (await SharedPreferences.getInstance())
        .setString(_sessionTokenKey, token);
  }

  static Future<void> _deleteSessionToken() async {
    if (_useSecureStorage) {
      await _secureStorage.delete(key: _sessionTokenKey);
      return;
    }
    await (await SharedPreferences.getInstance()).remove(_sessionTokenKey);
  }

  static String? validatePassword(String password) {
    if (password.length < 12) {
      return 'Password minimal 12 karakter.';
    }
    if (password.length > 128) {
      return 'Password maksimal 128 karakter.';
    }
    if (!RegExp(r'[a-z]').hasMatch(password) ||
        !RegExp(r'[A-Z]').hasMatch(password) ||
        !RegExp(r'[0-9]').hasMatch(password) ||
        !RegExp(r'[^A-Za-z0-9]').hasMatch(password)) {
      return 'Gunakan huruf besar, huruf kecil, angka, dan simbol.';
    }
    return null;
  }

  static Future<void> initialize() async {}

  static Future<AuthUser?> authenticate(
    String identifier,
    String password,
  ) async {
    final response = await ApiService.post(
      '/auth/login',
      body: {'email': identifier.trim(), 'password': password},
    );
    final user = response['user'];
    final token = response['token'];
    if (user is! Map<String, dynamic> || token is! String || token.isEmpty) {
      throw const ApiException('Respons login server tidak lengkap.');
    }
    return AuthUser.fromApi(user, accessToken: token);
  }

  static Future<AuthUser?> getSavedSession() async {
    final token = await _readSessionToken();
    if (token == null || token.isEmpty) return null;
    try {
      final response = await ApiService.get('/auth/me', token: token);
      final user = response['user'];
      if (user is! Map<String, dynamic>) {
        throw const ApiException('Respons sesi server tidak valid.');
      }
      return AuthUser.fromApi(user, accessToken: token);
    } on ApiException catch (error) {
      if (error.statusCode == 401) {
        await _deleteSessionToken();
        return null;
      }
      rethrow;
    }
  }

  static Future<void> saveSession(AuthUser user) async {
    if (user.accessToken.isEmpty) {
      throw StateError('Token sesi tidak tersedia.');
    }
    await _writeSessionToken(user.accessToken);
  }

  static Future<void> logout() async {
    final token = await _readSessionToken();
    await _deleteSessionToken();
    if (token != null && token.isNotEmpty) {
      await ApiService.post('/auth/logout', token: token);
    }
  }

  static Future<void> clearLocalSession() async {
    await _deleteSessionToken();
  }

  static Future<void> registerEmployee({
    required String name,
    required String employeeId,
    required String division,
    required String unitCode,
    required String password,
  }) async {
    final passwordError = validatePassword(password);
    if (passwordError != null) throw ArgumentError(passwordError);
    await ApiService.post(
      '/auth/register',
      body: {
        'name': name.trim(),
        'employeeId': employeeId.trim(),
        'office': division.trim(),
        'unitCode': unitCode,
        'password': password,
      },
    );
  }

  static Future<void> createEmployee({
    required String accessToken,
    required String name,
    required String employeeId,
    required String division,
    required String unitCode,
    required String password,
  }) async {
    final passwordError = validatePassword(password);
    if (passwordError != null) throw ArgumentError(passwordError);
    await ApiService.post(
      '/admin/employees',
      token: accessToken,
      body: {
        'name': name.trim(),
        'employeeId': employeeId.trim(),
        'office': division.trim(),
        'unitCode': unitCode,
        'password': password,
      },
    );
  }

  static Future<List<OfficeUnit>> getUnits() async {
    final cachedUnits = _cachedUnits;
    if (cachedUnits != null) return cachedUnits;

    final response = await ApiService.get('/units');
    final units = response['units'];
    if (units is! List) {
      throw const ApiException('Daftar unit dari server tidak valid.');
    }
    final parsedUnits = units
        .whereType<Map<String, dynamic>>()
        .map(OfficeUnit.fromJson)
        .toList();
    _cachedUnits = parsedUnits;
    return parsedUnits;
  }

  static Future<List<AuthUser>> getEmployees({
    required String accessToken,
  }) async {
    final response = await ApiService.get(
      '/admin/employees',
      token: accessToken,
      queryParameters: const {'status': 'ACTIVE'},
    );
    return _parseUsers(response['employees']);
  }

  static Future<List<AuthUser>> getPendingEmployees({
    required String accessToken,
    bool refresh = false,
  }) async {
    final response = await ApiService.get(
      '/admin/employees',
      token: accessToken,
      queryParameters: const {'status': 'PENDING'},
    );
    return _parseUsers(response['employees']);
  }

  static Future<void> updateEmployeeStatus({
    required String accessToken,
    required String accountId,
    required String status,
    String? unitCode,
  }) async {
    final id = int.tryParse(accountId);
    if (id == null) throw ArgumentError('ID akun pegawai tidak valid.');
    await ApiService.patch(
      '/admin/employees/$id',
      token: accessToken,
      body: {
        'status': status,
        if (unitCode != null) 'unitCode': unitCode,
      },
    );
  }

  static Future<void> updateEmployeeDetails({
    required String accessToken,
    required String accountId,
    required String name,
    required String employeeId,
    required String division,
    required String unitCode,
  }) async {
    final id = int.tryParse(accountId);
    if (id == null) throw ArgumentError('ID akun pegawai tidak valid.');
    await ApiService.patch(
      '/admin/employees/$id',
      token: accessToken,
      body: {
        'name': name.trim(),
        'employeeId': employeeId.trim(),
        'office': division.trim(),
        'unitCode': unitCode,
      },
    );
  }

  static List<AuthUser> _parseUsers(dynamic value) {
    if (value is! List) {
      throw const ApiException('Daftar akun dari server tidak valid.');
    }
    return value
        .whereType<Map<String, dynamic>>()
        .map(AuthUser.fromApi)
        .toList()
      ..sort((first, second) => first.name.compareTo(second.name));
  }
}
