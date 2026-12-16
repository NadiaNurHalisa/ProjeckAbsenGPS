import 'package:flutter/material.dart';
import '../services/location_service.dart';

class GpsWatermarkOverlay extends StatelessWidget {
  final LocationDataResult? location;
  final double? heading;
  final String dateText;
  final String timeText;
  final String attendanceType;
  final String employeeId;
  final String employeeName;
  final String? statusLabel;
  final int? statusCode;
  final String validity;

  const GpsWatermarkOverlay({
    super.key,
    required this.location,
    required this.heading,
    required this.dateText,
    required this.timeText,
    required this.attendanceType,
    required this.employeeId,
    required this.employeeName,
    this.statusLabel,
    this.statusCode,
    this.validity = 'VALID',
  });

  @override
  Widget build(BuildContext context) {
    final elevasiText = location != null
        ? '${location!.altitude.toStringAsFixed(1)} m (mdpl)'
        : '-';

    final akurasiText =
        location != null ? '${location!.accuracy.toStringAsFixed(1)} m' : '-';

    final kompasText = LocationService.getCardinalDirection(heading);
    final fullAddress = location?.fullAddress ?? 'Mendeteksi alamat lokasi...';
    final attendanceLabel =
        attendanceType == 'CHECK_IN' ? 'ABSEN MASUK' : 'ABSEN PULANG';
    final sessionLabel = attendanceType == 'CHECK_IN' ? 'PAGI' : 'SORE';
    final employeeNote = [
      sessionLabel,
      if (employeeName.isNotEmpty) employeeName,
      if (employeeId.isNotEmpty) employeeId,
    ].join(' | ');

    return IgnorePointer(
      child: Stack(
        children: [
          // Top telemetry
          Positioned(
            top: 8,
            left: 8,
            right: 8,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              decoration: BoxDecoration(
                color: Colors.black.withOpacity(0.45),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _outlinedText(
                    'GPS ATTENDANCE',
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                  ),
                  const SizedBox(height: 2),
                  _outlinedText(
                    'Elevasi $elevasiText  |  Akurasi $akurasiText  |  $kompasText',
                    fontSize: 9,
                    fontWeight: FontWeight.w600,
                  ),
                ],
              ),
            ),
          ),

          // Bottom GPS information card
          Positioned(
            bottom: 8,
            left: 8,
            right: 8,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                // Compact map-style location panel
                Container(
                  width: 46,
                  height: 58,
                  decoration: BoxDecoration(
                    color: const Color(0xFF26382F),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.white54, width: 1),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Stack(
                    children: [
                      CustomPaint(
                        size: const Size(46, 58),
                        painter: _MapGridPainter(),
                      ),
                      const Align(
                        alignment: Alignment(0, -0.25),
                        child: Icon(
                          Icons.location_on,
                          color: Colors.redAccent,
                          size: 27,
                          shadows: [
                            Shadow(
                              color: Colors.white,
                              blurRadius: 2,
                            ),
                          ],
                        ),
                      ),
                      Positioned(
                        bottom: 3,
                        left: 2,
                        right: 2,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 2,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black.withOpacity(0.72),
                            borderRadius: BorderRadius.circular(3),
                          ),
                          child: Text(
                            attendanceType == 'CHECK_IN' ? 'MASUK' : 'PULANG',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 7,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(8, 7, 8, 7),
                    decoration: BoxDecoration(
                      color: Colors.black.withOpacity(0.62),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: attendanceType == 'CHECK_IN'
                                    ? const Color(0xFF00A896)
                                    : const Color(0xFF1565C0),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                attendanceLabel,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 9,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                '${timeText.isEmpty ? '--:--' : timeText} WIB',
                                textAlign: TextAlign.right,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          fullAddress,
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 8.5,
                            height: 1.1,
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        if (location != null)
                          Text(
                            'Lat ${location!.latitude.toStringAsFixed(6)}, Long ${location!.longitude.toStringAsFixed(6)}  |  Akurasi $akurasiText',
                            style: const TextStyle(
                              color: Colors.amberAccent,
                              fontSize: 8,
                              height: 1.1,
                              fontWeight: FontWeight.w600,
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        if (location != null) const SizedBox(height: 2),
                        if (statusLabel != null && statusLabel!.isNotEmpty)
                          Text(
                            'Status ${statusCode ?? '-'}: $statusLabel',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 8.5,
                              height: 1.1,
                              fontWeight: FontWeight.w700,
                            ),
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                          ),
                        if (statusLabel != null && statusLabel!.isNotEmpty)
                          const SizedBox(height: 2),
                        Text(
                          'Validitas: ${validity.toUpperCase()}',
                          style: TextStyle(
                            color: validity.toUpperCase() == 'VALID'
                                ? Colors.lightGreenAccent
                                : Colors.redAccent,
                            fontSize: 8.5,
                            height: 1.1,
                            fontWeight: FontWeight.w800,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '$dateText | GMT+07.00 / WIB',
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 8,
                            height: 1.1,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (employeeNote.isNotEmpty)
                          Text(
                            'Note: $employeeNote',
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 7.5,
                              height: 1.1,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _outlinedText(
    String text, {
    required double fontSize,
    required FontWeight fontWeight,
  }) {
    return Text(
      text,
      style: TextStyle(
        color: Colors.white,
        fontSize: fontSize,
        fontWeight: fontWeight,
        shadows: const [
          Shadow(offset: Offset(-1, -1), color: Colors.black),
          Shadow(offset: Offset(1, -1), color: Colors.black),
          Shadow(offset: Offset(1, 1), color: Colors.black),
          Shadow(offset: Offset(-1, 1), color: Colors.black),
        ],
      ),
    );
  }
}

class _MapGridPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final roadPaint = Paint()
      ..color = const Color(0xFF93A88E).withOpacity(0.45)
      ..strokeWidth = 3
      ..style = PaintingStyle.stroke;
    final thinPaint = Paint()
      ..color = const Color(0xFFB4C2A7).withOpacity(0.25)
      ..strokeWidth = 1
      ..style = PaintingStyle.stroke;

    for (double y = 8; y < size.height; y += 18) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y + 8), thinPaint);
    }
    for (double x = 8; x < size.width; x += 18) {
      canvas.drawLine(Offset(x, 0), Offset(x - 8, size.height), thinPaint);
    }

    canvas.drawLine(
      Offset(size.width * 0.12, size.height),
      Offset(size.width * 0.82, 0),
      roadPaint,
    );
    canvas.drawLine(
      Offset(0, size.height * 0.28),
      Offset(size.width, size.height * 0.62),
      roadPaint,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
