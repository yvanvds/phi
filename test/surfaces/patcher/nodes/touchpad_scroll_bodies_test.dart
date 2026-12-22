import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phi/design/widgets/patcher/patch_playlist.dart';
import 'package:phi/engine/state/node_type_registry.dart';
import 'package:phi/engine/state/patcher_controller.dart';
import 'package:phi/surfaces/patcher/patcher_node_types.dart';
import 'package:yse/yse.dart';

import '../../../design/test_support/touchpad_scroll.dart';
import '../../../engine/test_doubles/fake_patcher_gateway.dart';

/// Two fingers on a touchpad scroll (issue #733): over the body of a patcher
/// object they send it nothing, and what is around the body scrolls.
void main() {
  late FakePatcherGateway gateway;
  late PatcherController controller;
  late ScrollController around;

  setUp(() {
    registerBuiltInPatcherNodes();
    gateway = FakePatcherGateway();
    controller = PatcherController(gateway);
    around = ScrollController();
  });

  tearDown(() {
    around.dispose();
    controller.dispose();
  });

  /// Lays a [type] with [guiValue], scrolls over [at] in its body, or over the
  /// centre, and returns what the engine was sent. Without [inList] nothing around
  /// the body takes the scroll, as on the canvas.
  Future<List<String>> scrolledOver(
    WidgetTester tester,
    String type, {
    String? guiValue,
    Offset Function(Size size)? at,
    bool inList = true,
  }) async {
    final registered = NodeTypeRegistry.instance.find(type)!;
    final node = controller.addNode(desc: registered, position: Offset.zero);
    if (guiValue != null) gateway.nodes.values.single.guiValue = guiValue;
    controller.refreshGuiValues();
    const key = Key('body');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            controller: around,
            physics: inList ? null : const NeverScrollableScrollPhysics(),
            children: [
              Center(
                child: SizedBox(
                  key: key,
                  width: node.size.width,
                  height: node.size.height,
                  child: Builder(
                    builder: (context) =>
                        registered.buildBody!(context, node, controller),
                  ),
                ),
              ),
              const SizedBox(height: 2000),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    gateway.calls.clear();
    final body = tester.getRect(find.byKey(key));
    await touchpadScroll(
      tester,
      at == null ? body.center : body.topLeft + at(body.size),
      const Offset(40, -150),
    );
    return [
      for (final call in gateway.calls)
        if (call.startsWith('send') || call.startsWith('set')) call,
    ];
  }

  for (final type in [
    Obj.gSlider,
    Obj.gDial,
    Obj.gNslider,
    Obj.gKslider,
    Obj.gRslider,
    Obj.gXyslider,
    Obj.gMultislider,
    Obj.gMatrixctrl,
    Obj.dGain,
  ]) {
    testWidgets(type, (tester) async {
      expect(await scrolledOver(tester, type), isEmpty);
      expect(around.offset, greaterThan(50));
    });
  }

  for (final (part, at) in [
    ('clip', (Size size) => PatchPlaylist.clipPoint(0, size.width, at: 0.3)),
    ('grip', (Size size) => PatchPlaylist.gripPoint(1)),
  ]) {
    testWidgets('${Obj.dPlaylist}, over a $part', (tester) async {
      final sent = await scrolledOver(
        tester,
        Obj.dPlaylist,
        guiValue: '1 2 0 0 0 a.wav 1000. 0. 1000. b.wav 1000. 0. 1000.',
        at: at,
        inList: false,
      );
      expect(sent, isEmpty);
    });
  }
}
