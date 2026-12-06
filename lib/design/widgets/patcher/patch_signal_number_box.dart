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
/// Visual-only: the presses belong to the caller. [onMarkPressed] reports a
/// tap on the mode mark (which switches the mode), and [field], when given,
/// takes the number's place — the editor a box in output mode takes a number
/// through (issue #578).
class PatchSignalNumberBox extends StatelessWidget {
  const PatchSignalNumberBox({
    required this.text,
    required this.monitoring,
    required this.voice,
    this.field,
    this.onMarkPressed,
    super.key,
  });

  /// The number as it is shown.
  final String text;

  /// Whether the box monitors its signal (else it shows its output).
  final bool monitoring;

  /// Voice index in `[1, 6]`; the monitor mark takes its colour.
  final int voice;

  /// Shown in place of [text]: the caller's editor for the number.
  final Widget? field;

  /// Called when the mode mark is tapped.
  final VoidCallback? onMarkPressed;

  /// The mark for monitor mode.
  static const String monitorMark = '~';

  /// The mark for output mode.
  static const String outputMark = '→';

  /// Key on the mode mark, so a test can tap it.
  static const Key markKey = Key('PatchSignalNumberBox.mark');

  @override
  Widget build(BuildContext context) {
    final style = PhiType.monoS();
    return PatchNumberBox(
      child: Row(
        children: [
          GestureDetector(
            key: markKey,
            behavior: HitTestBehavior.opaque,
            onTap: onMarkPressed,
            child: Text(
              '${monitoring ? monitorMark : outputMark} ',
              style: style.copyWith(
                color: monitoring ? PhiVoices.color(voice) : PhiColors.fg2,
              ),
            ),
          ),
          Expanded(
            child:
                field ??
                Text(
                  text,
                  style: style.copyWith(color: PhiColors.fg0),
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.clip,
                ),
          ),
        ],
      ),
    );
  }
}
