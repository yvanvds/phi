import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phi/design/widgets/patcher/patch_audio_switch.dart';
import 'package:phi/design/widgets/patcher/patch_canvas_constants.dart';
import 'package:phi/domain/patcher/patch_node.dart';
import 'package:phi/domain/patcher/patch_port_kind.dart';
import 'package:phi/engine/bridge/patcher_node_snapshot.dart';
import 'package:phi/engine/state/gui_value_read.dart';
import 'package:phi/engine/state/node_type_registry.dart';
import 'package:phi/engine/state/patcher_controller.dart';
import 'package:phi/surfaces/patcher/nodes/audio_switch_node_body.dart';
import 'package:phi/surfaces/patcher/patcher_node_types.dart';
import 'package:yse/yse.dart';

import '../../../engine/test_doubles/fake_patcher_gateway.dart';

/// Widget tests for the `~ezdac` / `~ezadc` audio switch button (issue #624):
/// it shows the patch's audio switch, a click sends the opposite as a number
/// to inlet 0, and it follows the switch when it is turned from elsewhere in
/// the patch.
void main() {
  late FakePatcherGateway gateway;
  late PatcherController controller;

  setUp(() {
    registerBuiltInPatcherNodes();
    gateway = FakePatcherGateway();
    controller = PatcherController(gateway);
  });

  tearDown(() => controller.dispose());

  PatchNode addNode(String type, {Offset at = Offset.zero}) {
    final registered = NodeTypeRegistry.instance.find(type);
    return controller.addNode(
      desc:
          registered ??
          NodeDescriptor(
            type: type,
            defaultArgs: '',
            inputs: const [],
            outputs: const [],
          ),
      position: at,
    );
  }

  int handleOf(PatchNode node) =>
      gateway.nodes.entries.firstWhere((e) => e.value.type == node.type).key;

  Future<void> poll(WidgetTester tester) async {
    controller.refreshGuiValues();
    await tester.pump();
  }

  Widget bodyOf(PatchNode node) => SizedBox(
    width: node.size.width,
    height: node.size.height,
    child: Builder(
      builder: (context) => NodeTypeRegistry.instance
          .find(node.type)!
          .buildBody!(context, node, controller),
    ),
  );

  Future<void> pumpBodies(WidgetTester tester, List<PatchNode> nodes) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [for (final n in nodes) bodyOf(n)],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  PatchAudioSwitch button(WidgetTester tester, PatchNode node) =>
      tester.widget<PatchAudioSwitch>(
        find.descendant(
          of: find.byWidgetPredicate(
            (w) => w is AudioSwitchNodeBody && identical(w.node, node),
          ),
          matching: find.byType(PatchAudioSwitch),
        ),
      );

  test('both register as whole-value buttons, not object boxes', () {
    for (final type in [Obj.dEzdac, Obj.dEzadc]) {
      final d = NodeTypeRegistry.instance.find(type)!;
      expect(d.isObjectBox, isFalse, reason: type);
      expect(d.readsGuiValue, isTrue, reason: type);
      expect(d.guiValueRead, GuiValueRead.whole, reason: type);
    }
  });

  testWidgets('~ezdac is a speaker and ~ezadc a microphone, both on at first', (
    tester,
  ) async {
    final dac = addNode(Obj.dEzdac);
    final adc = addNode(Obj.dEzadc, at: const Offset(100, 0));
    await pumpBodies(tester, [dac, adc]);

    expect(button(tester, dac).input, isFalse);
    expect(button(tester, adc).input, isTrue);
    expect(button(tester, dac).on, isTrue, reason: 'a patch starts on');
    expect(button(tester, adc).on, isTrue);
  });

  testWidgets('a click sends the opposite as an int to inlet 0', (
    tester,
  ) async {
    final dac = addNode(Obj.dEzdac);
    await pumpBodies(tester, [dac]);
    final h = handleOf(dac);

    await tester.tap(find.byType(PatchAudioSwitch));
    await tester.pump();
    expect(gateway.calls.where((c) => c.startsWith('send')), [
      'sendInt:$h:0:0',
    ]);
    expect(button(tester, dac).on, isFalse);
    await poll(tester);
    expect(button(tester, dac).on, isFalse, reason: 'the engine agrees');

    await tester.tap(find.byType(PatchAudioSwitch));
    await poll(tester);
    expect(gateway.calls.last, 'sendInt:$h:0:1');
    expect(button(tester, dac).on, isTrue);
  });

  testWidgets('the engine overrules a click it did not take', (tester) async {
    final dac = addNode(Obj.dEzdac);
    await pumpBodies(tester, [dac]);
    await tester.tap(find.byType(PatchAudioSwitch));
    await tester.pump();
    expect(button(tester, dac).on, isFalse, reason: 'the optimistic flip');
    // The object still reports `on` when it is next read.
    gateway.nodes[handleOf(dac)]!.guiValue = 'on';
    await poll(tester);
    expect(button(tester, dac).on, isTrue);
  });

  testWidgets('it follows a stop or start sent to any ~dac in the patch, and '
      'a click on the other button', (tester) async {
    final dac = addNode(Obj.dEzdac);
    final adc = addNode(Obj.dEzadc, at: const Offset(100, 0));
    final plain = addNode(Obj.dDac, at: const Offset(200, 0));
    await pumpBodies(tester, [dac, adc]);

    gateway.sendMessage(controller.instanceId, handleOf(plain), 1, 'stop');
    await poll(tester);
    expect(button(tester, dac).on, isFalse);
    expect(button(tester, adc).on, isFalse);

    gateway.sendMessage(controller.instanceId, handleOf(plain), 0, 'start');
    await poll(tester);
    expect(button(tester, dac).on, isTrue);
    expect(button(tester, adc).on, isTrue);

    await tester.tap(
      find.descendant(
        of: find.byWidgetPredicate(
          (w) => w is AudioSwitchNodeBody && identical(w.node, adc),
        ),
        matching: find.byType(PatchAudioSwitch),
      ),
    );
    await poll(tester);
    expect(button(tester, adc).on, isFalse);
    expect(button(tester, dac).on, isFalse, reason: 'one switch per patch');
  });

  test('the button seats two channels, and widens for more', () {
    final stereo = addNode(Obj.dEzdac);
    expect(stereo.size.width, PatchCanvasConstants.minWidthForPorts(2));
    gateway.topologyOverrides[Obj.dEzdac] = const PatcherNodeSnapshot(
      inputs: 4,
      outputs: 0,
      inputKinds: [
        PatchPortKind.audio,
        PatchPortKind.audio,
        PatchPortKind.audio,
        PatchPortKind.audio,
      ],
      outputKinds: [],
    );
    final quad = addNode(Obj.dEzdac, at: const Offset(100, 0));
    expect(quad.size.width, PatchCanvasConstants.minWidthForPorts(4));
    expect(quad.size.height, stereo.size.height);
  });
}
