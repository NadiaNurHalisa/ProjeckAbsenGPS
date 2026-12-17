import 'package:flutter/material.dart';

class BdpLogo extends StatelessWidget {
  final double size;
  final BoxFit fit;

  const BdpLogo({
    super.key,
    this.size = 40,
    this.fit = BoxFit.contain,
  });

  @override
  Widget build(BuildContext context) {
    return Image.asset(
      'assets/images/bdp_logo.jpg',
      width: size,
      height: size,
      fit: fit,
      errorBuilder: (context, error, stackTrace) {
        debugPrint('LOGO BDP ERROR: $error');

        return Container(
          width: size,
          height: size,
          color: Colors.white,
          child: const Icon(
            Icons.broken_image,
            color: Colors.red,
          ),
        );
      },
    );
  }
}