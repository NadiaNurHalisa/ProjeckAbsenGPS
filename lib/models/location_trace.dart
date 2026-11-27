class LocationTrace {
  final String id;
  final String employeeId;
  final String employeeName;
  final String email;
  final String office;
  final String address;
  final DateTime recordedAt;
  final double latitude;
  final double longitude;
  final double accuracy;

  const LocationTrace({
    required this.id,
    required this.employeeId,
    required this.employeeName,
    required this.email,
    required this.office,
    required this.address,
    required this.recordedAt,
    required this.latitude,
    required this.longitude,
    required this.accuracy,
  });

  factory LocationTrace.fromJson(Map<String, dynamic> json) {
    final recordedAt = DateTime.tryParse(json['recordedAt'] as String? ?? '');
    if (recordedAt == null) {
      throw const FormatException('Waktu rekaman lokasi tidak valid.');
    }
    return LocationTrace(
      id: '${json['id'] ?? ''}',
      employeeId: '${json['employeeId'] ?? ''}',
      employeeName: json['employeeName'] as String? ?? '',
      email: json['email'] as String? ?? '',
      office: json['office'] as String? ?? '',
      address: json['address'] as String? ?? '',
      recordedAt: recordedAt,
      latitude: (json['latitude'] as num).toDouble(),
      longitude: (json['longitude'] as num).toDouble(),
      accuracy: (json['accuracy'] as num).toDouble(),
    );
  }
}
