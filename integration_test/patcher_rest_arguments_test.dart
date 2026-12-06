import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:phi/app.dart';
import 'package:phi/domain/patcher/patch_node_id.dart';
import 'package:phi/domain/session/session_state.dart';
import 'package:phi/engine/bridge/real_patcher_gateway.dart';
import 'package:phi/engine/engine.dart';
import 'package:phi/shell/left_rail/rail_button.dart';
import 'package:phi/shell/left_rail/surface_id.dart';
import 'package:phi/surfaces/patcher/create/patch_inline_object_box.dart';
import 'package:phi/surfaces/patcher/patcher_canvas.dart';
import 'package:phi/surfaces/patcher/reference/patch_reference_panel.dart';
import 'package:yse/yse.dart';

import '../test/engine/test_doubles/fake_yse_gateway.dart';

/// Typing an object whose last parameter takes the rest of the line (issue
/// #633), through the real [PhiApp] — rail navigation, focus, fonts, the
/// object box and the reference panel — on the real patcher engine
/// ([RealPatcherGateway] over an offline libyse session).
///
/// The box checks typed words against the engine's own parameter docs, and
/// used to count one word per documented parameter. `.pack`'s one parameter,
/// `elements`, is "one argument per inlet", so `.pack 0 0 0` was refused as
/// "takes at most 1 argument" — although the engine builds three inlets from
/// it, and patch files load it fine. The real catalogue matters here: whether a
/// parameter takes the rest is read from the engine's metadata, which a fake
/// gateway would only echo back.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Finder railFor(SurfaceId id) =>
      find.byWidgetPredicate((w) => w is RailButton && w.label == id.label);

  testWidgets('patcher: .pack, .unpack and .prepend take every typed word, '
      'and a fixed-arity object still refuses a surplus one', (tester) async {
    System.instance
      ..requestedSampleRate = 48000
      ..initOffline();
    addTearDown(System.instance.close);

    final engine = PhiEngine(
      FakeYseGateway(),
      patcherGateway: RealPatcherGateway(),
      telemetryInterval: const Duration(milliseconds: 20),
    );
    final session = SessionState();
    await tester.pumpWidget(PhiApp(engine: engine, session: session));
    await tester.pumpAndSettle();
    await tester.tap(railFor(SurfaceId.patcher));
    await tester.pumpAndSettle();

    final patcher = engine.patcher;
    final canvas = tester.getRect(find.byType(PatcherCanvas));
    Finder field() => find.byKey(PatchInlineObjectBox.fieldKey);
    Finder reject() => find.byKey(PatchInlineObjectBox.rejectKey);

    Future<void> open(Offset scene) async {
      final at = canvas.topLeft + scene;
      expect(canvas.contains(at), isTrue, reason: 'empty grid to click on');
      await tester.tapAt(at);
      await tester.pump();
      await tester.tapAt(at);
      await tester.pumpAndSettle();
      expect(field(), findsOneWidget);
    }

    Future<void> typeAndEnter(String line) async {
      await tester.enterText(field(), line);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
    }

    Future<PatchNodeId> make(Offset scene, String line) async {
      final before = patcher.graph.nodes.length;
      await open(scene);
      await typeAndEnter(line);
      expect(reject(), findsNothing, reason: '"$line" is not refused');
      expect(field(), findsNothing);
      expect(patcher.graph.nodes, hasLength(before + 1));
      return patcher.graph.nodes.last.id;
    }

    // ── .pack 0 0 0: three elements, so three inlets ────────────────────
    final pack = await make(const Offset(80, 80), '.pack 0 0 0');
    expect(patcher.graph.nodeById(pack)!.type, '.pack');
    expect(patcher.argsOf(pack), '0 0 0');
    expect(patcher.graph.nodeById(pack)!.inputs, hasLength(3));
    // The reference panel shows every element as the one parameter's value,
    // not only the first word.
    Future<void> revealValue(String param) async {
      await tester.scrollUntilVisible(
        find.byKey(PatchReferencePanel.valueKey(param)),
        100,
        scrollable: find.descendant(
          of: find.byType(PatchReferencePanel),
          matching: find.byType(Scrollable),
        ),
      );
      await tester.pumpAndSettle();
    }

    await revealValue('elements');
    expect(find.text('= 0 0 0'), findsOneWidget);

    // ── .unpack 0. sym: a float and a symbol, two outlets ────────────────
    final unpack = await make(const Offset(80, 180), '.unpack 0. sym');
    expect(patcher.argsOf(unpack), '0. sym');
    expect(patcher.graph.nodeById(unpack)!.outputs, hasLength(2));

    // ── .prepend note 60: a two-word message ─────────────────────────────
    final prepend = await make(const Offset(80, 280), '.prepend note 60');
    expect(patcher.argsOf(prepend), 'note 60');
    await revealValue('message');
    expect(find.text('= note 60'), findsOneWidget);

    // ── ~sine 440 999: one frequency, the second word refused ────────────
    final before = patcher.graph.nodes.length;
    await open(const Offset(80, 380));
    await typeAndEnter('~sine 440 999');
    expect(reject(), findsOneWidget);
    expect(find.text('~sine takes at most 1 argument'), findsOneWidget);
    expect(field(), findsOneWidget, reason: 'still open for correction');
    expect(patcher.graph.nodes, hasLength(before));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    session.dispose();
    await engine.dispose();
  });
}
