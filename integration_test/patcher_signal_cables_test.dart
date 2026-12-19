import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:phi/app.dart';
import 'package:phi/design/tokens/phi_colors.dart';
import 'package:phi/domain/patcher/patch_node.dart';
import 'package:phi/domain/patcher/patch_port.dart';
import 'package:phi/domain/patcher/patch_port_id.dart';
import 'package:phi/domain/patcher/patch_port_kind.dart';
import 'package:phi/domain/session/session_state.dart';
import 'package:phi/engine/bridge/patch_connect_result.dart';
import 'package:phi/engine/bridge/real_patcher_gateway.dart';
import 'package:phi/engine/engine.dart';
import 'package:phi/engine/state/node_type_registry.dart';
import 'package:phi/engine/state/patch_encapsulate_result.dart';
import 'package:phi/shell/left_rail/rail_button.dart';
import 'package:phi/shell/left_rail/surface_id.dart';
import 'package:phi/surfaces/patcher/patch_encapsulate_reject_text.dart';
import 'package:phi/surfaces/patcher/patch_reject_text.dart';
import 'package:phi/surfaces/patcher/patcher_cable_layer.dart';
import 'package:phi/surfaces/patcher/patcher_canvas.dart';
import 'package:phi/surfaces/patcher/patcher_ghost_cable.dart';
import 'package:phi/surfaces/patcher/patcher_node_view.dart';
import 'package:yse/yse.dart';

import '../test/engine/test_doubles/fake_yse_gateway.dart';

/// Signal cables as libYSE 3.2 (yse 0.3.0) takes them (issue #565), drawn
/// through the real [PhiApp] on the **real** patcher engine: several audio
/// cables into one inlet are all kept (the engine adds them up), and a cable
/// that would close a signal loop is refused on the canvas with a banner that
/// says so, because the engine refuses it too and a drawn cable the engine
/// does not have would lie.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Finder railFor(SurfaceId id) =>
      find.byWidgetPredicate((w) => w is RailButton && w.label == id.label);

  PatchPortId out(PatchNode n, int i) =>
      PatchPortId(nodeId: n.id, side: PatchPortSide.output, index: i);
  PatchPortId inp(PatchNode n, int i) =>
      PatchPortId(nodeId: n.id, side: PatchPortSide.input, index: i);

  testWidgets('patcher: two audio cables share an inlet, and a cable that '
      'would close a signal loop is refused', (tester) async {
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
    final a = patcher.addNode(
      desc: registry.find(Obj.dSine)!,
      position: const Offset(40, 10),
    );
    final b = patcher.addNode(
      desc: registry.find(Obj.dSine)!,
      position: const Offset(240, 150),
    );
    final free = patcher.addNode(
      desc: registry.find(Obj.dSine)!,
      position: const Offset(440, 300),
    );
    final dac = patcher.addNode(
      desc: registry.find(Obj.dDac)!,
      position: const Offset(40, 300),
    );
    await tester.pumpAndSettle();

    final canvasTL = tester.getTopLeft(find.byType(PatcherCanvas));
    Offset at(PatchNode n, PatchPortId port) =>
        canvasTL + portPositionsFor(n)[port]!;

    Future<void> drag(Offset from, Offset to) async {
      final g = await tester.startGesture(from);
      await tester.pump();
      await g.moveTo(Offset.lerp(from, to, 0.5)!);
      await tester.pump();
      await g.moveTo(to);
      await tester.pump();
      await g.up();
      await tester.pump();
    }

    // Which of [ports] a drag from [from] marks as ones it can go into.
    Future<Set<PatchPortId>> lit(Offset from, Set<PatchPortId> ports) async {
      final g = await tester.startGesture(from);
      await tester.pump();
      await g.moveBy(const Offset(10, 25));
      await tester.pump();
      final out = {
        for (final port in ports)
          if (find
              .byKey(PatcherCanvas.compatiblePortKey(port))
              .evaluate()
              .isNotEmpty)
            port,
      };
      await g.cancel();
      await tester.pumpAndSettle();
      return out;
    }

    int engineCables() =>
        gateway.enumerate(patcher.instanceId).connections.length;

    // ── 1) two audio cables into the one ~dac inlet: both are kept ──────────
    await drag(at(a, out(a, 0)), at(dac, inp(dac, 0)));
    await tester.pumpAndSettle();
    await drag(at(b, out(b, 0)), at(dac, inp(dac, 0)));
    await tester.pumpAndSettle();
    expect(patcher.graph.cables, hasLength(2));
    expect(engineCables(), 2, reason: 'the engine sums them');
    expect(find.byKey(PatcherCanvas.rejectKey), findsNothing);

    // ── 2) a → b, then b → a would close a loop: refused, and said so ───────
    await drag(at(a, out(a, 0)), at(b, inp(b, 0)));
    await tester.pumpAndSettle();
    expect(patcher.graph.cables, hasLength(3));
    expect(engineCables(), 3);

    expect(
      await lit(at(b, out(b, 0)), {
        for (final n in [a, b, free, dac]) inp(n, 0),
      }),
      {inp(free, 0)},
      reason: 'a and b itself would close a loop, the ~dac has this cable',
    );
    await drag(at(b, out(b, 0)), at(a, inp(a, 0)));
    expect(find.byKey(PatcherCanvas.rejectKey), findsOneWidget);
    expect(
      find.text(patchRejectText(PatchConnectResult.signalLoop).toUpperCase()),
      findsOneWidget,
    );
    await tester.pumpAndSettle();
    expect(patcher.graph.cables, hasLength(3), reason: 'no cable drawn');
    expect(engineCables(), 3, reason: 'none in the engine either');

    session.dispose();
    await engine.dispose();
  });

  // Issue #484: a ~tapin's outlet is a link, not audio. The engine lets a
  // signal loop run through it (feedback through the delay line) and lets the
  // link go only into a ~tapout's left inlet. Phi reads which outlets are links
  // (issue #666), so a drag lights up exactly what the engine takes.
  testWidgets('patcher: feedback through ~tapin and ~tapout is drawn by hand, '
      'and a link that misses a ~tapout is refused', (tester) async {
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
    final catalogue = {for (final d in gateway.objectTypes()) d.type: d};
    PatchNode make(String type, String args, Offset position) {
      final id = patcher.createObject(
        desc: catalogue[type]!,
        args: args,
        position: position,
      )!;
      return patcher.graph.nodeById(id)!;
    }

    final tapin = make(Obj.dTapin, '1000', const Offset(40, 10));
    final tapout = make(Obj.dTapout, '300', const Offset(40, 150));
    final gain = make('~*', '0.5', const Offset(300, 290));
    await tester.pumpAndSettle();

    final canvasTL = tester.getTopLeft(find.byType(PatcherCanvas));
    Offset at(PatchNode n, PatchPortId port) =>
        canvasTL + portPositionsFor(n)[port]!;

    Future<void> drag(Offset from, Offset to) async {
      final g = await tester.startGesture(from);
      await tester.pump();
      await g.moveTo(Offset.lerp(from, to, 0.5)!);
      await tester.pump();
      await g.moveTo(to);
      await tester.pump();
      await g.up();
      await tester.pump();
    }

    // Which of [ports] a drag from [from] marks as ones it can go into.
    Future<Set<PatchPortId>> lit(Offset from, Set<PatchPortId> ports) async {
      final g = await tester.startGesture(from);
      await tester.pump();
      await g.moveBy(const Offset(10, 25));
      await tester.pump();
      final out = {
        for (final port in ports)
          if (find
              .byKey(PatcherCanvas.compatiblePortKey(port))
              .evaluate()
              .isNotEmpty)
            port,
      };
      await g.cancel();
      await tester.pumpAndSettle();
      return out;
    }

    int engineCables() =>
        gateway.enumerate(patcher.instanceId).connections.length;

    // ── 1) only the ~tapout's left inlet lights up for the link; dropped on
    // a ~* it is refused, and said so ────────────────────────────────────────
    final inlets = {
      for (final n in [tapin, tapout, gain])
        for (var i = 0; i < n.inputs.length; i++) inp(n, i),
    };
    expect(await lit(at(tapin, out(tapin, 0)), inlets), {inp(tapout, 0)});
    await drag(at(tapin, out(tapin, 0)), at(gain, inp(gain, 0)));
    expect(find.byKey(PatcherCanvas.rejectKey), findsOneWidget);
    expect(
      find.text(patchRejectText(PatchConnectResult.linkTarget).toUpperCase()),
      findsOneWidget,
    );
    await tester.pumpAndSettle();
    expect(patcher.graph.cables, isEmpty, reason: 'no cable drawn');
    expect(engineCables(), 0);
    expect(
      patcher.undoScope.lastCommand?.label,
      isNot('connect'),
      reason: 'nothing journaled',
    );
    // The banner is transient: let it go before the next drops.
    for (var i = 0; i < 40; i++) {
      if (find.byKey(PatcherCanvas.rejectKey).evaluate().isEmpty) break;
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byKey(PatcherCanvas.rejectKey), findsNothing);

    // ── 2) ~tapin → ~tapout → ~* → back into ~tapin: all three are kept ─────
    await drag(at(tapin, out(tapin, 0)), at(tapout, inp(tapout, 0)));
    await tester.pumpAndSettle();
    await drag(at(tapout, out(tapout, 0)), at(gain, inp(gain, 0)));
    await tester.pumpAndSettle();
    expect(await lit(at(gain, out(gain, 0)), inlets), {
      inp(tapin, 0),
    }, reason: 'the ~tapout would close a loop, the ~tapin feeds the line');
    await drag(at(gain, out(gain, 0)), at(tapin, inp(tapin, 0)));
    await tester.pumpAndSettle();
    expect(find.byKey(PatcherCanvas.rejectKey), findsNothing);
    expect(patcher.graph.cables, hasLength(3));
    expect(engineCables(), 3, reason: 'the loop runs through the line');
    expect(patcher.graph.cables.map((c) => c.kind), [
      PatchPortKind.link,
      PatchPortKind.audio,
      PatchPortKind.audio,
    ]);

    // ── 3) the feedback cable undoes like any other ──────────────────────────
    patcher.undo();
    await tester.pumpAndSettle();
    expect(patcher.graph.cables, hasLength(2));
    expect(engineCables(), 2);

    // ── 4) Ctrl+Shift+E will not part the two (issue #673): the banner says so
    // and the link stays; with both selected it makes the box ────────────────
    Future<void> encapsulate() async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyE);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
    }

    bool linked() => patcher.graph.cables.any(
      (c) => c.source == out(tapin, 0) && c.target == inp(tapout, 0),
    );

    await tester.tapAt(canvasTL + tapin.position + tapin.size.center(.zero));
    await tester.pumpAndSettle();
    expect(patcher.graph.selectedNodes, {tapin.id});
    await encapsulate();
    expect(find.byKey(PatcherCanvas.encapsulateNoticeKey), findsOneWidget);
    expect(
      find.text(
        patchEncapsulateRejectText(PatchEncapsulateResult.cutsLink)!
            .toUpperCase(),
      ),
      findsOneWidget,
    );
    expect(patcher.graph.nodes, hasLength(3), reason: 'no box made');
    expect(linked(), isTrue);
    expect(engineCables(), 2);

    patcher.selectNodes({tapin.id, tapout.id});
    await encapsulate();
    await tester.pumpAndSettle();
    expect(patcher.nodesIn(null).map((n) => n.type).toSet(), {
      Obj.patcher,
      Obj.dMultiply,
    });
    expect(linked(), isTrue);
    expect(engineCables(), 3, reason: 'the link, and ~tapout out by a pin');

    session.dispose();
    await engine.dispose();
  });

  // Issue #674: a finished cable was drawn in its node's voice, magenta for
  // every object made by hand, whatever its ghost had looked like.
  testWidgets('patcher: a dropped cable keeps the colour of its ghost, the one '
      'for the data its outlet sends', (tester) async {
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
    final catalogue = {for (final d in gateway.objectTypes()) d.type: d};
    PatchNode make(String type, Offset position) {
      final id = patcher.createObject(
        desc: catalogue[type]!,
        position: position,
      )!;
      return patcher.graph.nodeById(id)!;
    }

    // The user docs' table: lime for a float, blue for audio, orange for an
    // integer, magenta for a bang.
    final drops = [
      (
        make(Obj.gFloat, const Offset(40, 20)),
        make(Obj.dSine, const Offset(40, 160)),
        PhiColors.voice4,
      ),
      (
        make(Obj.dSine, const Offset(200, 20)),
        make(Obj.dDac, const Offset(200, 160)),
        PhiColors.cool,
      ),
      (
        make(Obj.gInt, const Offset(40, 240)),
        make(Obj.gFloat, const Offset(40, 360)),
        PhiColors.voice3,
      ),
      (
        make(Obj.gButton, const Offset(200, 240)),
        make(Obj.gInt, const Offset(200, 360)),
        PhiColors.voice1,
      ),
    ];
    await tester.pumpAndSettle();

    final canvasTL = tester.getTopLeft(find.byType(PatcherCanvas));
    Finder paintOf(Type layer) => find.descendant(
      of: find.byType(layer),
      matching: find.byType(CustomPaint),
    );

    final colours = <Color>[];
    for (final (from, to, colour) in drops) {
      final g = await tester.startGesture(
        canvasTL + portPositionsFor(from)[out(from, 0)]!,
      );
      await tester.pump();
      await g.moveTo(canvasTL + portPositionsFor(to)[inp(to, 0)]!);
      await tester.pump();
      expect(
        paintOf(PatcherGhostCable),
        paints
          ..path()
          ..path(color: colour),
      );
      await g.up();
      await tester.pumpAndSettle();

      colours.add(colour);
      expect(patcher.graph.cables, hasLength(colours.length));
      // Every cable: its glow, then the wire.
      final wires = paints;
      for (final c in colours) {
        wires
          ..path()
          ..path(color: c);
      }
      expect(paintOf(PatcherCableLayer), wires);
    }

    session.dispose();
    await engine.dispose();
  });
}
