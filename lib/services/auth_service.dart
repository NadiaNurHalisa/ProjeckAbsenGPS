import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../models/auth_user.dart';
import 'api_service.dart';

class AuthService {
  static const _sessionTokenKey = 'gps_attendance_api_token';
  static const _secureStorage = FlutterSecureStorage();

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
    String email,
    String password,
  ) async {
    final response = await ApiService.post(
      '/auth/login',
      body: {'email': email.trim(), 'password': password},
    );
    final user = response['user'];
    final token = response['token'];
    if (user is! Map<String, dynamic> || token is! String || token.isEmpty) {
      throw const ApiException('Respons login server tidak lengkap.');
    }
    return AuthUser.fromApi(user, accessToken: token);
  }

  static Future<AuthUser?> getSavedSession() async {
    final token = await _secureStorage.read(key: _sessionTokenKey);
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
        await _secureStorage.delete(key: _sessionTokenKey);
        return null;
      }
      rethrow;
    }
  }

  static Future<void> saveSession(AuthUser user) async {
    if (user.accessToken.isEmpty) {
      throw StateError('Token sesi tidak tersedia.');
    }
    await _secureStorage.write(key: _sessionTokenKey, value: user.accessToken);
  }

  static Future<void> logout() async {
    final token = await _secureStorage.read(key: _sessionTokenKey);
    await _secureStorage.delete(key: _sessionTokenKey);
    if (token != null && token.isNotEmpty) {
      await ApiService.post('/auth/logout', token: token);
    }
  }

  static Future<void> clearLocalSession() async {
    await _secureStorage.delete(key: _sessionTokenKey);
  }

  static Future<void> registerEmployee({
    required String name,
    required String email,
    required String division,
    required String password,
  }) async {
    final passwordError = validatePassword(password);
    if (passwordError != null) throw ArgumentError(passwordError);
    await ApiService.post(
      '/auth/register',
      body: {
        'name': name.trim(),
        'email': email.trim(),
        'office': division.trim(),
        'password': password,
      },
    );
  }

  static Future<void> createEmployee({
    required String accessToken,
    required String name,
    required String email,
    required String division,
    required String password,
  }) async {
    final passwordError = validatePassword(password);
    if (passwordError != null) throw ArgumentError(passwordError);
    await ApiService.post(
      '/admin/employees',
      token: accessToken,
      body: {
        'name': name.trim(),
        'email': email.trim(),
        'office': division.trim(),
        'password': password,
      },
    );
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
  }) async {
    final id = int.tryParse(accountId);
    if (id == null) throw ArgumentError('ID akun pegawai tidak valid.');
    await ApiService.patch(
      '/admin/employees/$id',
      token: accessToken,
      body: {'status': status},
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
