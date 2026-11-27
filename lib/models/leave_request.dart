class LeaveRequest {
  final String id;
  final String reason;
  final String details;
  final String startDate;
  final String endDate;
  final String createdAt;
  final String? attachmentName;
  final String? attachmentMimeType;
  final String? attachmentBase64;
  final String? employeeId;
  final String? employeeName;
  final String status;

  const LeaveRequest({
    required this.id,
    required this.reason,
    required this.details,
    required this.startDate,
    required this.endDate,
    required this.createdAt,
    this.attachmentName,
    this.attachmentMimeType,
    this.attachmentBase64,
    this.employeeId,
    this.employeeName,
    this.status = 'Menunggu',
  });

  Map<String, dynamic> toMap() => {
        'id': id,
        'reason': reason,
        'details': details,
        'startDate': startDate,
        'endDate': endDate,
        'createdAt': createdAt,
        'attachmentName': attachmentName,
        'attachmentMimeType': attachmentMimeType,
        'attachmentBase64': attachmentBase64,
        'employeeId': employeeId,
        'employeeName': employeeName,
        'status': status,
      };

  factory LeaveRequest.fromMap(Map<String, dynamic> map) => LeaveRequest(
        id: map['id'] as String,
        reason: map['reason'] as String,
        details: map['details'] as String,
        startDate: map['startDate'] as String,
        endDate: map['endDate'] as String,
        createdAt: map['createdAt'] as String,
        attachmentName: map['attachmentName'] as String?,
        attachmentMimeType: map['attachmentMimeType'] as String?,
        attachmentBase64: map['attachmentBase64'] as String?,
        employeeId: map['employeeId'] as String?,
        employeeName: map['employeeName'] as String?,
        status: (map['status'] as String?) ?? 'Menunggu',
      );
}
