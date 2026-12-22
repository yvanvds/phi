import 'package:flutter/rendering.dart';

import '../../tokens/phi_radii.dart';
import 'level_colors.dart';

/// Paints the level of one speaker output, from the bottom up.
class OutputMeterPainter extends CustomPainter {
  OutputMeterPainter({required this.level, super.repaint});

  /// The level now, `0..1`.
  final double Function() level;

  @override
  void paint(Canvas canvas, Size size) {
    final level = this.level();
    if (level <= 0) return;
    final height = size.height * level;
    canvas.drawRRect(
      PhiRadii.all1.toRRect(
        Rect.fromLTWH(0, size.height - height, size.width, height),
      ),
      Paint()..color = LevelColors.of(level),
    );
  }

  // A strip is rarely built again, and the level can have moved since.
  @override
  bool shouldRepaint(OutputMeterPainter oldDelegate) => true;

  // It says nothing to a screen reader.
  @override
  bool shouldRebuildSemantics(OutputMeterPainter oldDelegate) => false;
}
