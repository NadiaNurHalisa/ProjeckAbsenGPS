class AuthUser {
  final String username;
  final String name;
  final String role;
  final String division;
  final String email;
  final String status;
  final String serverId;
  final String accessToken;

  const AuthUser({
    required this.username,
    required this.name,
    required this.role,
    this.division = '-',
    this.email = '',
    this.status = 'ACTIVE',
    this.serverId = '',
    this.accessToken = '',
  });

  factory AuthUser.fromApi(
    Map<String, dynamic> json, {
    String accessToken = '',
  }) {
    final email = json['email'] as String? ?? '';
    return AuthUser(
      username: email,
      name: json['name'] as String? ?? '',
      role: json['role'] as String? ?? 'pegawai',
      division: json['office'] as String? ?? '-',
      email: email,
      status: json['status'] as String? ?? 'ACTIVE',
      serverId: '${json['id'] ?? ''}',
      accessToken: accessToken,
    );
  }
}
