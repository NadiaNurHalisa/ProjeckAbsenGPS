import 'package:flutter_test/flutter_test.dart';
import 'package:gps_attendance_app/services/auth_service.dart';

void main() {
  test('accepts a password meeting all strength requirements', () {
    expect(AuthService.validatePassword('KantorKas@2026'), isNull);
  });

  test('requires a long password with all character groups', () {
    expect(
      AuthService.validatePassword('abc123'),
      'Password minimal 12 karakter.',
    );
    expect(
      AuthService.validatePassword('kantorkas1234'),
      'Gunakan huruf besar, huruf kecil, angka, dan simbol.',
    );
    expect(
      AuthService.validatePassword('${List.filled(129, 'A').join()}a1!'),
      'Password maksimal 128 karakter.',
    );
  });
}
