import 'package:flutter/widgets.dart';

import '../../../domain/patcher/display/patch_plot_frame.dart';
import '../../tokens/phi_colors.dart';
import '../../tokens/phi_voices.dart';
import 'patch_display_frame.dart';

/// The `~plot` object drawn as **only itself**: every subplot's values as a
/// line across its own axes, overlaid (issue #571). Each subplot's origin
/// lines are drawn faint behind it, and each takes the next voice colour from
/// the node's, so the subplots of one plot tell apart.
///
/// Visual-only.
class PatchPlotGraph extends StatelessWidget {
  const PatchPlotGraph({required this.frame, required this.voice, super.key});

  /// The frame to draw.
  final PatchPlotFrame frame;

  /// Voice index in `[1, 6]`; subplot `i` takes voice `voice + i`.
  final int voice;

  @override
  Widget build(BuildContext context) => PatchDisplayFrame(
    painter: _PlotPainter(frame: frame, voice: voice),
  );
}

class _PlotPainter extends CustomPainter {
  const _PlotPainter({required this.frame, required this.voice});

  final PatchPlotFrame frame;
  final int voice;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final axis = Paint()
      ..color = PhiColors.line2
      ..strokeWidth = 1;
    for (final (i, plot) in frame.subplots.indexed) {
      final ox = plot.domain.position(plot.xOrigin);
      final oy = plot.range.position(plot.yOrigin);
      if (ox.isFinite && ox >= 0 && ox <= 1) {
        final x = ox * size.width;
        canvas.drawLine(Offset(x, 0), Offset(x, size.height), axis);
      }
      if (oy.isFinite && oy >= 0 && oy <= 1) {
        final y = (1 - oy) * size.height;
        canvas.drawLine(Offset(0, y), Offset(size.width, y), axis);
      }
      final n = plot.values.length;
      if (n == 0) continue;
      final line = Path();
      var started = false;
      for (var j = 0; j < n; j++) {
        final up = plot.range.position(plot.shown(j));
        if (up.isNaN) continue;
        // Far off the axis — infinitely far too, like a decibel subplot's
        // silence — is drawn at its edge's neighbourhood, so the line still
        // leaves the box in the right direction.
        final y = (1 - up.clamp(-1.0, 2.0)) * size.height;
        final x = plot.domainPosition(j) * size.width;
        if (started) {
          line.lineTo(x, y);
        } else {
          line.moveTo(x, y);
          started = true;
        }
      }
      canvas.drawPath(
        line,
        Paint()
          ..color = PhiVoices.color(voice + i)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.25
          ..strokeJoin = StrokeJoin.round,
      );
    }
  }

  @override
  bool shouldRebuildSemantics(_PlotPainter old) => false;

  @override
  bool shouldRepaint(_PlotPainter old) =>
      old.voice != voice || !identical(old.frame, frame);
}
