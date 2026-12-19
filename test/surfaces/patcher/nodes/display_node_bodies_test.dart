import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phi/design/widgets/patcher/patch_grid_meter.dart';
import 'package:phi/design/widgets/patcher/patch_level_meter.dart';
import 'package:phi/design/widgets/patcher/patch_plot_graph.dart';
import 'package:phi/design/widgets/patcher/patch_scope_screen.dart';
import 'package:phi/design/widgets/patcher/patch_signal_number_box.dart';
import 'package:phi/design/widgets/patcher/patch_spectrum_graph.dart';
import 'package:phi/design/widgets/patcher/patch_waveform_display.dart';
import 'package:phi/domain/patcher/display/meter_scale.dart';
import 'package:phi/domain/patcher/display/patch_display_state.dart';
import 'package:phi/domain/patcher/display/patch_grid_meter_reading.dart';
import 'package:phi/domain/patcher/display/patch_meter_reading.dart';
import 'package:phi/domain/patcher/display/patch_plot_axis.dart';
import 'package:phi/domain/patcher/display/patch_plot_frame.dart';
import 'package:phi/domain/patcher/display/patch_plot_subplot.dart';
import 'package:phi/domain/patcher/display/patch_scope_trace.dart';
import 'package:phi/domain/patcher/display/patch_spectrum_frame.dart';
import 'package:phi/domain/patcher/display/patch_waveform_mode.dart';
import 'package:phi/domain/patcher/display/patch_waveform_view.dart';
import 'package:phi/domain/patcher/patch_node.dart';
import 'package:phi/engine/state/gui_value_read.dart';
import 'package:phi/engine/state/node_type_registry.dart';
import 'package:phi/engine/state/patcher_controller.dart';
import 'package:phi/surfaces/patcher/nodes/signal_number_node_body.dart';
import 'package:phi/surfaces/patcher/patcher_node_types.dart';
import 'package:yse/yse.dart';

import '../../../engine/test_doubles/fake_patcher_gateway.dart';
import '../test_support/drawn_plot_lines.dart';

/// Widget tests for the display-object bodies (issue #571): each draws what
/// its object's typed read reports, follows a new trace or frame through the
/// GUI poll, and — for the meters, the grid, the number box and the waveform
/// view — answers a run-mode press with the object's own message.
void main() {
  late FakePatcherGateway gateway;
  late PatcherController controller;

  const displayTypes = [
    Obj.dMeter,
    Obj.dLevelmeter,
    Obj.dGridmeter,
    Obj.dNumber,
    Obj.dScope,
    Obj.dSpectroscope,
    Obj.dPlot,
    Obj.dWaveform,
  ];

  setUp(() {
    registerBuiltInPatcherNodes();
    gateway = FakePatcherGateway();
    controller = PatcherController(gateway);
  });

  tearDown(() => controller.dispose());

  int inst() => controller.instanceId;

  PatchNode addNode(String type, {String args = ''}) {
    final r = NodeTypeRegistry.instance.find(type)!;
    return controller.addNode(
      desc: NodeDescriptor(
        type: type,
        defaultSize: r.defaultSize,
        sizeForArgs: r.sizeForArgs,
        defaultArgs: args,
        inputs: r.inputs,
        outputs: r.outputs,
        buildBody: r.buildBody,
        readsGuiValue: r.readsGuiValue,
        guiValueRead: r.guiValueRead,
        displayRead: r.displayRead,
      ),
      position: Offset.zero,
    );
  }

  int handleOf(String type) =>
      gateway.nodes.entries.firstWhere((e) => e.value.type == type).key;

  /// What reached [type]'s inlet 0 as messages.
  List<String> sent(String type) {
    final prefix = 'sendMessage:${handleOf(type)}:0:';
    return [
      for (final c in gateway.calls)
        if (c.startsWith(prefix)) c.substring(prefix.length),
    ];
  }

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

  /// Stand in for audio: [state] is what [type]'s object shows now, and the
  /// poll runs.
  Future<void> show(
    WidgetTester tester,
    String type,
    PatchDisplayState state,
  ) async {
    gateway.setDisplayState(inst(), handleOf(type), state);
    controller.refreshGuiValues();
    await tester.pump();
  }

  group('registration', () {
    test('every display object is a display body with its own read', () {
      for (final type in displayTypes) {
        final d = NodeTypeRegistry.instance.find(type)!;
        expect(d.isObjectBox, isFalse, reason: type);
        expect(d.readsGuiValue, isTrue, reason: type);
        expect(d.guiValueRead, GuiValueRead.display, reason: type);
        final handle = gateway.createObject(inst(), type);
        expect(
          d.displayRead!(gateway, inst(), handle),
          isNotNull,
          reason: '$type reads through its own reader',
        );
      }
    });

    test('a grid meter and a plot are as wide as their inlets need', () {
      final grid = NodeTypeRegistry.instance.find(Obj.dGridmeter)!;
      expect(grid.sizeForArgs!('').width, 32);
      expect(grid.sizeForArgs!('8').width, 8 * 26 - 26 + 32);
      final plot = NodeTypeRegistry.instance.find(Obj.dPlot)!;
      expect(plot.sizeForArgs!('64 1').width, 200);
      expect(plot.sizeForArgs!('64 16').width, 15 * 26 + 32);
    });
  });

  group('~meter and ~levelmeter', () {
    testWidgets('a meter draws its amplitudes on the peak scale', (
      tester,
    ) async {
      await pumpBody(tester, addNode(Obj.dMeter));
      var bar = tester.widget<PatchLevelMeter>(find.byType(PatchLevelMeter));
      expect(bar.level, 0);
      expect(bar.clip, isFalse);

      await show(
        tester,
        Obj.dMeter,
        const PatchMeterReading(level: 0.1, heldPeak: 1, clip: true),
      );
      bar = tester.widget<PatchLevelMeter>(find.byType(PatchLevelMeter));
      expect(bar.level, closeTo(MeterScale.peak.positionOfDb(-20), 1e-9));
      expect(bar.peak, 1);
      expect(bar.clip, isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a click clears the clip and the held peak', (tester) async {
      await pumpBody(tester, addNode(Obj.dMeter));
      await show(
        tester,
        Obj.dMeter,
        const PatchMeterReading(level: 0.5, heldPeak: 1, clip: true),
      );
      await tester.tap(find.byType(PatchLevelMeter));
      await tester.pump();
      expect(sent(Obj.dMeter), ['clear']);
      final bar = tester.widget<PatchLevelMeter>(find.byType(PatchLevelMeter));
      expect(bar.clip, isFalse);
      expect(bar.peak, bar.level);
    });

    testWidgets('a level meter reads dB, with headroom above its 0', (
      tester,
    ) async {
      await pumpBody(tester, addNode(Obj.dLevelmeter));
      var bar = tester.widget<PatchLevelMeter>(find.byType(PatchLevelMeter));
      expect(bar.level, 0, reason: '-200 dB is silence');
      expect(bar.zero, lessThan(1));

      await show(
        tester,
        Obj.dLevelmeter,
        const PatchMeterReading(level: 3, heldPeak: 3, clip: false),
      );
      bar = tester.widget<PatchLevelMeter>(find.byType(PatchLevelMeter));
      expect(bar.level, greaterThan(bar.zero));
    });
  });

  group('~gridmeter', () {
    testWidgets('a click on a cell mutes it, a second unmutes it', (
      tester,
    ) async {
      await pumpBody(tester, addNode(Obj.dGridmeter, args: '3'));
      final rect = tester.getRect(find.byType(PatchGridMeter));
      final second = rect.centerLeft + Offset(rect.width / 2, 0);

      await tester.tapAt(second);
      await tester.pump();
      expect(sent(Obj.dGridmeter), ['mute 2 1']);
      var grid = tester.widget<PatchGridMeter>(find.byType(PatchGridMeter));
      expect(grid.muted, [false, true, false]);

      await tester.tapAt(second);
      await tester.pump();
      expect(sent(Obj.dGridmeter).last, 'mute 2 0');
      grid = tester.widget<PatchGridMeter>(find.byType(PatchGridMeter));
      expect(grid.muted, [false, false, false]);
    });

    testWidgets('follows the levels and a solo from the graph', (tester) async {
      await pumpBody(tester, addNode(Obj.dGridmeter, args: '2'));
      await show(
        tester,
        Obj.dGridmeter,
        PatchGridMeterReading(
          levels: Float32List.fromList([0.5, 1.2]),
          muted: [false, false],
        ),
      );
      var grid = tester.widget<PatchGridMeter>(find.byType(PatchGridMeter));
      expect(grid.levels, [0.5, closeTo(1.2, 1e-6)]);

      gateway.sendMessage(inst(), handleOf(Obj.dGridmeter), 0, 'solo 1');
      controller.refreshGuiValues();
      await tester.pump();
      grid = tester.widget<PatchGridMeter>(find.byType(PatchGridMeter));
      expect(grid.muted, [false, true]);
    });
  });

  group('~number', () {
    test('formats a value as the box prints it', () {
      expect(SignalNumberNodeBody.format(0), '0');
      expect(SignalNumberNodeBody.format(0.25), '0.25');
      expect(SignalNumberNodeBody.format(-1.123456), '-1.1235');
      expect(SignalNumberNodeBody.format(440), '440');
    });

    testWidgets('a click switches between monitor and output mode', (
      tester,
    ) async {
      final number = addNode(Obj.dNumber);
      controller.setControlValue(number.id, inlet: 0, value: 0.5);
      await pumpBody(tester, number);
      var box = tester.widget<PatchSignalNumberBox>(
        find.byType(PatchSignalNumberBox),
      );
      expect(box.monitoring, isTrue);
      expect(box.text, '0');

      await tester.tap(find.byType(PatchSignalNumberBox));
      await tester.pump();
      expect(sent(Obj.dNumber), ['mode 1']);
      box = tester.widget(find.byType(PatchSignalNumberBox));
      expect(box.monitoring, isFalse);
      expect(box.text, '0.5', reason: 'the number it outputs');
      expect(find.textContaining(PatchSignalNumberBox.outputMark), findsOne);

      // In output mode the number takes a number: the mark switches back.
      await tester.tap(find.byKey(PatchSignalNumberBox.markKey));
      await tester.pump();
      expect(sent(Obj.dNumber).last, 'mode 2');
      box = tester.widget(find.byType(PatchSignalNumberBox));
      expect(box.monitoring, isTrue);
      expect(find.byType(TextField), findsNothing);
    });

    testWidgets('a box allowed one mode does not switch', (tester) async {
      await pumpBody(tester, addNode(Obj.dNumber, args: '0 100 2 2'));
      await tester.tap(find.byType(PatchSignalNumberBox));
      await tester.pump();
      expect(sent(Obj.dNumber), isEmpty);
    });

    group('in output mode (issue #578)', () {
      /// What reached the `~number`'s inlet 0 as floats.
      List<String> floats() {
        final prefix = 'sendFloat:${handleOf(Obj.dNumber)}:0:';
        return [
          for (final c in gateway.calls)
            if (c.startsWith(prefix)) c.substring(prefix.length),
        ];
      }

      String field(WidgetTester tester) =>
          tester.widget<TextField>(find.byType(TextField)).controller!.text;

      /// A `~number` switched to output mode, outputting [start].
      Future<PatchNode> outputting(WidgetTester tester, double start) async {
        final number = addNode(Obj.dNumber);
        controller
          ..sendControlMessage(number.id, inlet: 0, message: 'mode 1')
          ..setControlValue(number.id, inlet: 0, value: start);
        await pumpBody(tester, number);
        gateway.calls.clear();
        return number;
      }

      /// Press the number and drag it by [steps], with a mouse.
      Future<void> scrub(WidgetTester tester, List<double> steps) async {
        final g = await tester.startGesture(
          tester.getCenter(find.byType(TextField)),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump();
        for (final dy in steps) {
          await g.moveBy(Offset(0, dy));
          await tester.pump();
        }
        await g.up();
        await tester.pump();
      }

      testWidgets('typing a number and Enter sends it as a float', (
        tester,
      ) async {
        await outputting(tester, 0.5);
        expect(field(tester), '0.5');

        await tester.tap(find.byType(TextField));
        await tester.pump();
        expect(sent(Obj.dNumber), isEmpty, reason: 'the number is no switch');

        await tester.enterText(find.byType(TextField), '440');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pump();
        expect(floats(), ['440.000']);
        expect(field(tester), '440', reason: 'what the object reports');
        final box = tester.widget<PatchSignalNumberBox>(
          find.byType(PatchSignalNumberBox),
        );
        expect(box.monitoring, isFalse);
      });

      testWidgets('Escape and nonsense leave the number alone', (tester) async {
        await outputting(tester, 2);
        await tester.enterText(find.byType(TextField), '99');
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(field(tester), '2');

        await tester.enterText(find.byType(TextField), 'abc');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pump();
        expect(floats(), isEmpty);
        expect(field(tester), '2');
      });

      testWidgets('a drag up raises it, and Shift drags finer', (tester) async {
        await outputting(tester, 1);
        await scrub(tester, [-6, -20]);
        expect(floats().last, '21.000');
        expect(field(tester), '21');

        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await scrub(tester, [6, 50]);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        expect(field(tester), '20.5');
        expect(sent(Obj.dNumber), isEmpty, reason: 'a drag is no switch');
      });

      testWidgets('follows a number set from the graph', (tester) async {
        await outputting(tester, 1);
        gateway.sendMessage(inst(), handleOf(Obj.dNumber), 0, 'set 7.25');
        controller.refreshGuiValues();
        await tester.pump();
        expect(field(tester), '7.25');
      });

      testWidgets('a box allowed only output takes a number but no switch', (
        tester,
      ) async {
        await pumpBody(tester, addNode(Obj.dNumber, args: '0 100 2 1'));
        await tester.tap(find.byKey(PatchSignalNumberBox.markKey));
        await tester.pump();
        expect(sent(Obj.dNumber), isEmpty);

        await tester.enterText(find.byType(TextField), '3');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pump();
        expect(floats(), ['3.000']);
      });
    });
  });

  group('~scope, ~spectroscope and ~plot', () {
    testWidgets('a scope draws the newest trace', (tester) async {
      await pumpBody(tester, addNode(Obj.dScope));
      expect(
        tester.widget<PatchScopeScreen>(find.byType(PatchScopeScreen)).trace,
        isA<PatchScopeTrace>().having((t) => t.isEmpty, 'isEmpty', isTrue),
      );
      final trace = PatchScopeTrace(
        xy: true,
        traceNumber: 1,
        first: Float32List.fromList([-1, 0, 1]),
        second: Float32List.fromList([1, 0, -1]),
      );
      await show(tester, Obj.dScope, trace);
      expect(
        tester.widget<PatchScopeScreen>(find.byType(PatchScopeScreen)).trace,
        same(trace),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('a spectroscope draws the newest frame', (tester) async {
      await pumpBody(tester, addNode(Obj.dSpectroscope));
      final frame = PatchSpectrumFrame(
        phase: false,
        fftSize: 16,
        frameNumber: 1,
        sampleRate: 48000,
        bins: Float32List.fromList([for (var j = 0; j < 9; j++) j / 8]),
      );
      await show(tester, Obj.dSpectroscope, frame);
      expect(
        tester
            .widget<PatchSpectrumGraph>(find.byType(PatchSpectrumGraph))
            .frame,
        same(frame),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('a plot draws every subplot', (tester) async {
      await pumpBody(tester, addNode(Obj.dPlot, args: '4 2'));
      var graph = tester.widget<PatchPlotGraph>(find.byType(PatchPlotGraph));
      expect(graph.frame.subplots, hasLength(2));

      final frame = PatchPlotFrame(
        points: 3,
        frameNumber: 7,
        subplots: [
          PatchPlotSubplot(
            domain: const PatchPlotAxis(start: 0, end: 1, log: false),
            range: const PatchPlotAxis(start: 0.01, end: 10, log: true),
            xOrigin: 0,
            yOrigin: 1,
            decibels: false,
            values: Float32List.fromList([0, 0.5, 1]),
          ),
        ],
      );
      await show(tester, Obj.dPlot, frame);
      graph = tester.widget<PatchPlotGraph>(find.byType(PatchPlotGraph));
      expect(graph.frame, same(frame));
      expect(tester.takeException(), isNull);
    });

    testWidgets('a definefilter atodb subplot is drawn in the decibels the '
        'engine sends, silence off the bottom (#643)', (tester) async {
      await pumpBody(tester, addNode(Obj.dPlot, args: '4 1'));
      final plot = handleOf(Obj.dPlot);
      gateway
        ..sendMessage(inst(), plot, 0, '1 0.5 0 0.1')
        ..sendMessage(inst(), plot, 0, 'definefilter atodb')
        ..sendMessage(inst(), plot, 0, 'definerange -60 0');
      controller.refreshGuiValues();
      await tester.pump();
      final graph = find.byType(PatchPlotGraph);
      final s = tester.widget<PatchPlotGraph>(graph).frame.subplots.single;
      expect(s.decibels, isTrue);
      expect(s.values[3], closeTo(-20, 1e-3), reason: 'sent in dB');

      final drawn = drawnPlotLines(graph);
      final (w, h) = (drawn.size.width, drawn.size.height);
      final line = drawn.lines.single;
      final (first, last) = plotLineEnds(line);
      expect(first.dx, closeTo(0, 0.01));
      expect(first.dy, closeTo(0, 0.01), reason: '0 dB at the top of -60..0');
      expect(last.dx, closeTo(w, 0.01));
      expect(last.dy, closeTo(h / 3, 0.01), reason: '-20 dB a third down');
      expect(line.getBounds().top, closeTo(0, 0.01), reason: 'none above');
      expect(
        line.getBounds().bottom,
        closeTo(2 * h, 0.01),
        reason: 'silence drops off the bottom',
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('~waveform', () {
    testWidgets('a drag selects through the object\'s mouse', (tester) async {
      controller.addNode(
        desc: const NodeDescriptor(
          type: Obj.dBuffer,
          defaultArgs: 'drums 100',
          inputs: [],
          outputs: [],
        ),
        position: Offset.zero,
      );
      await pumpBody(tester, addNode(Obj.dWaveform, args: 'drums'));
      final rect = tester.getRect(find.byType(PatchWaveformDisplay));

      final gesture = await tester.startGesture(
        rect.centerLeft + Offset(rect.width * 0.25, 0),
      );
      await gesture.moveTo(rect.centerLeft + Offset(rect.width * 0.75, 0));
      await gesture.up();
      await tester.pump();

      final messages = sent(Obj.dWaveform);
      expect(messages.first, startsWith('mouse 0.25000 '));
      expect(messages.first, endsWith(' 1'));
      expect(messages.last, endsWith(' 0'));
      final view = tester
          .widget<PatchWaveformDisplay>(find.byType(PatchWaveformDisplay))
          .view;
      expect(view.selectionStart, closeTo(25, 0.5));
      expect(view.selectionEnd, closeTo(75, 0.5));
    });

    // The object maps the mouse's y through its vertical zoom and offset
    // itself (`amplitude = (y - voffset) / vzoom`), so the body sends where
    // the pointer is up the display, 1 at the top and -1 at the bottom,
    // whatever the view's zoom (issue #647).
    testWidgets('the mouse\'s y is the position up the display, not the '
        'zoomed amplitude', (tester) async {
      await pumpBody(tester, addNode(Obj.dWaveform, args: 'drums'));
      for (final (zoom, offset) in [(0.5, 0.0), (2.0, 0.3), (1.0, -0.4)]) {
        await show(
          tester,
          Obj.dWaveform,
          PatchWaveformView(
            changeNumber: 100 + (zoom * 10).round(),
            bufferId: 1,
            bufferVersion: 0,
            bufferWrites: 0,
            bufferLengthMs: 100,
            channel: 1,
            displayStart: 0,
            displayLength: 0,
            selectionStart: 0,
            selectionEnd: 0,
            lineMs: -1,
            mode: PatchWaveformMode.draw,
            verticalZoom: zoom,
            verticalOffset: offset,
            minima: Float32List(4),
            maxima: Float32List(4),
          ),
        );
        gateway.calls.clear();
        final rect = tester.getRect(find.byType(PatchWaveformDisplay));
        Offset at(double across, double down) =>
            rect.topLeft + Offset(rect.width * across, rect.height * down);
        final stroke = await tester.startGesture(at(0.25, 0.1));
        await stroke.moveTo(at(0.5, 0.75));
        await stroke.up();
        await tester.pump();

        expect(sent(Obj.dWaveform), [
          'mouse 0.25000 0.80000 1',
          'mouse 0.50000 -0.50000 2',
          'mouse 0.50000 -0.50000 0',
        ], reason: 'vzoom $zoom, voffset $offset');
      }
    });

    testWidgets('a view in mode 0 takes no mouse', (tester) async {
      await pumpBody(tester, addNode(Obj.dWaveform, args: 'drums 1 0'));
      await tester.tap(find.byType(PatchWaveformDisplay));
      expect(sent(Obj.dWaveform), isEmpty);
    });
  });
}
