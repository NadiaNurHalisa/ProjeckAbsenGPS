import 'dart:convert';
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

class ApiException implements Exception {
  final String message;
  final int? statusCode;

  const ApiException(this.message, {this.statusCode});

  @override
  String toString() => message;
}

class ApiService {
  static const _configuredBaseUrl =
      String.fromEnvironment('API_BASE_URL', defaultValue: '');

  static String get _baseUrl {
    if (_configuredBaseUrl.isNotEmpty) {
      return _configuredBaseUrl.replaceFirst(RegExp(r'/$'), '');
    }
    if (kIsWeb) return 'http://localhost:5000/api';
    if (defaultTargetPlatform == TargetPlatform.android) {
      return 'http://10.0.2.2:5000/api';
    }
    return 'http://localhost:5000/api';
  }

  static Future<Map<String, dynamic>> get(
    String path, {
    String? token,
    Map<String, String>? queryParameters,
  }) async {
    final uri = Uri.parse('$_baseUrl$path').replace(
      queryParameters: queryParameters,
    );
    try {
      final response = await http
          .get(uri, headers: _headers(token))
          .timeout(const Duration(seconds: 20));
      return _decode(response);
    } on TimeoutException {
      throw const ApiException(
        'Server tidak merespons. Periksa koneksi dan pastikan server API aktif.',
      );
    } on http.ClientException {
      throw ApiException(
        'Tidak dapat terhubung ke server API ($_baseUrl). '
        'Pastikan server Flask aktif dan alamat API benar.',
        statusCode: null,
      );
    }
  }

  static Future<Map<String, dynamic>> post(
    String path, {
    String? token,
    Map<String, dynamic>? body,
  }) async {
    try {
      final response = await http
          .post(
            Uri.parse('$_baseUrl$path'),
            headers: _headers(token),
            body: jsonEncode(body ?? const <String, dynamic>{}),
          )
          .timeout(const Duration(seconds: 20));
      return _decode(response);
    } on TimeoutException {
      throw const ApiException(
        'Server tidak merespons. Periksa koneksi dan pastikan server API aktif.',
      );
    } on http.ClientException {
      throw ApiException(
        'Tidak dapat terhubung ke server API ($_baseUrl). '
        'Pastikan server Flask aktif dan alamat API benar.',
      );
    }
  }

  static Future<Map<String, dynamic>> patch(
    String path, {
    required String token,
    required Map<String, dynamic> body,
  }) async {
    try {
      final response = await http
          .patch(
            Uri.parse('$_baseUrl$path'),
            headers: _headers(token),
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 20));
      return _decode(response);
    } on TimeoutException {
      throw const ApiException(
        'Server tidak merespons. Periksa koneksi dan pastikan server API aktif.',
      );
    } on http.ClientException {
      throw ApiException(
        'Tidak dapat terhubung ke server API ($_baseUrl). '
        'Pastikan server Flask aktif dan alamat API benar.',
      );
    }
  }

  static Map<String, String> _headers(String? token) => {
        'Accept': 'application/json',
        'Content-Type': 'application/json',
        if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
      };

  static Map<String, dynamic> _decode(http.Response response) {
    dynamic decoded;
    try {
      decoded = jsonDecode(response.body);
    } on FormatException {
      throw ApiException(
        'Server mengirim respons yang tidak dapat dibaca.',
        statusCode: response.statusCode,
      );
    }
    if (decoded is! Map<String, dynamic>) {
      throw ApiException(
        'Format respons server tidak valid.',
        statusCode: response.statusCode,
      );
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final message = decoded['error'];
      throw ApiException(
        message is String
            ? message
            : 'Permintaan gagal (${response.statusCode}).',
        statusCode: response.statusCode,
      );
    }
    return decoded;
  }
}
