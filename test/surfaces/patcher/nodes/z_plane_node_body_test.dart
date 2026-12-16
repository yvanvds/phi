import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phi/design/widgets/patcher/patch_z_plane.dart';
import 'package:phi/design/widgets/patcher/patch_z_plane_bar.dart';
import 'package:phi/domain/patcher/filter_editor/z_plane_root.dart';
import 'package:phi/domain/patcher/filter_editor/z_plane_root_kind.dart';
import 'package:phi/domain/patcher/filter_editor/z_plane_view.dart';
import 'package:phi/domain/patcher/patch_node.dart';
import 'package:phi/engine/state/gui_value_read.dart';
import 'package:phi/engine/state/node_type_registry.dart';
import 'package:phi/engine/state/patcher_controller.dart';
import 'package:phi/surfaces/patcher/patcher_node_types.dart';
import 'package:yse/yse.dart';

import '../../../engine/test_doubles/fake_patcher_gateway.dart';

/// Widget tests for the `~zplane` editor (issue #485): the body draws the
/// roots it reads whole, follows sections driven from the graph, and turns a
/// drag on a pole or a zero and the stability check into the object's own
/// messages.
void main() {
  late FakePatcherGateway gateway;
  late PatcherController controller;

  setUp(() {
    registerBuiltInPatcherNodes();
    gateway = FakePatcherGateway();
    controller = PatcherController(gateway);
  });

  tearDown(() => controller.dispose());

  // Zeroes at ±i, poles at 0.5 ± 0.5i.
  const section = '1 0 1 -1 0.5 0 1 0 -1 0.5 0.5 0.5 -0.5';

  PatchNode addNode() {
    final registered = NodeTypeRegistry.instance.find(Obj.dZplane)!;
    return controller.addNode(
      desc: NodeDescriptor(
        type: Obj.dZplane,
        defaultSize: registered.defaultSize,
        defaultArgs: '',
        inputs: registered.inputs,
        outputs: registered.outputs,
        buildBody: registered.buildBody,
        readsGuiValue: registered.readsGuiValue,
        guiValueRead: registered.guiValueRead,
      ),
      position: Offset.zero,
    );
  }

  int handle() =>
      gateway.nodes.entries.firstWhere((e) => e.value.type == Obj.dZplane).key;

  List<String> sent() => [
    for (final c in gateway.calls)
      if (c.startsWith('sendMessage:${handle()}:0:'))
        c.substring('sendMessage:${handle()}:0:'.length),
  ];

  void seed(String value) {
    gateway.nodes[handle()]!.guiValue = value;
    controller.refreshGuiValues();
  }

  PatchZPlane plane(WidgetTester tester) =>
      tester.widget<PatchZPlane>(find.byType(PatchZPlane));

  Future<void> pumpBody(WidgetTester tester, PatchNode node) async {
    final size = node.size;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: size.width,
              height: size.height,
              child: Builder(
                builder: (context) => NodeTypeRegistry.instance
                    .find(node.type)!
                    .buildBody!(context, node, controller),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  /// The screen position of [re] + i·[im].
  Offset planeAt(WidgetTester tester, double re, double im) {
    final box = tester.getRect(find.byType(PatchZPlane));
    final (x, y) = ZPlaneView(
      width: box.width,
      height: box.height,
      extent: plane(tester).extent,
    ).toPixel(re, im);
    return box.topLeft + Offset(x, y);
  }

  test('registers as a whole-value GUI body, five in, four out', () {
    final d = NodeTypeRegistry.instance.find(Obj.dZplane)!;
    expect(d.readsGuiValue, isTrue);
    expect(d.guiValueRead, GuiValueRead.whole);
    expect(d.defaultSize, const Size(160, 184));
    expect(d.inputs, hasLength(5));
    expect(
      [for (final o in d.outputs) o.label],
      ['coefficients', 'zeroes', 'poles', 'gains'],
    );
  });

  testWidgets('draws the roots it reads, and the section count', (
    tester,
  ) async {
    final node = addNode();
    await pumpBody(tester, node);
    expect(plane(tester).state, isNull);

    seed('1 0 $section');
    await tester.pump();
    expect(plane(tester).state!.roots, hasLength(4));
    expect(plane(tester).extent, ZPlaneView.minExtent);
    expect(find.text('1 section'), findsOneWidget);

    seed('2 1 $section 1 0 0 0 0 3 0 3 0 0 0 0 0');
    await tester.pump();
    expect(find.text('2 sections'), findsOneWidget);
    expect(
      tester.widget<PatchZPlaneBar>(find.byType(PatchZPlaneBar)).constrainPoles,
      isTrue,
    );
    expect(plane(tester).extent, closeTo(3.45, 1e-9), reason: 'room for 3');
  });

  testWidgets('a drag on a pole moves it, each step a pole message', (
    tester,
  ) async {
    final node = addNode();
    await pumpBody(tester, node);
    seed('1 0 $section');
    await tester.pump();
    gateway.calls.clear();

    final drag = await tester.startGesture(planeAt(tester, 0.5, -0.5));
    await tester.pump();
    expect(
      plane(tester).selected,
      const ZPlaneRoot(ZPlaneRootKind.pole, 1, 0.5, -0.5),
    );
    await drag.moveTo(planeAt(tester, 0.8, -0.2));
    await tester.pump();
    await drag.moveTo(planeAt(tester, 0.8, -0.02));
    await tester.pump();
    await drag.up();
    await tester.pumpAndSettle();

    expect(sent(), ['pole 1 0.8 -0.2', 'pole 1 0.8 0']);
    expect(plane(tester).selected, isNull);
  });

  testWidgets('a drag on a zero moves the zero', (tester) async {
    final node = addNode();
    await pumpBody(tester, node);
    seed('1 0 $section');
    await tester.pump();
    gateway.calls.clear();

    final drag = await tester.startGesture(planeAt(tester, 0, 1));
    await drag.moveTo(planeAt(tester, -0.6, 0.6));
    await drag.up();
    await tester.pump();
    expect(sent(), ['zero 0 -0.6 0.6']);
  });

  testWidgets('the stability check sends pconstrain', (tester) async {
    final node = addNode();
    await pumpBody(tester, node);
    seed('1 0 $section');
    await tester.pump();
    gateway.calls.clear();

    await tester.tap(find.byKey(PatchZPlaneBar.constrainKey));
    await tester.pump();
    expect(sent(), ['pconstrain 1']);

    seed('1 1 $section');
    await tester.pump();
    gateway.calls.clear();
    await tester.tap(find.byKey(PatchZPlaneBar.constrainKey));
    await tester.pump();
    expect(sent(), ['pconstrain 0']);
  });

  testWidgets('follows sections driven over a cable, but not mid-drag', (
    tester,
  ) async {
    final node = addNode();
    await pumpBody(tester, node);
    seed('1 0 $section');
    await tester.pump();

    final drag = await tester.startGesture(planeAt(tester, 0.5, 0.5));
    await tester.pump();
    seed('1 0 1 0 0 0 0 0 0 0 0 0.1 0 0.1 0');
    await tester.pump();
    expect(plane(tester).state!.roots[2].real, 0.5, reason: 'held');
    await drag.up();
    await tester.pump();
    expect(plane(tester).state!.roots[2].real, 0.1, reason: 'read on release');
  });
}
