class AttendanceRecord {
  final int? id;
  final String type; // 'CHECK_IN' atau 'CHECK_OUT'
  final String timestamp;
  final String dateLabel;
  final String timeLabel;
  final double latitude;
  final double longitude;
  final double accuracy;
  final double altitude;
  final double? heading;
  final String address;
  final String imagePath;
  final String? employeeId;
  final String? employeeName;
  final String? unitName;
  final bool? hasPermit;
  final int? lateMinutes;
  final int? earlyLeaveMinutes;
  final String? statusLabel;
  final int? statusCode;
  final String? validity;

  AttendanceRecord({
    this.id,
    required this.type,
    required this.timestamp,
    required this.dateLabel,
    required this.timeLabel,
    required this.latitude,
    required this.longitude,
    required this.accuracy,
    required this.altitude,
    this.heading,
    required this.address,
    required this.imagePath,
    this.employeeId,
    this.employeeName,
    this.unitName,
    this.hasPermit,
    this.lateMinutes,
    this.earlyLeaveMinutes,
    this.statusLabel,
    this.statusCode,
    this.validity,
  });

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'type': type,
      'timestamp': timestamp,
      'dateLabel': dateLabel,
      'timeLabel': timeLabel,
      'latitude': latitude,
      'longitude': longitude,
      'accuracy': accuracy,
      'altitude': altitude,
      'heading': heading,
      'address': address,
      'imagePath': imagePath,
      'employeeId': employeeId,
      'employeeName': employeeName,
      'unitName': unitName,
      'hasPermit': hasPermit,
      'lateMinutes': lateMinutes,
      'earlyLeaveMinutes': earlyLeaveMinutes,
      'statusLabel': statusLabel,
      'statusCode': statusCode,
      'validity': validity,
    };
  }

  factory AttendanceRecord.fromMap(Map<String, dynamic> map) {
    return AttendanceRecord(
      id: map['id'] as int?,
      type: map['type'] as String,
      timestamp: map['timestamp'] as String,
      dateLabel: map['dateLabel'] as String,
      timeLabel: map['timeLabel'] as String,
      latitude: (map['latitude'] as num).toDouble(),
      longitude: (map['longitude'] as num).toDouble(),
      accuracy: (map['accuracy'] as num).toDouble(),
      altitude: (map['altitude'] as num).toDouble(),
      heading:
          map['heading'] != null ? (map['heading'] as num).toDouble() : null,
      address: map['address'] as String,
      imagePath: map['imagePath'] as String,
      employeeId: map['employeeId'] as String?,
      employeeName: map['employeeName'] as String?,
      unitName: map['unitName'] as String?,
      hasPermit: map['hasPermit'] is bool
          ? map['hasPermit'] as bool
          : map['hasPermit'] != null
              ? (map['hasPermit'] as int) == 1
              : null,
      lateMinutes: map['lateMinutes'] as int?,
      earlyLeaveMinutes: map['earlyLeaveMinutes'] as int?,
      statusLabel: map['statusLabel'] as String?,
      statusCode: (map['statusCode'] as num?)?.toInt(),
      validity: map['validity'] as String?,
    );
  }
}
