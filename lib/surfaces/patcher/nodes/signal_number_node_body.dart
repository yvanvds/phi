import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import '../../../design/widgets/patcher/patch_signal_number_box.dart';
import '../../../domain/patcher/display/patch_signal_number_reading.dart';
import '../../../domain/patcher/patch_node.dart';
import '../../../engine/state/patcher_controller.dart';
import 'display_state_builder.dart';

/// Body for the `~number` node — a live [PatchSignalNumberBox] (issue #571).
///
/// It shows what the object shows: a sample of its input signal in monitor
/// mode, the number it outputs as a signal in output mode, led by a mark of
/// the mode. **In run mode** a click switches the mode (`mode 1` / `mode 2`)
/// when the object allows both.
class SignalNumberNodeBody extends StatelessWidget {
  const SignalNumberNodeBody({
    required this.node,
    required this.controller,
    super.key,
  });

  final PatchNode node;
  final PatcherController controller;

  /// [value] as the box prints it: at most four decimals, no trailing zeros.
  static String format(double value) {
    if (value.isNaN) return 'nan';
    if (value == value.roundToDouble() && value.abs() < 1e15) {
      return value.toInt().toString();
    }
    var text = value.toStringAsFixed(4);
    text = text.replaceFirst(RegExp(r'0+$'), '');
    return text.endsWith('.') ? text.substring(0, text.length - 1) : text;
  }

  @override
  Widget build(BuildContext context) {
    return DisplayStateBuilder<PatchSignalNumberReading>(
      node: node,
      controller: controller,
      builder: (context, number, reread) => Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (e) {
          if (e.buttons != kPrimaryButton) return;
          if (number == null || !number.canSwitch) return;
          controller.sendControlMessage(
            node.id,
            inlet: 0,
            message: number.monitoring ? 'mode 1' : 'mode 2',
          );
          reread();
        },
        child: PatchSignalNumberBox(
          text: format(number?.value ?? 0),
          monitoring: number?.monitoring ?? true,
          voice: node.voice,
        ),
      ),
    );
  }
}
