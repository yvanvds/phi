import 'package:flutter/widgets.dart';

import '../../tokens/phi_colors.dart';
import '../../tokens/phi_voices.dart';
import 'patch_display_frame.dart';

/// The `~meter` and `~levelmeter` objects drawn as **only themselves**: an
/// upright bar of LED segments with a held-peak tick and a clip lamp on top
/// (issue #571).
///
/// Every position is 0–1 up the bar, already put through the object's scale
/// (`MeterScale`). Segments below [zero] light in the voice colour, the
/// headroom above it in the warm token, and the lamp in the hot token once
/// the signal has clipped.
///
/// Visual-only: a press (which clears the clip) belongs to the caller.
class PatchLevelMeter extends StatelessWidget {
  const PatchLevelMeter({
    required this.level,
    required this.peak,
    required this.clip,
    required this.voice,
    this.zero = 1,
    super.key,
  });

  /// The level, 0 (bottom) to 1 (top).
  final double level;

  /// The held peak, 0 to 1.
  final double peak;

  /// Whether the clip lamp is lit.
  final bool clip;

  /// Where 0 dB sits, 0 to 1 — the top for a peak meter, below it for a level
  /// meter with headroom.
  final double zero;

  /// Voice index in `[1, 6]`; lit segments take its colour.
  final int voice;

  @override
  Widget build(BuildContext context) => PatchDisplayFrame(
    painter: _MeterPainter(
      level: level,
      peak: peak,
      clip: clip,
      zero: zero,
      color: PhiVoices.color(voice),
    ),
  );
}

class _MeterPainter extends CustomPainter {
  const _MeterPainter({
    required this.level,
    required this.peak,
    required this.clip,
    required this.zero,
    required this.color,
  });

  final double level;
  final double peak;
  final bool clip;
  final double zero;
  final Color color;

  /// Height of one LED segment and the gap below it.
  static const double _segment = 4;
  static const double _gap = 1;

  /// Inset of the bar from the frame.
  static const double _inset = 3;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final width = size.width - 2 * _inset;
    final lamp = width.clamp(0.0, 8.0);
    final top = _inset + lamp + _inset;
    final bottom = size.height - _inset;
    final span = bottom - top;
    if (span <= 0 || width <= 0) return;

    canvas.drawRect(
      Rect.fromLTWH(_inset, _inset, width, lamp),
      Paint()..color = clip ? PhiColors.hot : PhiColors.bg3,
    );

    final lit = level.clamp(0.0, 1.0);
    final count = (span / (_segment + _gap)).floor();
    final off = Paint()..color = PhiColors.bg2;
    for (var i = 0; i < count; i++) {
      final from = i / count;
      final y = bottom - (i + 1) * (_segment + _gap) + _gap;
      final on = from < lit;
      final paint = !on
          ? off
          : (Paint()..color = from >= zero ? PhiColors.warm : color);
      canvas.drawRect(Rect.fromLTWH(_inset, y, width, _segment), paint);
    }

    if (peak > 0) {
      final y = bottom - peak.clamp(0.0, 1.0) * span;
      canvas.drawRect(
        Rect.fromLTWH(_inset, y - 1, width, 2),
        Paint()..color = PhiColors.fg0,
      );
    }
  }

  @override
  bool shouldRebuildSemantics(_MeterPainter old) => false;

  @override
  bool shouldRepaint(_MeterPainter old) =>
      old.level != level ||
      old.peak != peak ||
      old.clip != clip ||
      old.zero != zero ||
      old.color != color;
}
