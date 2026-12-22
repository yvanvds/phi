import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../listenable/stepped_listenable.dart';
import '../../tokens/phi_type.dart';
import '../text/steady_text.dart';
import 'level_colors.dart';
import 'level_readout_painter.dart';

/// The number under a fader: the peak in dB, in the colour of the meter.
///
/// It is painted and not a [Text], because the number moves with the sound: a text
/// would lay out the strip and update the semantics tree each time (issue #748). So
/// a screen reader does not get the level. It does get the volume of the fader.
class LevelReadout extends StatelessWidget {
  const LevelReadout({required this.peak, super.key});

  final ValueListenable<double> peak;

  @override
  Widget build(BuildContext context) {
    final style = PhiType.monoS();
    return SizedBox(
      width: double.infinity,
      height: SteadyText.sizeOf(
        context,
        LevelReadoutPainter.silence,
        style,
      ).height,
      child: CustomPaint(
        painter: LevelReadoutPainter(
          level: () => peak.value,
          style: DefaultTextStyle.of(context).style.merge(style),
          textScaler: MediaQuery.textScalerOf(context),
          repaint: Visibility.of(context)
              ? SteppedListenable(
                  peak,
                  () => (
                    LevelReadoutPainter.format(peak.value),
                    LevelColors.of(peak.value),
                  ),
                )
              : null,
        ),
      ),
    );
  }
}
