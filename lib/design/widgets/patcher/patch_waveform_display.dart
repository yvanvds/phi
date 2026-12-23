import 'package:flutter/widgets.dart';

import '../../../domain/patcher/display/patch_waveform_view.dart';
import '../../tokens/phi_colors.dart';
import '../../tokens/phi_voices.dart';
import 'patch_display_frame.dart';

/// The `~waveform` object drawn as **only itself**: the samples of the part
/// of its buffer it shows, one minimum-to-maximum column per
/// [PatchWaveformView.columns], behind its selection and its play line
/// (issue #571). The zero line sits where the view's vertical offset puts it
/// and the columns are stretched by its vertical zoom. With no buffer the
/// panel is empty.
///
/// Visual-only: the mouse gestures belong to the caller.
class PatchWaveformDisplay extends StatelessWidget {
  const PatchWaveformDisplay({
    required this.view,
    required this.voice,
    super.key,
  });

  /// The view to draw.
  final PatchWaveformView view;

  /// Voice index in `[1, 6]`; the samples and the selection take its colour.
  final int voice;

  @override
  Widget build(BuildContext context) => PatchDisplayFrame(
    painter: _WaveformPainter(view: view, voice: voice),
  );
}

class _WaveformPainter extends CustomPainter {
  const _WaveformPainter({required this.view, required this.voice});

  final PatchWaveformView view;
  final int voice;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || !view.hasBuffer) return;
    final color = PhiVoices.color(voice);
    final zero = view.heightPositionOf(0) * size.height;
    canvas.drawLine(
      Offset(0, zero),
      Offset(size.width, zero),
      Paint()
        ..color = PhiColors.line1
        ..strokeWidth = 1,
    );

    final a = view.positionOf(view.selectionStart);
    final b = view.positionOf(view.selectionEnd);
    if (a != b) {
      canvas.drawRect(
        Rect.fromLTRB(
          (a < b ? a : b) * size.width,
          0,
          (a < b ? b : a) * size.width,
          size.height,
        ),
        Paint()..color = PhiVoices.glow(voice),
      );
    }

    final n = view.minima.length;
    if (n > 0) {
      final column = size.width / n;
      final paint = Paint()..color = color;
      for (var i = 0; i < n; i++) {
        final top = view.heightPositionOf(view.maxima[i]) * size.height;
        final bottom = view.heightPositionOf(view.minima[i]) * size.height;
        canvas.drawRect(
          Rect.fromLTRB(
            i * column,
            top,
            (i + 1) * column,
            // A flat column still shows as a hairline.
            bottom - top < 1 ? top + 1 : bottom,
          ),
          paint,
        );
      }
    }

    if (view.showsLine) {
      final x = view.positionOf(view.lineMs) * size.width;
      canvas.drawLine(
        Offset(x, 0),
        Offset(x, size.height),
        Paint()
          ..color = PhiColors.fg0
          ..strokeWidth = 1,
      );
    }
  }

  @override
  bool shouldRebuildSemantics(_WaveformPainter old) => false;

  @override
  bool shouldRepaint(_WaveformPainter old) =>
      old.voice != voice || !identical(old.view, view);
}
