import 'package:flutter/widgets.dart';

import '../../../domain/patcher/filter_editor/filter_graph_state.dart';
import '../../../domain/patcher/filter_editor/filter_graph_view.dart';
import '../../tokens/phi_colors.dart';
import '../../tokens/phi_type.dart';
import '../../tokens/phi_voices.dart';
import 'patch_display_frame.dart';

/// The plot of a `~filtergraph` (issue #485): the magnitude response of all
/// its bands together, frequency across on a logarithmic axis and gain up in
/// decibels, laid out by [FilterGraphView], with a numbered handle per band.
///
/// Faint marks stand at each decade and at ±12 dB, a brighter one at 0 dB.
/// The response is filled between its line and 0 dB, and the [edited] band's
/// own response is traced thinly under it. A filter band's handle sits at its
/// frequency and, when it reads its gain, at its gain; the edited band's is
/// filled, the [selected] one (held by a drag) ringed, and the highlighted one
/// (`selectfilt`) drawn brighter. A band of plain coefficients has no handle.
///
/// The curve is worked out here from the coefficients at [sampleRate], the
/// rate the engine computed them at. Before the object is first read
/// ([state] null) only the axes are drawn.
///
/// Visual-only: dragging belongs to the caller.
class PatchFilterGraph extends StatelessWidget {
  const PatchFilterGraph({
    required this.state,
    required this.sampleRate,
    required this.voice,
    this.selected,
    super.key,
  });

  /// The bands to draw, or null before the first read.
  final FilterGraphState? state;

  /// The engine's sample rate in Hz (0: not known, taken as 48 kHz).
  final double sampleRate;

  /// Voice index in `[1, 6]`; the curve and handles take its colour.
  final int voice;

  /// The band a drag holds, if any.
  final int? selected;

  @override
  Widget build(BuildContext context) => PatchDisplayFrame(
    painter: _FilterGraphPainter(
      state: state,
      sampleRate: sampleRate,
      selected: selected,
      color: PhiVoices.color(voice),
      label: PhiType.monoS(),
    ),
  );
}

class _FilterGraphPainter extends CustomPainter {
  const _FilterGraphPainter({
    required this.state,
    required this.sampleRate,
    required this.selected,
    required this.color,
    required this.label,
  });

  final FilterGraphState? state;
  final double sampleRate;
  final int? selected;
  final Color color;
  final TextStyle label;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final view = FilterGraphView(
      width: size.width,
      height: size.height,
      sampleRate: sampleRate,
    );
    final grid = Paint()
      ..color = PhiColors.line1
      ..strokeWidth = 1;
    for (var hz = 100.0; hz < view.highHz; hz *= 10) {
      final x = view.xOf(hz);
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), grid);
    }
    for (final db in const [-12.0, 12.0]) {
      final y = view.yOfDb(db);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }
    final zero = view.yOfDb(0);
    canvas.drawLine(
      Offset(0, zero),
      Offset(size.width, zero),
      Paint()
        ..color = PhiColors.line2
        ..strokeWidth = 1,
    );

    final state = this.state;
    if (state == null) return;
    final rate = view.sampleRate;

    // The response, a point every two pixels across the plot.
    Path curve(double Function(double hz) magnitude) {
      final path = Path();
      const left = FilterGraphView.inset;
      final right = size.width - FilterGraphView.inset;
      var first = true;
      for (var x = left; x <= right + 0.5; x += 2) {
        final hz = view.hzAtExact(x);
        final db = FilterGraphView.toDb(magnitude(hz))
            .clamp(-4 * FilterGraphView.rangeDb, 4 * FilterGraphView.rangeDb);
        final y = view.yOfDb(db.isNaN ? 0 : db);
        if (first) {
          path.moveTo(x, y);
          first = false;
        } else {
          path.lineTo(x, y);
        }
      }
      return path;
    }

    final edited = state.edited < state.bands.length
        ? state.bands[state.edited]
        : null;
    if (edited != null && state.bands.length > 1) {
      canvas.drawPath(
        curve((hz) => edited.magnitudeAt(hz, rate)),
        Paint()
          ..color = color.withValues(alpha: 0.45)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1,
      );
    }
    final total = curve((hz) => state.magnitudeAt(hz, rate));
    final fill = Path.from(total)
      ..lineTo(size.width - FilterGraphView.inset, zero)
      ..lineTo(FilterGraphView.inset, zero)
      ..close();
    canvas
      ..drawPath(fill, Paint()..color = color.withValues(alpha: 0.18))
      ..drawPath(
        total,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );

    for (var i = 0; i < state.bands.length; i++) {
      final band = state.bands[i];
      if (!band.isEditable) continue;
      final (hx, hy) = view.handleOf(band);
      final centre = Offset(hx, hy);
      final bright = i == state.highlighted || i == selected;
      canvas
        ..drawCircle(
          centre,
          FilterGraphView.handleRadius,
          Paint()
            ..color = i == state.edited
                ? color
                : PhiColors.bg1.withValues(alpha: 0.85),
        )
        ..drawCircle(
          centre,
          FilterGraphView.handleRadius,
          Paint()
            ..color = bright ? PhiColors.fg0 : color
            ..style = PaintingStyle.stroke
            ..strokeWidth = bright ? 2 : 1.25,
        );
      if (i == selected) {
        canvas.drawCircle(
          centre,
          FilterGraphView.handleRadius + 3,
          Paint()
            ..color = color.withValues(alpha: 0.6)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1,
        );
      }
      final text = TextPainter(
        text: TextSpan(
          text: '${i + 1}',
          style: label.copyWith(color: PhiColors.fg1),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      text.paint(
        canvas,
        centre +
            const Offset(FilterGraphView.handleRadius + 1, -1) -
            Offset(0, text.height),
      );
    }
  }

  @override
  bool shouldRepaint(_FilterGraphPainter old) =>
      old.state != state ||
      old.sampleRate != sampleRate ||
      old.selected != selected ||
      old.color != color ||
      old.label != label;
}
