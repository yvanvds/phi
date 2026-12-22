import 'package:flutter/rendering.dart';

import 'level_colors.dart';

/// Paints the text of a `LevelReadout`, in the colour of the meter.
class LevelReadoutPainter extends CustomPainter {
  LevelReadoutPainter({
    required this.level,
    required this.style,
    required this.textScaler,
    super.repaint,
  });

  /// The level now, linear.
  final double Function() level;

  final TextStyle style;
  final TextScaler textScaler;

  static const String silence = '−∞';

  /// How [level] reads.
  static String format(double level) => level <= 0
      ? silence
      : '−${(20 - level.clamp(0.0, 1.0) * 20).toStringAsFixed(1)}';

  @override
  void paint(Canvas canvas, Size size) {
    final level = this.level();
    TextPainter(
        text: TextSpan(
          text: format(level),
          style: style.copyWith(
            color: LevelColors.of(level),
            shadows: level > 0.05
                ? [Shadow(color: LevelColors.glowOf(level), blurRadius: 6)]
                : null,
          ),
        ),
        textAlign: TextAlign.center,
        textDirection: TextDirection.ltr,
        textScaler: textScaler,
        maxLines: 1,
      )
      ..layout(minWidth: size.width, maxWidth: size.width)
      ..paint(canvas, Offset.zero)
      ..dispose();
  }

  // A strip is rarely built again, and the level can have moved since.
  @override
  bool shouldRepaint(LevelReadoutPainter oldDelegate) => true;

  // What it paints is not told to a screen reader, see `LevelReadout`.
  @override
  bool shouldRebuildSemantics(LevelReadoutPainter oldDelegate) => false;
}
