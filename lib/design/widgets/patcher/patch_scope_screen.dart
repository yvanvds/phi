import 'package:flutter/widgets.dart';

import '../../../domain/patcher/display/patch_scope_trace.dart';
import '../../tokens/phi_colors.dart';
import '../../tokens/phi_voices.dart';
import 'patch_display_frame.dart';

/// The `~scope` object drawn as **only itself**: an oscilloscope screen
/// (issue #571). A waveform trace fills the band between each point's
/// minimum and maximum, left to right; an X/Y trace is a line from point to
/// point. Both span -1 (bottom, left) to 1 (top, right), with the zero lines
/// faint behind them. An empty trace — before the first — draws the screen
/// alone.
///
/// Visual-only.
class PatchScopeScreen extends StatelessWidget {
  const PatchScopeScreen({required this.trace, required this.voice, super.key});

  /// The trace to draw.
  final PatchScopeTrace trace;

  /// Voice index in `[1, 6]`; the trace takes its colour.
  final int voice;

  @override
  Widget build(BuildContext context) => PatchDisplayFrame(
    painter: _ScopePainter(trace: trace, color: PhiVoices.color(voice)),
  );
}

class _ScopePainter extends CustomPainter {
  const _ScopePainter({required this.trace, required this.color});

  final PatchScopeTrace trace;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final grid = Paint()
      ..color = PhiColors.line1
      ..strokeWidth = 1;
    double y(double v) => (1 - v) / 2 * size.height;
    double x(double v) => (1 + v) / 2 * size.width;
    canvas.drawLine(Offset(0, y(0)), Offset(size.width, y(0)), grid);
    if (trace.xy) {
      canvas.drawLine(Offset(x(0), 0), Offset(x(0), size.height), grid);
    }
    final n = trace.points;
    if (n == 0) return;

    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.25
      ..strokeJoin = StrokeJoin.round;
    final path = Path();
    if (trace.xy) {
      path.moveTo(x(trace.first[0]), y(trace.second[0]));
      for (var i = 1; i < n; i++) {
        path.lineTo(x(trace.first[i]), y(trace.second[i]));
      }
      canvas.drawPath(path, stroke);
      return;
    }
    // The band: across the maxima, then back along the minima.
    double px(int i) => n == 1 ? size.width / 2 : i / (n - 1) * size.width;
    path.moveTo(px(0), y(trace.second[0]));
    for (var i = 1; i < n; i++) {
      path.lineTo(px(i), y(trace.second[i]));
    }
    for (var i = n - 1; i >= 0; i--) {
      path.lineTo(px(i), y(trace.first[i]));
    }
    path.close();
    canvas
      ..drawPath(path, Paint()..color = color.withValues(alpha: 0.35))
      ..drawPath(path, stroke);
  }

  @override
  bool shouldRebuildSemantics(_ScopePainter old) => false;

  @override
  bool shouldRepaint(_ScopePainter old) =>
      old.color != color || !identical(old.trace, trace);
}
