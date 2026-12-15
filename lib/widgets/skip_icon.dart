import 'package:flutter/material.dart';

class SkipIcon extends StatelessWidget {
  const SkipIcon({
    super.key,
    required this.seconds,
    this.forward = false,
    this.size = 28,
  });

  final int seconds;
  final bool forward;
  final double size;

  @override
  Widget build(BuildContext context) {
    if (seconds == 10) {
      return Icon(
        forward ? Icons.forward_10_rounded : Icons.replay_10_rounded,
        size: size,
      );
    }
    if (seconds == 30) {
      return Icon(
        forward ? Icons.forward_30_rounded : Icons.replay_30_rounded,
        size: size,
      );
    }

    final arrow = Icon(Icons.replay_rounded, size: size);
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (forward) Transform.flip(flipX: true, child: arrow) else arrow,
          Padding(
            padding: EdgeInsets.only(top: size * 0.12),
            child: Text(
              '$seconds',
              style: TextStyle(
                fontSize: (size * 0.27).clamp(8.0, 12.0),
                fontWeight: FontWeight.w800,
                height: 1.0,
                letterSpacing: -0.4,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
