import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phi/app.dart';
import 'package:phi/design/widgets/patcher/patch_dial_knob.dart';
import 'package:phi/design/widgets/patcher/patch_led_lamp.dart';
import 'package:phi/domain/patcher/patch_node.dart';
import 'package:phi/domain/session/session_state.dart';
import 'package:phi/engine/engine.dart';
import 'package:phi/engine/state/node_type_registry.dart';
import 'package:phi/shell/left_rail/rail_button.dart';
import 'package:phi/shell/left_rail/surface_id.dart';
import 'package:phi/surfaces/patcher/patch_canvas_mode.dart';
import 'package:phi/surfaces/patcher/patcher_canvas.dart';
import 'package:phi/surfaces/patcher/patcher_node_view.dart';
import 'package:phi/surfaces/patcher/placement/patch_placement_bar.dart';
import 'package:yse/yse.dart';

import '../test/engine/test_doubles/fake_patcher_gateway.dart';
import '../test/engine/test_doubles/fake_yse_gateway.dart';
import '../test/surfaces/patcher/test_support/bring_into_view.dart';

/// End-to-end proof that a test can reach patcher canvas content outside the
/// viewport (issue #650), through the real [PhiApp] at the window size the
/// tutorial tests use, on a [FakePatcherGateway].
///
/// `tester.ensureVisible` only scrolls `Scrollable`s, and the patcher canvas
/// is a pan/zoom transform, so it left an object below the viewport where it
/// was and a tap at its centre missed. Tutorial authors kept every clickable
/// above canvas y ≈ 880 to dodge that. [bringIntoView] pans the canvas with
/// middle-drags on empty canvas, as a user does; the tutorial tests' tap and
/// drag helpers go through it.
///
/// Panning alone was not enough: the scene's box under the canvas transform
/// was viewport-sized, so in run mode a body panned in from beyond the first
/// screenful was drawn under the pointer but never took the press. A user
/// hit that too; the canvas now lays the transform out at the scene's size,
/// and the run-mode taps below are what prove it end to end.
///
/// The patch here is test-only, tutorial-sized: a column of number boxes down
/// the left like a tutorial's top half, a `.led` far below the viewport and a
/// `.dial` below and to the right of it. The test checks the canvas really
/// hides them first (and that `ensureVisible` does not help), then brings each
/// into view, operates it in run mode, and checks that panning moved nothing
/// but the view.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Finder railFor(SurfaceId id) =>
      find.byWidgetPredicate((w) => w is RailButton && w.label == id.label);

  testWidgets('patcher: a test brings canvas objects below and beside the '
      'viewport into view by panning, then operates them', (tester) async {
    final patcherGateway = FakePatcherGateway();
    final engine = PhiEngine(
      FakeYseGateway(),
      patcherGateway: patcherGateway,
      telemetryInterval: const Duration(milliseconds: 20),
    );
    final session = SessionState();

    await tester.binding.setSurfaceSize(const Size(1600, 1100));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(PhiApp(engine: engine, session: session));
    await tester.pumpAndSettle();
    await tester.tap(railFor(SurfaceId.patcher));
    await tester.pumpAndSettle();

    final patcher = engine.patcher;
    expect(patcher.graph.nodes, isEmpty, reason: 'a new patch opens empty');
    final registry = NodeTypeRegistry.instance;
    PatchNode add(String type, Offset at) =>
        patcher.addNode(desc: registry.find(type)!, position: at);

    final numbers = [
      for (final y in [40.0, 240.0, 480.0, 720.0])
        add(Obj.gFloat, Offset(60, y)),
    ];
    final led = add(Obj.gLed, const Offset(170, 1900));
    final dial = add(Obj.gDial, const Offset(1500, 2300));
    await tester.pumpAndSettle();

    Finder nodeOf(PatchNode n) =>
        find.byWidgetPredicate((w) => w is PatcherNodeView && w.node == n);
    final lamp = find.descendant(
      of: nodeOf(led),
      matching: find.byType(PatchLedLamp),
    );
    final knob = find.descendant(
      of: nodeOf(dial),
      matching: find.byType(PatchDialKnob),
    );
    final top = nodeOf(numbers.first);
    expect(lamp, findsOneWidget);
    expect(knob, findsOneWidget);

    final viewport = tester.getRect(find.byType(PatcherCanvas));
    bool inView(Finder f) {
      final r = tester.getRect(f);
      return r.left >= viewport.left - 0.5 &&
          r.top >= viewport.top - 0.5 &&
          r.right <= viewport.right + 0.5 &&
          r.bottom <= viewport.bottom + 0.5;
    }

    double panY() => patcher.transform.value.getTranslation().y;
    final positions = {for (final n in patcher.graph.nodes) n.id: n.position};
    void nothingMoved() {
      expect(
        {for (final n in patcher.graph.nodes) n.id: n.position},
        positions,
        reason: 'panning moves the view, not the objects',
      );
      expect(patcher.graph.selectedNodes, isEmpty, reason: 'nor selects any');
    }

    List<String> callsLike(String prefix) =>
        patcherGateway.calls.where((c) => c.startsWith(prefix)).toList();
    int handleOf(String type) => patcherGateway.nodes.entries
        .firstWhere((e) => e.value.type == type)
        .key;

    // ── the canvas hides them, and ensureVisible leaves them hidden ────────
    expect(inView(top), isTrue);
    expect(
      tester.getRect(lamp).top,
      greaterThan(viewport.bottom),
      reason: 'the led sits well below the viewport',
    );
    expect(tester.getRect(knob).top, greaterThan(viewport.bottom));
    expect(tester.getRect(knob).left, greaterThan(viewport.right));
    await tester.ensureVisible(lamp);
    await tester.pumpAndSettle();
    expect(inView(lamp), isFalse, reason: 'ensureVisible cannot pan a canvas');
    expect(panY(), 0);

    // ── edit mode: bringing the led into view moves nothing else ──────────
    await bringIntoView(tester, lamp);
    expect(inView(lamp), isTrue);
    expect(panY(), lessThan(-700), reason: 'the view panned down to it');
    expect(inView(top), isFalse, reason: 'the top of the patch scrolled off');
    nothingMoved();

    // ── run mode: the led and the dial answer once in view ─────────────────
    await tester.tap(find.byKey(PatchPlacementBar.modeKey));
    await tester.pumpAndSettle();
    expect(
      tester.widget<PatcherCanvas>(find.byType(PatcherCanvas)).mode,
      PatchCanvasMode.run,
    );

    patcherGateway.calls.clear();
    await bringIntoView(tester, lamp);
    await tester.tap(lamp);
    await tester.pumpAndSettle();
    expect(callsLike('sendInt:${handleOf(Obj.gLed)}:0:'), [
      'sendInt:${handleOf(Obj.gLed)}:0:1',
    ], reason: 'the tap reached the led');

    await bringIntoView(tester, knob);
    expect(inView(knob), isTrue, reason: 'panned across and down to the dial');
    await tester.drag(knob, const Offset(0, -90));
    await tester.pumpAndSettle();
    expect(
      callsLike('sendFloat:${handleOf(Obj.gDial)}:0:'),
      isNotEmpty,
      reason: 'the drag reached the dial',
    );

    // ── and back up to the top of the patch ───────────────────────────────
    expect(inView(top), isFalse);
    await bringIntoView(tester, top);
    expect(inView(top), isTrue);
    nothingMoved();

    session.dispose();
    await engine.dispose();
  });
}
