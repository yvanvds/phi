import 'dart:typed_data';

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phi/design/widgets/patcher/patch_keyboard.dart';
import 'package:phi/domain/patcher/display/patch_grid_meter_reading.dart';
import 'package:phi/domain/patcher/display/patch_meter_reading.dart';
import 'package:phi/domain/patcher/display/patch_scope_trace.dart';
import 'package:phi/domain/patcher/display/patch_spectrum_frame.dart';
import 'package:phi/domain/patcher/patch_gui_property.dart';
import 'package:phi/domain/patcher/patch_node.dart';
import 'package:phi/engine/state/node_type_registry.dart';
import 'package:phi/engine/state/patcher_controller.dart';
import 'package:phi/surfaces/patcher/nodes/kslider_node_body.dart';
import 'package:phi/surfaces/patcher/patcher_node_types.dart';
import 'package:phi/surfaces/patcher/patcher_node_view.dart';
import 'package:yse/yse.dart';

import '../../../engine/test_doubles/fake_patcher_gateway.dart';

/// What a screen reader hears of the nodes with a value to drag, and what it can do
/// with them (issues #753 and #754). And that a display says nothing (issue #750).
void main() {
  late FakePatcherGateway gateway;
  late PatcherController controller;

  setUp(() {
    registerBuiltInPatcherNodes();
    gateway = FakePatcherGateway();
    controller = PatcherController(gateway);
  });

  tearDown(() => controller.dispose());

  PatchNode addNode(String type, {String args = ''}) {
    final registered = NodeTypeRegistry.instance.find(type)!;
    return controller.addNode(
      desc: NodeDescriptor(
        type: type,
        defaultSize: registered.defaultSize,
        sizeForArgs: registered.sizeForArgs,
        defaultArgs: args,
        inputs: registered.inputs,
        outputs: registered.outputs,
        buildBody: registered.buildBody,
        readsGuiValue: registered.readsGuiValue,
        guiValueRead: registered.guiValueRead,
        displayRead: registered.displayRead,
      ),
      position: Offset.zero,
    );
  }

  int handle() => gateway.nodes.keys.single;

  Future<void> pumpNode(
    WidgetTester tester,
    PatchNode node, {
    bool live = true,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox.fromSize(
              size: node.size,
              child: PatcherNodeView(
                node: node,
                controller: controller,
                bodyLive: live,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    gateway.calls.clear();
  }

  /// What was sent to the object since the node was pumped.
  List<String> sent() => [
    for (final call in gateway.calls)
      if (call.startsWith('send')) call,
  ];

  Matcher sliderAt(String label, String value) => isSemantics(
    label: label,
    value: value,
    isSlider: true,
    hasIncreaseAction: true,
    hasDecreaseAction: true,
    hasTapAction: false,
    hasScrollUpAction: false,
    hasScrollDownAction: false,
    hasScrollLeftAction: false,
    hasScrollRightAction: false,
  );

  SemanticsNode found(WidgetTester tester, String label) =>
      find.semantics.byLabel(label).evaluate().single;

  Future<void> step(WidgetTester tester, String label, {bool up = true}) async {
    final node = find.semantics.byLabel(label);
    up ? tester.semantics.increase(node) : tester.semantics.decrease(node);
    await tester.pump();
  }

  const positioned = [
    Obj.dGain,
    Obj.gDial,
    Obj.gNslider,
    Obj.gKslider,
    Obj.gMultislider,
    Obj.gRslider,
    Obj.gXyslider,
    Obj.gMatrixctrl,
    Obj.dPlaylist,
    Obj.gIncdec,
  ];

  /// Moves the object's value as a cable does.
  void drive(String type, int to) {
    final id = controller.instanceId;
    switch (type) {
      case Obj.dGain:
        gateway.nodes[handle()]!.guiValue = '$to 158';
      case Obj.gDial:
        gateway.nodes[handle()]!.guiValue = '${to / 100}';
      case Obj.gNslider || Obj.gIncdec:
        gateway.sendInt(id, handle(), 0, to);
      case Obj.gKslider:
        gateway.sendList(id, handle(), 0, '$to 90');
      case Obj.gMultislider || Obj.gMatrixctrl:
        gateway.setGuiValueAt(id, handle(), 0, '${to / 100}');
      case Obj.gRslider || Obj.gXyslider:
        gateway.sendList(id, handle(), 0, '$to 100');
    }
  }

  /// Lets a display object show something else, as a signal does.
  void show(String type) {
    final id = controller.instanceId;
    final values = Float32List.fromList([0.1, 0.2, 0.3]);
    final state = switch (type) {
      Obj.dMeter => const PatchMeterReading(
        level: 0.4,
        heldPeak: 0.5,
        clip: false,
      ),
      Obj.dLevelmeter => const PatchMeterReading(
        level: -9,
        heldPeak: -3,
        clip: false,
      ),
      Obj.dGridmeter => PatchGridMeterReading(
        levels: Float32List.fromList([0.4]),
        muted: const [false],
      ),
      Obj.dScope => PatchScopeTrace(
        xy: false,
        traceNumber: 9,
        first: values,
        second: values,
      ),
      Obj.dSpectroscope => PatchSpectrumFrame(
        phase: false,
        fftSize: 4,
        frameNumber: 9,
        sampleRate: 48000,
        bins: values,
      ),
      _ => null,
    };
    state == null
        ? gateway.sendFloat(id, handle(), 0, 0.5)
        : gateway.setDisplayState(id, handle(), state);
  }

  for (final type in positioned) {
    testWidgets('$type offers no gesture that needs a position', (
      tester,
    ) async {
      await pumpNode(tester, addNode(type));

      final offered = <SemanticsAction>{};
      bool visit(SemanticsNode node) {
        for (final action in SemanticsAction.values) {
          if (node.getSemanticsData().hasAction(action)) offered.add(action);
        }
        node.visitChildren(visit);
        return true;
      }

      visit(tester.getSemantics(find.byType(PatcherNodeView)));
      expect(
        offered.difference({
          SemanticsAction.increase,
          SemanticsAction.decrease,
        }),
        isEmpty,
      );
    });
  }

  testWidgets('a gain fader moves in steps of 5 %', (tester) async {
    final node = addNode(Obj.dGain);
    drive(Obj.dGain, 128);
    await pumpNode(tester, node);
    expect(found(tester, 'gain'), sliderAt('gain', '128 of 157'));

    await step(tester, 'gain');
    expect(sent(), ['sendInt:${handle()}:0:136']);
    expect(found(tester, 'gain'), sliderAt('gain', '136 of 157'));

    await step(tester, 'gain', up: false);
    expect(sent().last, 'sendInt:${handle()}:0:128');
  });

  testWidgets(
    'a gain fader stops at the ends, and has at least one position to '
    'move',
    (tester) async {
      final node = addNode(Obj.dGain, args: '10 3');
      gateway.nodes[handle()]!.guiValue = '1 3';
      await pumpNode(tester, node);
      await step(tester, 'gain');
      await step(tester, 'gain');
      expect(sent(), ['sendInt:${handle()}:0:2']);
    },
  );

  testWidgets('a dial says what it sends and turns in steps', (tester) async {
    await pumpNode(tester, addNode(Obj.gDial, args: '0 200'));
    expect(found(tester, 'dial'), sliderAt('dial', '0'));

    await step(tester, 'dial');
    expect(sent(), ['sendFloat:${handle()}:0:0.050']);
    expect(found(tester, 'dial'), sliderAt('dial', '10'));

    await step(tester, 'dial', up: false);
    await step(tester, 'dial', up: false);
    expect(sent(), hasLength(2), reason: 'it was at the end');
    expect(found(tester, 'dial'), sliderAt('dial', '0'));
  });

  testWidgets('a step of a dial always changes the readout', (tester) async {
    await pumpNode(tester, addNode(Obj.gDial, args: '0 4 1 1'));
    await step(tester, 'dial');
    expect(found(tester, 'dial'), sliderAt('dial', '1'));
    await step(tester, 'dial');
    expect(found(tester, 'dial'), sliderAt('dial', '2'));
    expect(sent(), hasLength(2));
  });

  testWidgets('a dial still follows the patch after a step', (tester) async {
    await pumpNode(tester, addNode(Obj.gDial));
    await step(tester, 'dial');
    drive(Obj.gDial, 80);
    controller.refreshGuiValues();
    await tester.pump();
    expect(found(tester, 'dial'), sliderAt('dial', '0.8'));
  });

  testWidgets('a stepper goes up and down by its own step (issue #754)', (
    tester,
  ) async {
    await pumpNode(tester, addNode(Obj.gIncdec, args: '5 -5 20 0'));
    expect(found(tester, 'stepper'), sliderAt('stepper', '0'));
    expect(found(tester, 'stepper').increasedValue, '5');
    expect(found(tester, 'stepper').decreasedValue, '-5');

    final send = 'sendMessage:${handle()}:0:';
    await step(tester, 'stepper');
    expect(sent(), ['${send}inc']);
    expect(found(tester, 'stepper'), sliderAt('stepper', '5'));

    await step(tester, 'stepper', up: false);
    await step(tester, 'stepper', up: false);
    expect(sent().skip(1), ['${send}dec', '${send}dec']);
    expect(found(tester, 'stepper'), sliderAt('stepper', '-5'));
  });

  testWidgets('a stepper leaves the step to its object, which may have another '
      'one by now (issue #754)', (tester) async {
    await pumpNode(tester, addNode(Obj.gIncdec, args: '0'));
    expect(found(tester, 'stepper').increasedValue, '0');

    // A cable into the step inlet: the arguments still say 0.
    gateway.sendInt(controller.instanceId, handle(), 2, 3);
    await step(tester, 'stepper');
    expect(found(tester, 'stepper'), sliderAt('stepper', '3'));
    await step(tester, 'stepper', up: false);
    expect(found(tester, 'stepper'), sliderAt('stepper', '0'));
  });

  testWidgets('a staff names its note and moves it by semitones', (
    tester,
  ) async {
    final node = addNode(Obj.gNslider, args: '55 61 -1');
    drive(Obj.gNslider, 60);
    await pumpNode(tester, node);
    expect(found(tester, 'staff'), sliderAt('staff', 'C 4'));

    await step(tester, 'staff');
    expect(sent(), ['sendInt:${handle()}:0:61']);
    expect(found(tester, 'staff'), sliderAt('staff', 'D flat 4'));

    await step(tester, 'staff');
    expect(sent(), hasLength(1), reason: 'the top of its range');

    gateway.sendList(controller.instanceId, handle(), 0, '61 1');
    controller.refreshGuiValues();
    await tester.pump();
    expect(found(tester, 'staff'), sliderAt('staff', 'C sharp 4'));
  });

  testWidgets('a keyboard plays the next key for a moment', (tester) async {
    await pumpNode(tester, addNode(Obj.gKslider));
    expect(found(tester, 'keyboard'), sliderAt('keyboard', 'C 4'));

    final send = 'sendList:${handle()}:0:set';
    await step(tester, 'keyboard');
    expect(sent(), ['$send 61 100']);
    expect(found(tester, 'keyboard'), sliderAt('keyboard', 'C sharp 4'));

    // The next step releases the key before it plays another.
    await step(tester, 'keyboard');
    expect(sent().skip(1), ['$send 61 0', '$send 62 100']);
    await tester.pump(KsliderNodeBody.stepHold);
    expect(sent().skip(3), ['$send 62 0']);
    await tester.pump(KsliderNodeBody.stepHold);
    expect(sent(), hasLength(4));
  });

  testWidgets('a keyboard steps from the key pressed last, at its fixed '
      'velocity, inside its range', (tester) async {
    final node = addNode(Obj.gKslider);
    for (final (property, value) in [
      (PatchGuiProperty.keyLow, '60'),
      (PatchGuiProperty.keyHigh, '72'),
      (PatchGuiProperty.keyVelocity, '77'),
    ]) {
      controller.setGuiPropertyPrimitive(node.id, property, value);
    }
    await pumpNode(tester, node);

    final keys = tester.getRect(find.byType(PatchKeyboard));
    await tester.tapAt(keys.bottomRight - const Offset(3, 3));
    await tester.pump();
    expect(found(tester, 'keyboard'), sliderAt('keyboard', 'C 5'));
    gateway.calls.clear();

    await step(tester, 'keyboard');
    expect(sent(), isEmpty, reason: 'the last key');
    await step(tester, 'keyboard', up: false);
    expect(sent(), ['sendList:${handle()}:0:set 71 77']);
    await tester.pump(KsliderNodeBody.stepHold);
  });

  testWidgets('a keyboard that goes away releases the key of a step', (
    tester,
  ) async {
    await pumpNode(tester, addNode(Obj.gKslider));
    await step(tester, 'keyboard');
    await tester.pumpWidget(const SizedBox());
    expect(sent().last, 'sendList:${handle()}:0:set 61 0');
  });

  testWidgets('a press takes over the key of a step', (tester) async {
    await pumpNode(tester, addNode(Obj.gKslider));
    await step(tester, 'keyboard');
    final keys = tester.getRect(find.byType(PatchKeyboard));
    final press = await tester.startGesture(
      keys.bottomLeft + const Offset(3, -3),
    );
    gateway.calls.clear();
    await tester.pump(KsliderNodeBody.stepHold * 2);
    expect(sent(), isEmpty, reason: 'the pointer still holds its key');
    await press.up();
    expect(sent(), ['sendList:${handle()}:0:set 48 0']);
  });

  testWidgets('in edit mode a dial is heard but does not turn', (tester) async {
    await pumpNode(tester, addNode(Obj.gDial), live: false);
    expect(
      found(tester, 'dial'),
      isSemantics(
        label: 'dial',
        value: '0',
        hasIncreaseAction: false,
        hasDecreaseAction: false,
      ),
    );
  });

  /// The parts of the node that wait for an update of the semantics tree.
  Set<String> marked(WidgetTester tester) {
    final found = <String>{};
    void visit(RenderObject object) {
      if (object.debugNeedsSemanticsUpdate) {
        found.add('${object.debugCreator ?? object}');
      }
      object.visitChildrenForSemantics(visit);
    }

    visit(tester.renderObject(find.byType(PatcherNodeView)));
    return found;
  }

  Future<Set<String>> markedBy(WidgetTester tester, VoidCallback change) async {
    change();
    controller.refreshGuiValues();
    await tester.pump(null, EnginePhase.paint);
    final found = marked(tester);
    tester.binding.scheduleFrame();
    await tester.pump();
    return found;
  }

  for (final (type, from, to) in [
    (Obj.gKslider, 60, 64),
    (Obj.gMultislider, 20, 40),
    (Obj.gRslider, 20, 40),
    (Obj.gXyslider, 20, 40),
    (Obj.gMatrixctrl, 20, 40),
  ]) {
    testWidgets('$type moves without an update of the semantics tree', (
      tester,
    ) async {
      final node = addNode(type);
      drive(type, from);
      await pumpNode(tester, node);
      final before = node.guiRevision;
      expect(await markedBy(tester, () => drive(type, to)), isEmpty);
      expect(node.guiRevision, greaterThan(before), reason: 'it did move');
    });
  }

  for (final type in [
    Obj.dMeter,
    Obj.dLevelmeter,
    Obj.dGridmeter,
    Obj.dScope,
    Obj.dSpectroscope,
    Obj.dPlot,
    Obj.dWaveform,
  ]) {
    testWidgets('$type shows a signal without an update of the semantics tree '
        '(issue #750)', (tester) async {
      final node = addNode(type);
      await pumpNode(tester, node);
      final before = node.guiRevision;
      expect(await markedBy(tester, () => show(type)), isEmpty);
      expect(node.guiRevision, greaterThan(before), reason: 'it did move');
    });
  }

  for (final (type, from, same, other) in [
    // 1 of 0-4, twice, and then 4.
    (Obj.gDial, 26, 27, 90),
    (Obj.dGain, 20, 20, 90),
    (Obj.gNslider, 60, 60, 64),
    (Obj.gIncdec, 5, 5, 7),
  ]) {
    testWidgets('$type updates the semantics tree only when it says something '
        'else', (tester) async {
      final node = addNode(type, args: type == Obj.gDial ? '0 4 1 1' : '');
      drive(type, from);
      await pumpNode(tester, node);
      var updates = 0;
      void onUpdate() => updates++;
      final owner = tester.binding.renderViews.single.owner!.semanticsOwner!
        ..addListener(onUpdate);

      expect(await markedBy(tester, () => drive(type, same)), isEmpty);
      expect(updates, 0);
      expect(await markedBy(tester, () => drive(type, other)), isEmpty);
      expect(updates, 1);
      owner.removeListener(onUpdate);
    });
  }
}
