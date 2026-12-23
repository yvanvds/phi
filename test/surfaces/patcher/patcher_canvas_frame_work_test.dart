import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phi/design/widgets/patcher/patch_cable_painter.dart';
import 'package:phi/design/widgets/patcher/patch_grid_painter.dart';
import 'package:phi/design/widgets/patcher/patch_level_meter.dart';
import 'package:phi/domain/patcher/patch_node.dart';
import 'package:phi/domain/patcher/patch_port.dart';
import 'package:phi/domain/patcher/patch_port_id.dart';
import 'package:phi/engine/state/node_type_registry.dart';
import 'package:phi/engine/state/patcher_controller.dart';
import 'package:phi/surfaces/patcher/patcher_cable_layer.dart';
import 'package:phi/surfaces/patcher/patcher_canvas.dart';
import 'package:phi/surfaces/patcher/patcher_node_types.dart';
import 'package:phi/surfaces/patcher/patcher_node_view.dart';
import 'package:yse/yse.dart';

import '../../design/test_support/frame_work.dart';
import '../../shell/test_support/moving_patcher_gateway.dart';

/// What the canvas builds and paints when one thing on it changes (issue #755).
void main() {
  late MovingPatcherGateway gateway;
  late PatcherController controller;

  setUp(() {
    registerBuiltInPatcherNodes();
    gateway = MovingPatcherGateway();
    controller = PatcherController(gateway);
  });

  tearDown(() => controller.dispose());

  PatchNode add(String type, Offset at) => controller.addNode(
    desc:
        NodeTypeRegistry.instance.find(type) ??
        NodeDescriptor(
          type: type,
          defaultArgs: '',
          inputs: const [],
          outputs: const [],
        ),
    position: at,
  );

  void cable(PatchNode from, PatchNode to) => expect(
    controller.connect(
      PatchPortId(nodeId: from.id, side: PatchPortSide.output, index: 0),
      PatchPortId(nodeId: to.id, side: PatchPortSide.input, index: 0),
    ),
    isTrue,
  );

  /// A sine that goes to a meter and to [others] more objects.
  Future<void> pumpPatch(WidgetTester tester, {int others = 1}) async {
    final sine = add(Obj.dSine, const Offset(20, 20));
    cable(sine, add(Obj.dMeter, const Offset(20, 100)));
    for (var i = 0; i < others; i++) {
      final at = Offset(120 + 70.0 * (i % 8), 100 + 50.0 * (i ~/ 8));
      cable(sine, add(Obj.dDac, at));
    }
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: PatcherCanvas(controller: controller)),
      ),
    );
    controller.refreshGuiValues();
    await tester.pumpAndSettle();
  }

  Future<FrameWork> reading(WidgetTester tester) => FrameWork.during(() async {
    gateway.seconds += 0.1;
    expect(controller.refreshGuiValues(), 1);
    await tester.pump();
  });

  testWidgets('a reading draws its display, not the grid or the cables', (
    tester,
  ) async {
    await pumpPatch(tester);
    double level() =>
        tester.widget<PatchLevelMeter>(find.byType(PatchLevelMeter)).level;
    final before = level();

    final work = await reading(tester);
    expect(level(), isNot(before));
    expect(work.painters, hasLength(1), reason: 'the meter');
    expect(work.painterTypes, isNot(contains(PatchGridPainter)));
    expect(work.painterTypes, isNot(contains(PatchCablePainter)));
    expect(work.builtTypes, contains(PatchLevelMeter));
    expect(work.builtTypes, isNot(contains(PatcherCableLayer)));
    expect(work.builtTypes, isNot(contains(PatcherNodeView)));
  });

  testWidgets('a number from a cable draws its box alone', (tester) async {
    await pumpPatch(tester);
    final number = add(Obj.gFloat, const Offset(20, 300));
    await tester.pumpAndSettle();
    final work = await FrameWork.during(() async {
      gateway.nodes[number.id.value]!.guiValue = '1234.5';
      expect(controller.refreshGuiValues(), 1);
      await tester.pump();
    });
    expect(find.text('1234.5'), findsOneWidget);
    expect(work.painterTypes, isNot(contains(PatchGridPainter)));
    expect(work.painterTypes, isNot(contains(PatchCablePainter)));
    expect(work.builtTypes, isNot(contains(PatcherNodeView)));
  });

  testWidgets('a reading costs the same in a bigger patch', (tester) async {
    await pumpPatch(tester);
    final small = await reading(tester);
    await tester.pumpWidget(const SizedBox());
    controller.dispose();
    gateway = MovingPatcherGateway();
    controller = PatcherController(gateway);

    await pumpPatch(tester, others: 40);
    final big = await reading(tester);
    expect(big.built, hasLength(small.built.length));
    expect(big.painted, small.painted);
  });

  for (final (name, view) in [
    ('pan', Matrix4.translationValues(-120, -40, 0)),
    ('zoom', Matrix4.diagonal3Values(0.5, 0.5, 1)),
  ]) {
    testWidgets('a $name draws the grid and moves the rest as it is', (
      tester,
    ) async {
      await pumpPatch(tester);
      final meter = tester.getRect(find.byType(PatchLevelMeter));
      final work = await FrameWork.during(() async {
        controller.transform.value = view;
        await tester.pump();
      });
      expect(work.painterTypes, [PatchGridPainter]);
      expect(work.builtTypes, isNot(contains(PatcherCableLayer)));
      expect(work.builtTypes, isNot(contains(PatcherNodeView)));
      expect(
        tester.getRect(find.byType(PatchLevelMeter)),
        MatrixUtils.transformRect(view, meter),
      );
    });
  }

  testWidgets('a moved node takes its cables along', (tester) async {
    await pumpPatch(tester);
    final work = await FrameWork.during(() async {
      controller.graph.nodes.last.moveTo(const Offset(300, 200));
      await tester.pump();
    });
    expect(work.painterTypes, contains(PatchCablePainter));
    expect(work.painterTypes, isNot(contains(PatchGridPainter)));
  });
}
