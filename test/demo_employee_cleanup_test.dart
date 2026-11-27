import 'package:flutter_test/flutter_test.dart';
import 'package:gps_attendance_app/services/auth_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('initialization no longer creates local demo accounts', () async {
    SharedPreferences.setMockInitialValues({});

    await AuthService.initialize();

    final preferences = await SharedPreferences.getInstance();
    expect(preferences.getString('gps_attendance_auth_accounts'), isNull);
  });
}
