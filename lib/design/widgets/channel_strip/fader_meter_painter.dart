import 'dart:math' as math;

import 'package:flutter/rendering.dart';

import '../../tokens/phi_colors.dart';
import 'level_colors.dart';

/// Paints the peak meter in the track of a fader, from the bottom up.
class FaderMeterPainter extends CustomPainter {
  FaderMeterPainter({required this.level, super.repaint});

  /// The level now, `0..1`.
  final double Function() level;

  @override
  void paint(Canvas canvas, Size size) {
    final level = this.level();
    if (level <= 0) return;
    final height = size.height * level;
    final amber = math.min(LevelColors.amber / level, 1.0);
    final red = math.min(LevelColors.red / level, 1.0);
    BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: const [
            PhiColors.voice4,
            PhiColors.voice4,
            PhiColors.voice3,
            PhiColors.voice3,
            PhiColors.hot,
            PhiColors.hot,
          ],
          stops: [0, amber, amber, red, red, 1],
        ),
        boxShadow: [BoxShadow(color: LevelColors.glowOf(level), blurRadius: 6)],
      ).createBoxPainter()
      ..paint(
        canvas,
        Offset(0, size.height - height),
        ImageConfiguration(size: Size(size.width, height)),
      )
      ..dispose();
  }

  // A strip is rarely built again, and the level can have moved since.
  @override
  bool shouldRepaint(FaderMeterPainter oldDelegate) => true;

  // It says nothing to a screen reader.
  @override
  bool shouldRebuildSemantics(FaderMeterPainter oldDelegate) => false;
}
