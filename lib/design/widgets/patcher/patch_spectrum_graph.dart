import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../../domain/patcher/display/patch_spectrum_frame.dart';
import '../../../domain/patcher/display/spectrum_scale.dart';
import '../../tokens/phi_colors.dart';
import '../../tokens/phi_voices.dart';
import 'patch_display_frame.dart';

/// The `~spectroscope` object drawn as **only itself**: a spectrum graph
/// (issue #571). Frequency runs across on a logarithmic axis, amplitude up in
/// decibels (a phase frame from -π to π), laid out by [SpectrumScale]; the
/// graph is filled beneath its line, with faint marks at each decade. An
/// empty frame — before the first — draws the axes alone.
///
/// Visual-only.
class PatchSpectrumGraph extends StatelessWidget {
  const PatchSpectrumGraph({
    required this.frame,
    required this.voice,
    this.scale = const SpectrumScale(),
    super.key,
  });

  /// The frame to draw.
  final PatchSpectrumFrame frame;

  /// How the frame is laid out.
  final SpectrumScale scale;

  /// Voice index in `[1, 6]`; the graph takes its colour.
  final int voice;

  @override
  Widget build(BuildContext context) => PatchDisplayFrame(
    painter: _SpectrumPainter(
      frame: frame,
      scale: scale,
      color: PhiVoices.color(voice),
    ),
  );
}

class _SpectrumPainter extends CustomPainter {
  const _SpectrumPainter({
    required this.frame,
    required this.scale,
    required this.color,
  });

  final PatchSpectrumFrame frame;
  final SpectrumScale scale;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final nyquist = frame.sampleRate / 2;
    final grid = Paint()
      ..color = PhiColors.line1
      ..strokeWidth = 1;
    if (nyquist > scale.lowHz) {
      for (var hz = 100.0; hz < nyquist; hz *= 10) {
        final x = scale.positionOfFrequency(hz, nyquist) * size.width;
        canvas.drawLine(Offset(x, 0), Offset(x, size.height), grid);
      }
    }
    final bins = frame.bins;
    if (bins.length < 2 || nyquist <= scale.lowHz) return;

    double up(double v) =>
        frame.phase ? scale.positionOfPhase(v) : scale.positionOfAmplitude(v);
    final line = Path();
    var started = false;
    var lastX = 0.0;
    var firstX = 0.0;
    for (var j = 1; j < bins.length; j++) {
      final p = scale.positionOfFrequency(frame.binFrequency(j), nyquist);
      if (p < 0) continue;
      final x = p * size.width;
      final y = (1 - up(bins[j])) * size.height;
      if (!started) {
        line.moveTo(x, y);
        firstX = x;
        started = true;
      } else {
        line.lineTo(x, y);
      }
      lastX = x;
    }
    if (!started) return;
    final fill = Path.from(line)
      ..lineTo(lastX, size.height)
      ..lineTo(firstX, size.height)
      ..close();
    canvas
      ..drawPath(fill, Paint()..color = color.withValues(alpha: 0.25))
      ..drawPath(
        line,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.min(1.25, size.width / bins.length + 0.5),
      );
  }

  @override
  bool shouldRebuildSemantics(_SpectrumPainter old) => false;

  @override
  bool shouldRepaint(_SpectrumPainter old) =>
      old.color != color || old.scale != scale || !identical(old.frame, frame);
}
