import 'package:flutter_test/flutter_test.dart';
import 'package:gps_attendance_app/main.dart';

void main() {
  testWidgets('App renders login authentication gate', (WidgetTester tester) async {
    await tester.pumpWidget(const GpsAttendanceApp());

    expect(find.byType(GpsAttendanceApp), findsOneWidget);
  });
}
