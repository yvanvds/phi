import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phi/app.dart';
import 'package:phi/design/widgets/patcher/patch_grid_meter.dart';
import 'package:phi/design/widgets/patcher/patch_level_meter.dart';
import 'package:phi/design/widgets/patcher/patch_plot_graph.dart';
import 'package:phi/design/widgets/patcher/patch_scope_screen.dart';
import 'package:phi/design/widgets/patcher/patch_signal_number_box.dart';
import 'package:phi/design/widgets/patcher/patch_spectrum_graph.dart';
import 'package:phi/design/widgets/patcher/patch_waveform_display.dart';
import 'package:phi/domain/patcher/display/patch_signal_number_reading.dart';
import 'package:phi/domain/patcher/display/patch_waveform_mode.dart';
import 'package:phi/domain/patcher/patch_node.dart';
import 'package:phi/domain/patcher/patch_port.dart';
import 'package:phi/domain/patcher/patch_port_id.dart';
import 'package:phi/domain/session/session_state.dart';
import 'package:phi/engine/bridge/real_patcher_gateway.dart';
import 'package:phi/engine/engine.dart';
import 'package:phi/engine/state/gui_value_read.dart';
import 'package:phi/engine/state/node_type_registry.dart';
import 'package:phi/shell/left_rail/rail_button.dart';
import 'package:phi/shell/left_rail/surface_id.dart';
import 'package:phi/surfaces/patcher/patch_canvas_mode.dart';
import 'package:phi/surfaces/patcher/patcher_canvas.dart';
import 'package:phi/surfaces/patcher/placement/patch_placement_bar.dart';
import 'package:yse/yse.dart';

import '../test/engine/test_doubles/fake_yse_gateway.dart';
import '../test/engine/test_support/wall_clock_wait.dart';

/// The display objects (issue #571) through the real [PhiApp] on the **real**
/// patcher engine: `~meter`, `~levelmeter`, `~gridmeter`, `~number`,
/// `~scope`, `~spectroscope`, `~plot` and `~waveform` render as their
/// displays, follow a sine through the gated GUI poll (yse 0.3.0's typed
/// reads), and answer run-mode presses with their own messages — and none of
/// that in edit mode.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Finder railFor(SurfaceId id) =>
      find.byWidgetPredicate((w) => w is RailButton && w.label == id.label);

  testWidgets('patcher: the display objects draw a live signal and answer '
      'run-mode presses', (tester) async {
    System.instance
      ..requestedSampleRate = 48000
      ..initOffline();
    addTearDown(System.instance.close);

    final gateway = RealPatcherGateway();
    final engine = PhiEngine(
      FakeYseGateway(),
      patcherGateway: gateway,
      telemetryInterval: const Duration(milliseconds: 20),
    );
    final session = SessionState();

    await tester.pumpWidget(PhiApp(engine: engine, session: session));
    await tester.pumpAndSettle();
    await tester.tap(railFor(SurfaceId.patcher));
    await tester.pumpAndSettle();

    final patcher = engine.patcher;
    final registry = NodeTypeRegistry.instance;

    /// [type] with [args], through its real registration when it has one —
    /// sized exactly as one typed into the object box.
    PatchNode add(String type, Offset at, {String args = ''}) {
      final d = registry.find(type);
      return patcher.addNode(
        desc: NodeDescriptor(
          type: type,
          defaultSize: d?.defaultSize,
          sizeForArgs: d?.sizeForArgs,
          defaultArgs: args,
          inputs: d?.inputs ?? const [],
          outputs: d?.outputs ?? const [],
          buildBody: d?.buildBody,
          readsGuiValue: d?.readsGuiValue ?? false,
          guiValueRead: d?.guiValueRead ?? GuiValueRead.whole,
          displayRead: d?.displayRead,
        ),
        position: at,
      );
    }

    void cable(PatchNode from, PatchNode to, {int inlet = 0}) {
      final ok = patcher.connect(
        PatchPortId(nodeId: from.id, side: PatchPortSide.output, index: 0),
        PatchPortId(nodeId: to.id, side: PatchPortSide.input, index: inlet),
      );
      expect(ok, isTrue, reason: '${from.type} → ${to.type}');
    }

    final cycle = add(Obj.dCycle, const Offset(40, 20), args: '1000');
    add(Obj.dDac, const Offset(40, 560));
    final meter = add(Obj.dMeter, const Offset(40, 100));
    final level = add(Obj.dLevelmeter, const Offset(100, 100), args: '0');
    final grid = add(Obj.dGridmeter, const Offset(160, 100), args: '2');
    final number = add(Obj.dNumber, const Offset(160, 180));
    final scope = add(Obj.dScope, const Offset(300, 100), args: '4 64');
    final spectrum = add(
      Obj.dSpectroscope,
      const Offset(500, 100),
      args: '20 0 1024',
    );
    final plot = add(Obj.dPlot, const Offset(300, 260), args: '64 1 0 30');
    add(Obj.dBuffer, const Offset(560, 260), args: 'tone 100');
    final view = add(Obj.dWaveform, const Offset(500, 320), args: 'tone');
    for (final display in [meter, level, grid, number, scope, spectrum, plot]) {
      cable(cycle, display);
    }
    await tester.pumpAndSettle();

    // ─── all eight render as their displays, in the real app ──────────────
    expect(find.byType(PatchLevelMeter), findsNWidgets(2));
    expect(find.byType(PatchGridMeter), findsOneWidget);
    expect(find.byType(PatchSignalNumberBox), findsOneWidget);
    expect(find.byType(PatchScopeScreen), findsOneWidget);
    expect(find.byType(PatchSpectrumGraph), findsOneWidget);
    expect(find.byType(PatchPlotGraph), findsOneWidget);
    expect(find.byType(PatchWaveformDisplay), findsOneWidget);
    expect(tester.takeException(), isNull, reason: 'nothing overflows');

    PatchLevelMeter meterBar() =>
        tester.widgetList<PatchLevelMeter>(find.byType(PatchLevelMeter)).first;
    PatchScopeScreen screen() =>
        tester.widget<PatchScopeScreen>(find.byType(PatchScopeScreen));
    PatchSpectrumGraph graph() =>
        tester.widget<PatchSpectrumGraph>(find.byType(PatchSpectrumGraph));
    PatchGridMeter cells() =>
        tester.widget<PatchGridMeter>(find.byType(PatchGridMeter));
    PatchSignalNumberBox box() =>
        tester.widget<PatchSignalNumberBox>(find.byType(PatchSignalNumberBox));
    PatchWaveformDisplay waveform() =>
        tester.widget<PatchWaveformDisplay>(find.byType(PatchWaveformDisplay));

    expect(meterBar().level, 0, reason: 'silent before any audio');
    expect(screen().trace.isEmpty, isTrue);
    expect(graph().frame.isEmpty, isTrue);
    expect(waveform().view.hasBuffer, isTrue);

    // ─── a sine reaches every display through the poll ────────────────────
    gateway.mountAsSource(patcher.instanceId);
    await waitUntilAsync(
      () => gateway.isSourceReady(patcher.instanceId),
      step: () async {
        System.instance
          ..renderOffline(1)
          ..update();
        await tester.pump(const Duration(milliseconds: 1));
      },
      pause: Duration.zero,
    );
    expect(gateway.isSourceReady(patcher.instanceId), isTrue);
    for (var i = 0; i < 100; i++) {
      System.instance
        ..update()
        ..renderOffline(4);
    }
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pumpAndSettle();

    expect(meterBar().level, greaterThan(0.9), reason: 'a full-scale sine');
    expect(screen().trace.isEmpty, isFalse);
    expect(screen().trace.points, 64);
    expect(graph().frame.isEmpty, isFalse);
    expect(cells().levels.first, greaterThan(0.5));
    final traceBefore = screen().trace.traceNumber;

    // The scope only redraws for a newer trace: more audio, a later one.
    for (var i = 0; i < 20; i++) {
      System.instance
        ..update()
        ..renderOffline(4);
    }
    await tester.pump(const Duration(milliseconds: 150));
    expect(screen().trace.traceNumber, greaterThan(traceBefore));

    // ─── edit mode: presses move nodes, they reach no display ─────────────
    await tester.tap(find.byType(PatchSignalNumberBox), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(box().monitoring, isTrue);

    // ─── run mode: the grid mutes, the number switches, the view selects ──
    await tester.tap(find.byKey(PatchPlacementBar.modeKey));
    await tester.pumpAndSettle();
    expect(
      tester.widget<PatcherCanvas>(find.byType(PatcherCanvas)).mode,
      PatchCanvasMode.run,
    );

    final gridRect = tester.getRect(find.byType(PatchGridMeter));
    await tester.tapAt(gridRect.center + Offset(gridRect.width / 4, 0));
    await tester.pumpAndSettle();
    expect(cells().muted, [false, true]);

    await tester.tap(find.byType(PatchSignalNumberBox));
    await tester.pumpAndSettle();
    expect(box().monitoring, isFalse);
    expect(find.textContaining(PatchSignalNumberBox.outputMark), findsOne);

    // In output mode the number takes a number (issue #578): typed and
    // entered, then dragged up — each a float on the object's inlet 0, and
    // the box shows what the object reports back.
    final numberField = find.descendant(
      of: find.byType(PatchSignalNumberBox),
      matching: find.byType(TextField),
    );
    double shownNumber() =>
        (patcher.displayStateOf(number.id)! as PatchSignalNumberReading).value;
    String fieldText() =>
        tester.widget<TextField>(numberField).controller!.text;
    await tester.tap(numberField);
    await tester.pumpAndSettle();
    expect(box().monitoring, isFalse, reason: 'the number is no switch');
    await tester.enterText(numberField, '0.25');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(shownNumber(), 0.25);
    expect(fieldText(), '0.25');

    final scrub = await tester.startGesture(
      tester.getCenter(numberField),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    await scrub.moveBy(const Offset(0, -6));
    await tester.pump();
    await scrub.moveBy(const Offset(0, -3));
    await tester.pump();
    await scrub.up();
    await tester.pumpAndSettle();
    expect(shownNumber(), 3.25);
    expect(fieldText(), '3.25');
    expect(box().monitoring, isFalse);

    // The mark switches it back to monitoring, and then the field is gone.
    await tester.tap(find.byKey(PatchSignalNumberBox.markKey));
    await tester.pumpAndSettle();
    expect(box().monitoring, isTrue);
    expect(numberField, findsNothing);

    final viewRect = tester.getRect(find.byType(PatchWaveformDisplay));
    final drag = await tester.startGesture(
      viewRect.centerLeft + Offset(viewRect.width * 0.2, 0),
    );
    await tester.pump();
    await drag.moveTo(viewRect.centerLeft + Offset(viewRect.width * 0.6, 0));
    await tester.pump();
    await drag.up();
    await tester.pumpAndSettle();
    expect(waveform().view.selectionStart, closeTo(20, 1));
    expect(waveform().view.selectionEnd, closeTo(60, 1));

    // In draw mode a stroke writes the buffer in place, and the body shows it
    // on the next read (issue #629): a stroke near the top draws a peak.
    double peak() => waveform().view.maxima.fold(0.0, math.max);
    expect(peak(), 0, reason: 'the buffer is still silent');
    patcher.sendControlMessage(view.id, inlet: 0, message: 'mode draw');
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pumpAndSettle();
    expect(waveform().view.mode, PatchWaveformMode.draw);
    final top = viewRect.topLeft + Offset(0, viewRect.height * 0.1);
    final stroke = await tester.startGesture(
      top + Offset(viewRect.width * 0.4, 0),
    );
    await tester.pump();
    await stroke.moveTo(top + Offset(viewRect.width * 0.5, 0));
    await tester.pump();
    await stroke.up();
    await tester.pumpAndSettle();
    expect(peak(), closeTo(0.8, 0.02), reason: 'the stroke shows');

    // A click on the meter clears its held peak down to the level.
    await tester.tap(find.byType(PatchLevelMeter).first);
    await tester.pumpAndSettle();
    expect(meterBar().clip, isFalse);

    gateway.unmountSource(patcher.instanceId);
    session.dispose();
    await engine.dispose();
  });
}
