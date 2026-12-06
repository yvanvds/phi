import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:phi/app.dart';
import 'package:phi/domain/patcher/patch_node.dart';
import 'package:phi/domain/patcher/patch_port.dart';
import 'package:phi/domain/patcher/patch_port_id.dart';
import 'package:phi/domain/session/session_state.dart';
import 'package:phi/engine/bridge/real_patcher_gateway.dart';
import 'package:phi/engine/engine.dart';
import 'package:phi/engine/state/node_type_registry.dart';
import 'package:phi/shell/left_rail/rail_button.dart';
import 'package:phi/shell/left_rail/surface_id.dart';
import 'package:phi/surfaces/patcher/patcher_canvas.dart';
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

    await drag(at(b, out(b, 0)), at(a, inp(a, 0)));
    expect(find.byKey(PatcherCanvas.rejectKey), findsOneWidget);
    expect(
      find.text(PatcherCanvas.signalLoopText.toUpperCase()),
      findsOneWidget,
    );
    await tester.pumpAndSettle();
    expect(patcher.graph.cables, hasLength(3), reason: 'no cable drawn');
    expect(engineCables(), 3, reason: 'none in the engine either');

    session.dispose();
    await engine.dispose();
  });
}
