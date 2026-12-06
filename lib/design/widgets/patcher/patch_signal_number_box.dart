import 'package:flutter/widgets.dart';

import '../../tokens/phi_colors.dart';
import '../../tokens/phi_type.dart';
import '../../tokens/phi_voices.dart';
import 'patch_number_box.dart';

/// The `~number` object drawn as **only itself**: a number box (the cut
/// corner says "number") whose readout is led by a mark of its mode — `~` in
/// the voice colour while it monitors its signal, `→` while it shows the
/// number it outputs (issue #571).
///
/// Visual-only: a press (which switches the mode) belongs to the caller.
class PatchSignalNumberBox extends StatelessWidget {
  const PatchSignalNumberBox({
    required this.text,
    required this.monitoring,
    required this.voice,
    super.key,
  });

  /// The number as it is shown.
  final String text;

  /// Whether the box monitors its signal (else it shows its output).
  final bool monitoring;

  /// Voice index in `[1, 6]`; the monitor mark takes its colour.
  final int voice;

  /// The mark for monitor mode.
  static const String monitorMark = '~';

  /// The mark for output mode.
  static const String outputMark = '→';

  @override
  Widget build(BuildContext context) {
    final style = PhiType.monoS();
    return PatchNumberBox(
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: '${monitoring ? monitorMark : outputMark} ',
              style: style.copyWith(
                color: monitoring ? PhiVoices.color(voice) : PhiColors.fg2,
              ),
            ),
            TextSpan(
              text: text,
              style: style.copyWith(color: PhiColors.fg0),
            ),
          ],
        ),
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.clip,
      ),
    );
  }
}
