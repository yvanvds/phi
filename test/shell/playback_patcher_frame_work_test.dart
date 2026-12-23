import 'package:flutter_test/flutter_test.dart';
import 'package:phi/design/widgets/patcher/patch_cable_painter.dart';
import 'package:phi/design/widgets/patcher/patch_grid_painter.dart';
import 'package:phi/design/widgets/patcher/patch_level_meter.dart';
import 'package:phi/domain/patcher/patch_port.dart';
import 'package:phi/domain/patcher/patch_port_id.dart';
import 'package:phi/surfaces/patcher/patcher_cable_layer.dart';
import 'package:phi/surfaces/patcher/patcher_canvas.dart';
import 'package:phi/surfaces/patcher/patcher_node_view.dart';
import 'package:yse/yse.dart';

import '../design/test_support/frame_work.dart';
import 'test_support/playing_app.dart';

/// What the whole app builds and paints of a patch while clips play (issue #755). The
/// meters and the CPU load of the shell move too.
void main() {
  testWidgets('only its displays, not the grid, the cables or the canvas', (
    tester,
  ) async {
    final app = await PlayingApp.start(tester, bars: [4, 4]);
    await app.showPatch([Obj.dSine, Obj.dMeter, Obj.dScope, Obj.dDac]);
    final [sine, ...others] = app.patcher.graph.nodes.toList();
    for (final node in others) {
      final done = app.patcher.connect(
        PatchPortId(nodeId: sine.id, side: PatchPortSide.output, index: 0),
        PatchPortId(nodeId: node.id, side: PatchPortSide.input, index: 0),
      );
      expect(done, isTrue);
    }
    await app.run(const Duration(seconds: 1));

    var frames = 0;
    final work = await FrameWork.during(() async {
      frames = await app.run(const Duration(seconds: 1));
    });
    final meters = work.builtTypes.where((type) => type == PatchLevelMeter);
    expect(meters.length, inInclusiveRange(15, frames));
    for (final painter in [PatchGridPainter, PatchCablePainter]) {
      expect(work.painterTypes, isNot(contains(painter)));
    }
    for (final widget in [PatcherCanvas, PatcherCableLayer, PatcherNodeView]) {
      expect(work.builtTypes, isNot(contains(widget)));
    }
    await app.dispose();
  });
}
