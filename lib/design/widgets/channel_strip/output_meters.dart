import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../listenable/stepped_listenable.dart';
import '../../listenable/visible_listenable_builder.dart';
import '../../tokens/phi_colors.dart';
import '../../tokens/phi_radii.dart';
import '../../tokens/phi_spacing.dart';
import 'output_meter_painter.dart';

/// The master strip's layout-aware meter (design `docs/design/mix.md` §6): a
/// fixed-height row of thin vertical bars, one per speaker output, each filling
/// bottom-up to its output's peak. A device or layout swap changes how many there
/// are (two bars on stereo, six on 5.1). Otherwise the bars are only painted.
///
/// The bars share the strip's width, and the [PhiSpacing.s0] gap between
/// them is kept only while every bar is still at least that wide. A device
/// that opens many outputs (an ALSA `default` / `pipewire` PCM reports 128)
/// collapses the gaps instead of overflowing the strip — fixed-width gaps
/// alone outgrew the 68px row past ~34 outputs (issue #458).
class OutputMeters extends StatelessWidget {
  const OutputMeters({required this.peaks, super.key});

  /// The level of each output, linear.
  final ValueListenable<List<double>> peaks;

  static const double _height = 44;

  /// On the bar of the output at [index].
  static Key keyFor(int index) => Key('ChannelStrip.outputMeter.$index');

  /// While the bars are painted there can already be fewer outputs.
  double _peak(int index) =>
      index < peaks.value.length ? peaks.value[index].clamp(0.0, 1.0) : 0;

  @override
  Widget build(BuildContext context) => VisibleListenableBuilder(
    listenable: SteppedListenable(peaks, () => peaks.value.length),
    builder: (context) {
      final count = peaks.value.length;
      if (count == 0) return const SizedBox.shrink();
      return Container(
        height: _height + PhiSpacing.s2,
        padding: const EdgeInsets.only(top: PhiSpacing.s2),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final gap = _gap(count, constraints.maxWidth);
            return Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < count; i++) ...[
                  if (i > 0 && gap > 0) SizedBox(width: gap),
                  Expanded(key: keyFor(i), child: _bar(context, i)),
                ],
              ],
            );
          },
        ),
      );
    },
  );

  Widget _bar(BuildContext context, int index) {
    final pixels = _height * MediaQuery.devicePixelRatioOf(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: PhiColors.bg0,
        border: Border.all(color: PhiColors.line1),
        borderRadius: PhiRadii.all1,
      ),
      child: CustomPaint(
        painter: OutputMeterPainter(
          level: () => _peak(index),
          repaint: Visibility.of(context)
              ? SteppedListenable(peaks, () => (_peak(index) * pixels).round())
              : null,
        ),
      ),
    );
  }

  /// The gap between [count] bars sharing [width]: [PhiSpacing.s0] while each bar
  /// still gets at least that much width, else none.
  static double _gap(int count, double width) {
    if (count < 2 || !width.isFinite) return PhiSpacing.s0;
    final needed = (2 * count - 1) * PhiSpacing.s0;
    return needed <= width ? PhiSpacing.s0 : 0;
  }
}
