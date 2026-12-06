import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phi/design/widgets/patcher/patch_gain_fader.dart';
import 'package:phi/domain/patcher/patch_node.dart';
import 'package:phi/domain/patcher/patch_port_kind.dart';
import 'package:phi/engine/state/gui_value_read.dart';
import 'package:phi/engine/state/node_type_registry.dart';
import 'package:phi/engine/state/patcher_controller.dart';
import 'package:phi/surfaces/patcher/nodes/gain_node_body.dart';
import 'package:phi/surfaces/patcher/patcher_node_types.dart';
import 'package:yse/yse.dart';

import '../../../engine/test_doubles/fake_patcher_gateway.dart';

/// Widget tests for the `~gain` fader body (issue #598): it draws the
/// position its GUI value reports, a drag sends whole positions to the left
/// inlet as Max's mouse does, and it follows positions arriving over cables
/// except while the pointer holds it.
void main() {
  late FakePatcherGateway gateway;
  late PatcherController controller;

  setUp(() {
    registerBuiltInPatcherNodes();
    gateway = FakePatcherGateway();
    controller = PatcherController(gateway);
  });

  tearDown(() => controller.dispose());

  PatchNode addNode({String args = ''}) {
    final registered = NodeTypeRegistry.instance.find(Obj.dGain)!;
    return controller.addNode(
      desc: NodeDescriptor(
        type: Obj.dGain,
        defaultSize: registered.defaultSize,
        defaultArgs: args,
        inputs: registered.inputs,
        outputs: registered.outputs,
        buildBody: registered.buildBody,
        readsGuiValue: registered.readsGuiValue,
        guiValueRead: registered.guiValueRead,
      ),
      position: Offset.zero,
    );
  }

  int handle() => gateway.nodes.keys.single;

  /// Land [value] on the object the way a cable would — Dart is told nothing.
  void driveFromEngine(String value) =>
      gateway.nodes.values.single.guiValue = value;

  Future<void> poll(WidgetTester tester) async {
    controller.refreshGuiValues();
    await tester.pump();
  }

  List<int> positionsSent() => [
    for (final c in gateway.calls)
      if (c.startsWith('sendInt:${handle()}:0:'))
        int.parse(c.substring('sendInt:${handle()}:0:'.length)),
  ];

  PatchGainFader fader(WidgetTester tester) =>
      tester.widget<PatchGainFader>(find.byType(PatchGainFader));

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

  /// The global point [fraction] of the way up the fader's throw.
  Offset pointAt(WidgetTester tester, double fraction) {
    final rect = tester.getRect(find.byType(PatchGainFader));
    return Offset(
      rect.center.dx,
      rect.top + PatchGainFader.yOf(fraction, rect.height),
    );
  }

  test('registers as a whole-value fader with signal ports kept', () {
    final d = NodeTypeRegistry.instance.find(Obj.dGain)!;
    expect(d.isObjectBox, isFalse);
    expect(d.readsGuiValue, isTrue);
    expect(d.guiValueRead, GuiValueRead.whole);
    expect(d.inputs.first.kind, PatchPortKind.audio);
    expect(d.outputs.first.kind, PatchPortKind.audio);
    expect(d.outputs[1].kind, PatchPortKind.control);
    expect(d.defaultSize!.height, greaterThan(d.defaultSize!.width));
  });

  testWidgets('draws the reported position and the unity mark at 128', (
    tester,
  ) async {
    final node = addNode();
    driveFromEngine('128 158');
    await pumpBody(tester, node);

    expect(find.byType(GainNodeBody), findsOneWidget);
    expect(fader(tester).position, closeTo(128 / 157, 1e-9));
    expect(fader(tester).unity, closeTo(128 / 157, 1e-9));
  });

  testWidgets('a fresh fader stands at 0, silence', (tester) async {
    final node = addNode();
    await pumpBody(tester, node);
    expect(fader(tester).position, 0);
  });

  testWidgets('the unity mark follows the taper and the live size', (
    tester,
  ) async {
    final node = addNode(args: '10 100');
    await pumpBody(tester, node);
    expect(fader(tester).unity, closeTo(70 / 99, 1e-9));

    // `size 20` puts unity below the bottom: no mark.
    driveFromEngine('5 20');
    await poll(tester);
    expect(fader(tester).position, closeTo(5 / 19, 1e-9));
    expect(fader(tester).unity, isNull);
  });

  testWidgets('a drag sends whole positions to the left inlet, once each', (
    tester,
  ) async {
    final node = addNode();
    await pumpBody(tester, node);

    final gesture = await tester.startGesture(pointAt(tester, 0.5));
    await tester.pump();
    await gesture.moveTo(pointAt(tester, 128 / 157));
    await tester.pump();
    await gesture.moveTo(pointAt(tester, 1));
    await tester.pump();
    await gesture.moveTo(pointAt(tester, 1) - const Offset(0, 30));
    await tester.pump();
    await gesture.up();
    await tester.pump();

    final sent = positionsSent();
    expect(sent.first, closeTo(78, 1));
    expect(sent, contains(128));
    expect(sent.last, 157, reason: 'held to the top');
    expect(sent.toSet(), hasLength(sent.length), reason: 'a step once');
    // No float reaches the object: the position is an int, as Max sends.
    expect(gateway.calls.where((c) => c.startsWith('sendFloat')), isEmpty);
    // On release the object is asked again and agrees.
    expect(fader(tester).position, 1);
  });

  testWidgets('a tap jumps the fader to where it lands', (tester) async {
    final node = addNode();
    await pumpBody(tester, node);

    await tester.tapAt(pointAt(tester, 118 / 157));
    await tester.pump();

    expect(positionsSent(), [118]);
    expect(fader(tester).position, closeTo(118 / 157, 1e-9));
  });

  testWidgets('a cable-driven position moves it, but not mid-drag', (
    tester,
  ) async {
    final node = addNode();
    await pumpBody(tester, node);

    driveFromEngine('40 158');
    await poll(tester);
    expect(fader(tester).position, closeTo(40 / 157, 1e-9));

    final gesture = await tester.startGesture(pointAt(tester, 0.5));
    await tester.pump();
    await gesture.moveTo(pointAt(tester, 0.6));
    await tester.pump();
    final held = fader(tester).position;

    driveFromEngine('10 158');
    await poll(tester);
    expect(fader(tester).position, held, reason: 'the pointer has it');

    await gesture.up();
    await tester.pump();
    expect(
      fader(tester).position,
      closeTo(10 / 157, 1e-9),
      reason: 'the engine wins on release',
    );
  });
}
