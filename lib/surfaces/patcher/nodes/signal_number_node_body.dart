import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import '../../../design/widgets/patcher/patch_signal_number_box.dart';
import '../../../domain/patcher/display/patch_signal_number_reading.dart';
import '../../../domain/patcher/patch_node.dart';
import '../../../engine/state/patcher_controller.dart';
import 'display_state_builder.dart';
import 'number_entry_field.dart';

/// Body for the `~number` node — a live [PatchSignalNumberBox] (issue #571).
///
/// It shows what the object shows: a sample of its input signal in monitor
/// mode, the number it outputs as a signal in output mode, led by a mark of
/// the mode. **In run mode**, when the object allows both modes:
///
/// - in monitor mode a click anywhere on the box switches to output mode
///   (`mode 1`) — there is nothing else to do with a number it only shows;
/// - in output mode a click on the mark switches back (`mode 2`), and the
///   number takes a new one the way a `.f` box does (issue #578): drag it up
///   or down (Shift for finer steps), or click it, type and press Enter. The
///   number goes in as a float on inlet 0; the object clamps it to its range
///   and ramps to it, and the box shows the number the object reports.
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

  /// What the object shows now — the poll's read, or a fresh one after a
  /// write through the controller.
  double _value() {
    final state = controller.displayStateOf(node.id);
    return state is PatchSignalNumberReading ? state.value : 0;
  }

  @override
  Widget build(BuildContext context) {
    return DisplayStateBuilder<PatchSignalNumberReading>(
      node: node,
      controller: controller,
      builder: (context, number, reread) {
        void switchMode() {
          if (number == null || !number.canSwitch) return;
          controller.sendControlMessage(
            node.id,
            inlet: 0,
            message: number.monitoring ? 'mode 1' : 'mode 2',
          );
          reread();
        }

        final text = format(number?.value ?? 0);
        if (number == null || number.monitoring) {
          return Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: (e) {
              if (e.buttons == kPrimaryButton) switchMode();
            },
            child: PatchSignalNumberBox(
              text: text,
              monitoring: true,
              voice: node.voice,
            ),
          );
        }
        return PatchSignalNumberBox(
          text: text,
          monitoring: false,
          voice: node.voice,
          onMarkPressed: number.canSwitch ? switchMode : null,
          field: NumberEntryField(
            text: () => format(_value()),
            value: _value,
            onValue: (value) {
              controller.setControlValue(node.id, inlet: 0, value: value);
              reread();
            },
          ),
        );
      },
    );
  }
}
