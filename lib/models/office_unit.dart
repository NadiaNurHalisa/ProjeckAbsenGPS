class OfficeUnit {
  final String code;
  final String name;
  final double latitude;
  final double longitude;
  final double radius;

  const OfficeUnit({
    required this.code,
    required this.name,
    required this.latitude,
    required this.longitude,
    required this.radius,
  });

  factory OfficeUnit.fromJson(Map<String, dynamic> json) {
    return OfficeUnit(
      code: json['code'] as String,
      name: json['name'] as String,
      latitude: (json['latitude'] as num).toDouble(),
      longitude: (json['longitude'] as num).toDouble(),
      radius: (json['radius'] as num).toDouble(),
    );
  }
}
