import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import '../../../design/widgets/patcher/patch_grid_meter.dart';
import '../../../domain/patcher/display/patch_grid_meter_reading.dart';
import '../../../domain/patcher/patch_node.dart';
import '../../../engine/state/patcher_controller.dart';
import 'display_state_builder.dart';

/// Body for the `~gridmeter` node — a live [PatchGridMeter], a cell per
/// signal inlet (issue #571).
///
/// **In run mode** a click on a cell mutes it, or unmutes a muted one, with
/// the object's own `mute <cell> <0|1>` (cells counted from 1). The mute
/// states are the object's, so a `solo` or `muteall` arriving over a cable
/// shows here too.
class GridMeterNodeBody extends StatelessWidget {
  const GridMeterNodeBody({
    required this.node,
    required this.controller,
    super.key,
  });

  final PatchNode node;
  final PatcherController controller;

  @override
  Widget build(BuildContext context) {
    return DisplayStateBuilder<PatchGridMeterReading>(
      node: node,
      controller: controller,
      // The width is asked for on a press, and not from a `LayoutBuilder`: that lays
      // out again on every reading, which marks the semantics around it (issue #750).
      builder: (context, grid, reread) => Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (e) {
          if (e.buttons != kPrimaryButton || grid == null) return;
          final cell = PatchGridMeter.cellAt(
            e.localPosition.dx,
            context.size?.width ?? 0,
            grid.cells,
          );
          if (cell == null) return;
          controller.sendControlMessage(
            node.id,
            inlet: 0,
            message: 'mute ${cell + 1} ${grid.muted[cell] ? 0 : 1}',
          );
          reread();
        },
        child: PatchGridMeter(
          levels: grid?.levels ?? const [],
          muted: grid?.muted ?? const [],
          voice: node.voice,
        ),
      ),
    );
  }
}
