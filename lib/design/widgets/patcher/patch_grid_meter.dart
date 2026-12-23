import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../tokens/phi_colors.dart';
import '../../tokens/phi_voices.dart';
import 'patch_display_frame.dart';

/// The `~gridmeter` object drawn as **only itself**: a row of cells, one per
/// signal inlet, each as bright as its level (issue #571).
///
/// A cell glows in the voice colour from dark (the bottom of the meter's
/// range) to full (0 dB), and in the hot token above 0 dB. A muted cell is
/// struck through and stays dark.
///
/// Visual-only: a press on a cell (which mutes or unmutes it) belongs to the
/// caller; [cellAt] says which cell a point is over.
class PatchGridMeter extends StatelessWidget {
  const PatchGridMeter({
    required this.levels,
    required this.muted,
    required this.voice,
    super.key,
  });

  /// Each cell's brightness, 0 (dark) to 1 (0 dB), above 1 when louder.
  final List<double> levels;

  /// Each cell's mute state.
  final List<bool> muted;

  /// Voice index in `[1, 6]`; the cells take its colour.
  final int voice;

  /// The cell under [dx] across a grid [width] wide holding [cells], or null
  /// outside it.
  static int? cellAt(double dx, double width, int cells) {
    if (cells <= 0 || width <= 0 || dx < 0 || dx >= width) return null;
    return (dx / width * cells).floor().clamp(0, cells - 1);
  }

  @override
  Widget build(BuildContext context) => PatchDisplayFrame(
    painter: _GridPainter(
      levels: levels,
      muted: muted,
      color: PhiVoices.color(voice),
    ),
  );
}

class _GridPainter extends CustomPainter {
  const _GridPainter({
    required this.levels,
    required this.muted,
    required this.color,
  });

  final List<double> levels;
  final List<bool> muted;
  final Color color;

  static const double _gap = 2;

  @override
  void paint(Canvas canvas, Size size) {
    final n = levels.length;
    if (size.isEmpty || n == 0) return;
    final width = size.width / n;
    final strike = Paint()
      ..color = PhiColors.fg3
      ..strokeWidth = 1;
    for (var i = 0; i < n; i++) {
      final cell = Rect.fromLTRB(
        i * width + _gap,
        _gap,
        (i + 1) * width - _gap,
        size.height - _gap,
      );
      final isMuted = i < muted.length && muted[i];
      final level = isMuted ? 0.0 : levels[i];
      final fill = level > 1
          ? PhiColors.hot
          : Color.lerp(PhiColors.bg2, color, level.clamp(0.0, 1.0))!;
      canvas.drawRect(cell, Paint()..color = fill);
      if (isMuted) canvas.drawLine(cell.bottomLeft, cell.topRight, strike);
    }
  }

  @override
  bool shouldRebuildSemantics(_GridPainter old) => false;

  @override
  bool shouldRepaint(_GridPainter old) =>
      old.color != color ||
      !listEquals(old.levels, levels) ||
      !listEquals(old.muted, muted);
}
