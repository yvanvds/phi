import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import '../../../design/widgets/patcher/patch_level_meter.dart';
import '../../../domain/patcher/display/meter_scale.dart';
import '../../../domain/patcher/display/patch_meter_reading.dart';
import '../../../domain/patcher/patch_node.dart';
import '../../../engine/state/patcher_controller.dart';
import 'display_state_builder.dart';

/// Body for the `~meter` and `~levelmeter` nodes — a live [PatchLevelMeter]
/// (issue #571).
///
/// A `~meter` reports amplitudes, read on [MeterScale.peak]; a `~levelmeter`
/// reports dB against its own offset, read on [MeterScale.level], with the
/// headroom above its 0 lit warm. **In run mode** a click sends `clear`, which
/// turns the clip lamp off and drops the held peak, as a click on Max's meter
/// does.
class MeterNodeBody extends StatelessWidget {
  /// A `~meter`: amplitudes on a peak scale.
  const MeterNodeBody.peak({
    required this.node,
    required this.controller,
    super.key,
  }) : decibels = false;

  /// A `~levelmeter`: decibels on a level scale.
  const MeterNodeBody.level({
    required this.node,
    required this.controller,
    super.key,
  }) : decibels = true;

  final PatchNode node;
  final PatcherController controller;

  /// Whether the object reports decibels rather than amplitudes.
  final bool decibels;

  MeterScale get _scale => decibels ? MeterScale.level : MeterScale.peak;

  double _position(double v) =>
      decibels ? _scale.positionOfDb(v) : _scale.positionOfAmplitude(v);

  @override
  Widget build(BuildContext context) {
    return DisplayStateBuilder<PatchMeterReading>(
      node: node,
      controller: controller,
      builder: (context, reading, reread) => Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (e) {
          if (e.buttons != kPrimaryButton) return;
          controller.sendControlMessage(node.id, inlet: 0, message: 'clear');
          reread();
        },
        child: PatchLevelMeter(
          level: reading == null ? 0 : _position(reading.level),
          peak: reading == null ? 0 : _position(reading.heldPeak),
          clip: reading?.clip ?? false,
          zero: _scale.zeroPosition,
          voice: node.voice,
        ),
      ),
    );
  }
}
