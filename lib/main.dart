import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'models/auth_user.dart';
import 'screens/admin_rekap_page.dart';
import 'screens/attendance_dashboard_screen.dart';
import 'screens/login_page.dart';
import 'services/auth_service.dart';
import 'services/location_trail_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AuthService.initialize();
  runApp(const GpsAttendanceApp());
}

class GpsAttendanceApp extends StatelessWidget {
  const GpsAttendanceApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Absensi Foto GPS',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: const Color(0xFF1976D2),
        textTheme: GoogleFonts.plusJakartaSansTextTheme(),
      ),
      home: const AuthGate(),
    );
  }
}

class AuthGate extends StatefulWidget {
  const AuthGate({super.key});

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  AuthUser? _user;
  bool _loading = true;
  String? _restoreError;

  @override
  void initState() {
    super.initState();
    _prepareLogin();
  }

  Future<void> _prepareLogin() async {
    try {
      await AuthService.clearLocalSession();
      if (!mounted) return;
      setState(() {
        _loading = false;
        _restoreError = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _restoreError = 'Gagal menyiapkan halaman login: $error';
      });
    }
  }

  Future<void> _logout() async {
    Object? logoutError;
    try {
      await LocationTrailService.stop();
    } catch (error) {
      logoutError = error;
    }
    try {
      await AuthService.logout();
    } catch (error) {
      logoutError ??= error;
    }
    if (!mounted) return;
    setState(() => _user = null);
    if (logoutError != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
              'Token lokal dihapus, tetapi server gagal mencabut sesi: $logoutError'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (_restoreError != null) {
      return Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(_restoreError!, textAlign: TextAlign.center),
                const SizedBox(height: 12),
                ElevatedButton(
                  onPressed: () {
                    setState(() {
                      _loading = true;
                      _restoreError = null;
                    });
                    _prepareLogin();
                  },
                  child: const Text('Coba lagi'),
                ),
                TextButton(
                  onPressed: () async {
                    await AuthService.clearLocalSession();
                    if (mounted) setState(() => _restoreError = null);
                  },
                  child: const Text('Kembali ke login'),
                ),
              ],
            ),
          ),
        ),
      );
    }
    if (_user == null) {
      return LoginPage(onLoggedIn: (user) => setState(() => _user = user));
    }
    if (_user!.role == 'admin') {
      return AdminRekapPage(user: _user!, onLogout: _logout);
    }
    return AttendanceDashboardScreen(
      employeeName: _user!.name,
      divisionName: _user!.division,
      employeeId: _user!.username,
      accessToken: _user!.accessToken,
      unitCode: _user!.unitCode,
      onLogout: _logout,
    );
  }
}
