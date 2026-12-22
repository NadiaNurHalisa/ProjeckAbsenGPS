// Keep compatibility with the project's Flutter versions before material_ui.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../models/auth_user.dart';
//import '../models/office_unit.dart';
import '../services/api_service.dart';
import '../services/auth_service.dart';
import '../widgets/bdp_logo.dart';

class LoginPage extends StatefulWidget {
  final ValueChanged<AuthUser> onLoggedIn;

  const LoginPage({super.key, required this.onLoggedIn});

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _obscure = true;
  bool _loading = false;
  String? _error;

  Future<void> _login() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final user = await AuthService.authenticate(
        _usernameController.text,
        _passwordController.text,
      );
      if (user == null) {
        setState(() {
          _loading = false;
          _error = 'Email/ID Pegawai atau password salah.';
        });
        return;
      }
      await AuthService.saveSession(user);
      if (!mounted) return;
      setState(() => _loading = false);
      widget.onLoggedIn(user);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = error is ApiException ? error.message : error.toString();
      });
    }
  }
  @override
  void dispose() {
    _usernameController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final inputBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide.none,
    );

    return Scaffold(
      backgroundColor: const Color(0xFFF0F5FA),
      body: SingleChildScrollView(
        child: Column(
          children: [
            Container(
              width: double.infinity,
              height: 238,
              padding: const EdgeInsets.fromLTRB(24, 54, 24, 76),
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  colors: [Color(0xFF0D2B52), Color(0xFF1976D2)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius:
                    BorderRadius.vertical(bottom: Radius.circular(36)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const BdpLogo(size: 24),
                      SizedBox(width: 8),
                      Text('PT BPR BANK DAERAH PATI',
                          style: TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.4)),
                    ],
                  ),
                  SizedBox(height: 16),
                  Text('Selamat Datang',
                      style: TextStyle(
                          color: Colors.white,
                          fontSize: 26,
                          fontWeight: FontWeight.w800)),
                  SizedBox(height: 4),
                  Text('Silakan masuk untuk melanjutkan',
                      style: TextStyle(color: Color(0xD9FFFFFF), fontSize: 13)),
                ],
              ),
            ),
            Transform.translate(
              offset: const Offset(0, -72),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: Column(
                      children: [
                        Stack(
                          clipBehavior: Clip.none,
                          alignment: Alignment.topCenter,
                          children: [
                            Container(
                              margin: const EdgeInsets.only(top: 34),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(24),
                                boxShadow: const [
                                  BoxShadow(
                                      color: Color(0x1A0D2B52),
                                      blurRadius: 24,
                                      offset: Offset(0, 10)),
                                ],
                              ),
                              child: Padding(
                                padding:
                                    const EdgeInsets.fromLTRB(28, 58, 28, 28),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Text('Absensi Foto GPS',
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                            color: Color(0xFF0D2B52),
                                            fontSize: 21,
                                            fontWeight: FontWeight.w800)),
                                    const SizedBox(height: 8),
                                    Center(
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 14, vertical: 7),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFFE3F2FD),
                                          borderRadius:
                                              BorderRadius.circular(20),
                                        ),
                                        child: const Text(
                                            'PT BPR BANK DAERAH PATI',
                                            style: TextStyle(
                                                color: Color(0xFF0D47A1),
                                                fontSize: 11,
                                                fontWeight: FontWeight.w700,
                                                letterSpacing: 0.2)),
                                      ),
                                    ),
                                    const SizedBox(height: 20),
                                    TextField(
                                      controller: _usernameController,
                                      textInputAction: TextInputAction.next,
                                      decoration: InputDecoration(
                                        labelText: 'ID Pegawai',
                                        prefixIcon: const Icon(
                                            Icons.person_outline,
                                            color: Color(0xFF1565C0)),
                                        filled: true,
                                        fillColor: const Color(0xFFF4F7FB),
                                        border: inputBorder,
                                        enabledBorder: inputBorder,
                                        focusedBorder: OutlineInputBorder(
                                          borderRadius:
                                              BorderRadius.circular(12),
                                          borderSide: const BorderSide(
                                              color: Color(0xFF1565C0),
                                              width: 1.5),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(height: 14),
                                    TextField(
                                      controller: _passwordController,
                                      obscureText: _obscure,
                                      onSubmitted: (_) => _login(),
                                      decoration: InputDecoration(
                                        labelText: 'Password',
                                        prefixIcon: const Icon(
                                            Icons.lock_outline,
                                            color: Color(0xFF1565C0)),
                                        filled: true,
                                        fillColor: const Color(0xFFF4F7FB),
                                        border: inputBorder,
                                        enabledBorder: inputBorder,
                                        focusedBorder: OutlineInputBorder(
                                          borderRadius:
                                              BorderRadius.circular(12),
                                          borderSide: const BorderSide(
                                              color: Color(0xFF1565C0),
                                              width: 1.5),
                                        ),
                                        suffixIcon: IconButton(
                                            onPressed: () => setState(
                                                () => _obscure = !_obscure),
                                            icon: Icon(_obscure
                                                ? Icons.visibility_outlined
                                                : Icons
                                                    .visibility_off_outlined)),
                                      ),
                                    ),
                                    if (_error != null) ...[
                                      const SizedBox(height: 12),
                                      Text(_error!,
                                          style: const TextStyle(
                                              color: Colors.red, fontSize: 12),
                                          textAlign: TextAlign.center),
                                    ],
                                    const SizedBox(height: 20),
                                    Container(
                                      height: 52,
                                      decoration: BoxDecoration(
                                        gradient: const LinearGradient(
                                          colors: [
                                            Color(0xFF1976D2),
                                            Color(0xFF0D47A1)
                                          ],
                                        ),
                                        borderRadius: BorderRadius.circular(14),
                                        boxShadow: const [
                                          BoxShadow(
                                              color: Color(0x401565C0),
                                              blurRadius: 12,
                                              offset: Offset(0, 6)),
                                        ],
                                      ),
                                      child: ElevatedButton(
                                        onPressed: _loading ? null : _login,
                                        style: ElevatedButton.styleFrom(
                                          backgroundColor: Colors.transparent,
                                          foregroundColor: Colors.white,
                                          shadowColor: Colors.transparent,
                                          elevation: 0,
                                          shape: RoundedRectangleBorder(
                                              borderRadius:
                                                  BorderRadius.circular(14)),
                                          minimumSize:
                                              const Size.fromHeight(52),
                                        ),
                                        child: _loading
                                            ? const SizedBox(
                                                width: 22,
                                                height: 22,
                                                child:
                                                    CircularProgressIndicator(
                                                        strokeWidth: 2,
                                                        color: Colors.white))
                                            : const Text('MASUK',
                                                style: TextStyle(
                                                    fontWeight: FontWeight.w800,
                                                    letterSpacing: 0.8)),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          Container(
                            width: 68,
                            height: 68,
                            decoration: BoxDecoration(
                              color: Colors.white,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: const Color(0xFFE3F2FD),
                                width: 5,
                              ),
                              boxShadow: const [
                                BoxShadow(
                                  color: Color(0x1A0D2B52),
                                  blurRadius: 16,
                                  offset: Offset(0, 6),
                                ),
                              ],
                            ),
                            child: Padding(
                              padding: const EdgeInsets.all(5),
                              child: ClipOval(
                                child: Image.asset(
                                  'assets/images/bdp_logo.jpg',
                                  width: 48,
                                  height: 48,
                                  fit: BoxFit.contain,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                        const SizedBox(height: 16),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 12),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: const Color(0xFFDCE8F3)),
                          ),
                          child: const Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(Icons.info_outline,
                                  size: 18, color: Color(0xFF0288D1)),
                              SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                    'Gunakan akun yang telah diberikan oleh instansi Anda.',
                                    style: TextStyle(
                                        fontSize: 11,
                                        color: Color(0xFF526D82))),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 24),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
