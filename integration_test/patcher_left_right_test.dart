import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phi/app.dart';
import 'package:phi/domain/patcher/patch_node.dart';
import 'package:phi/domain/patcher/patch_node_id.dart';
import 'package:phi/domain/project/app_settings/app_settings_controller.dart';
import 'package:phi/domain/project/lifecycle/project_controller.dart';
import 'package:phi/domain/project/registry_seed.dart';
import 'package:phi/domain/project/store/registry_codecs.dart';
import 'package:phi/domain/session/session_state.dart';
import 'package:phi/engine/bridge/real_patcher_gateway.dart';
import 'package:phi/engine/engine.dart';
import 'package:phi/shell/left_rail/rail_button.dart';
import 'package:phi/shell/left_rail/surface_id.dart';
import 'package:phi/surfaces/patcher/create/patch_inline_object_box.dart';
import 'package:phi/surfaces/patcher/patcher_canvas.dart';
import 'package:phi/surfaces/patcher/patcher_node_view.dart';
import 'package:phi/surfaces/patcher/placement/patch_placement_bar.dart';
import 'package:yse/yse.dart';

import '../test/domain/project/test_doubles/fake_app_settings_store.dart';
import '../test/domain/project/test_doubles/fake_journal_store.dart';
import '../test/domain/project/test_doubles/fake_project_directory_picker.dart';
import '../test/domain/project/test_doubles/fake_project_store.dart';
import '../test/engine/test_doubles/fake_midi_gateway.dart';
import '../test/engine/test_doubles/fake_yse_gateway.dart';
import '../test/engine/test_support/wall_clock_wait.dart';
import '../test/surfaces/patcher/test_support/until_window_active.dart';

/// A patch has a left and a right (issue #710), through the real [PhiApp] on
/// the real patcher engine ([RealPatcherGateway] over an offline libyse
/// session). Only the audio device, MIDI and the project store are fakes.
///
/// The performer builds `~sine` → `~* 0.5` → `~dac` with a cable into the left
/// inlet, and starts it on master: the left output sounds, the right is
/// silent. A second cable, into the right inlet, makes both sides as loud.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Finder railFor(SurfaceId id) =>
      find.byWidgetPredicate((w) => w is RailButton && w.label == id.label);

  testWidgets('patcher: the left and right inlets of a ~dac are the left and '
      'right outputs', (tester) async {
    System.instance
      ..requestedSampleRate = 48000
      ..initOffline();
    addTearDown(System.instance.close);
    await tester.binding.setSurfaceSize(const Size(1600, 1000));

    final gateway = RealPatcherGateway();
    final engine = PhiEngine(
      FakeYseGateway(),
      patcherGateway: gateway,
      midiGateway: FakeMidiGateway(),
      telemetryInterval: const Duration(milliseconds: 20),
    );
    final session = SessionState();
    final settings = AppSettingsController(FakeAppSettingsStore());
    final project = ProjectController(
      session: session,
      settings: settings,
      storeFactory: (_) => FakeProjectStore(codecs: defaultEntityCodecs()),
      journalStoreFactory: (_) => FakeJournalStore(),
      seedRegistry: seedDefaultProject,
      autosaveIntervalOverride: const Duration(hours: 1),
    );
    await tester.pumpWidget(
      PhiApp(
        engine: engine,
        session: session,
        projectController: project,
        directoryPicker: FakeProjectDirectoryPicker(
          newLocationPath: '/projects/left-right.phi',
        ),
        autoStartProject: true,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(railFor(SurfaceId.patcher));
    await tester.pumpAndSettle();

    final canvas = find.byType(PatcherCanvas);

    Finder nodeView(PatchNodeId id) => find.descendant(
      of: canvas,
      matching: find.byWidgetPredicate(
        (w) => w is PatcherNodeView && w.node.id == id,
      ),
    );

    // Double-clicks the empty grid at [scene], types [line] into the inline
    // object box and presses Enter. Returns the object made.
    Future<PatchNode> create(Offset scene, String line) async {
      final at = tester.getTopLeft(canvas) + scene;
      final before = engine.patcher.graph.nodes.map((n) => n.id).toSet();
      final field = find.descendant(
        of: canvas,
        matching: find.byKey(PatchInlineObjectBox.fieldKey),
      );
      for (var attempt = 0; attempt < 3; attempt++) {
        await untilWindowActive(tester);
        if (field.evaluate().isEmpty) {
          await tester.tapAt(at);
          await tester.pump();
          await tester.tapAt(at);
          await tester.pumpAndSettle();
        }
        expect(field, findsOneWidget, reason: 'inline box for "$line"');
        tester.binding.focusedEditable = null;
        await tester.enterText(field, line);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        if (engine.patcher.graph.nodes.length > before.length) break;
      }
      final made = engine.patcher.graph.nodes.where(
        (n) => !before.contains(n.id),
      );
      expect(made, hasLength(1), reason: '"$line" was made');
      return made.single;
    }

    // Drags a cable from the first outlet of [from] to [inlet] of [to].
    Future<void> wire(PatchNode from, PatchNode to, int inlet) async {
      final cables = engine.patcher.graph.cables.length;
      final start =
          tester.getRect(nodeView(from.id)).bottomLeft +
          Offset(patchPortOffsetAlongEdge(0), 0);
      final end =
          tester.getRect(nodeView(to.id)).topLeft +
          Offset(patchPortOffsetAlongEdge(inlet), 0);
      final pointer = await tester.startGesture(start);
      await tester.pump();
      await pointer.moveTo(Offset.lerp(start, end, 0.5)!);
      await tester.pump();
      await pointer.moveTo(end);
      await tester.pump();
      await pointer.up();
      await tester.pumpAndSettle();
      expect(engine.patcher.graph.cables, hasLength(cables + 1));
    }

    // The loudest reading of the master's left and right output, once what was
    // just changed has settled.
    (double, double) listen() {
      var (left, right) = (0.0, 0.0);
      for (var i = 0; i < 220; i++) {
        System.instance
          ..renderOffline(1)
          ..update();
        if (i < 20) continue;
        final l = Channel.master.peakLinearPost(output: 0);
        final r = Channel.master.peakLinearPost(output: 1);
        if (l > left) left = l;
        if (r > right) right = r;
      }
      return (left, right);
    }

    final sine = await create(const Offset(300, 80), '~sine 440');
    final gain = await create(const Offset(300, 220), '~* 0.5');
    final dac = await create(const Offset(300, 360), '~dac');
    expect(dac.inputs, hasLength(2), reason: 'left and right');
    await wire(sine, gain, 0);
    await wire(gain, dac, 0);

    await tester.tap(find.byKey(PatchPlacementBar.placeSelectKey));
    await tester.pumpAndSettle();
    await tester.tap(find.text('master').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(PatchPlacementBar.startStopKey));
    await tester.pumpAndSettle();
    // libyse sets a new sound up on a worker thread in wall-clock time, while
    // an offline render runs far ahead of it (#525).
    bool mounted() => gateway.isSourceReady(engine.patcher.instanceId);
    await waitUntilAsync(
      mounted,
      step: () async {
        System.instance
          ..renderOffline(1)
          ..update();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 1)),
        );
      },
      pause: Duration.zero,
    );
    expect(mounted(), isTrue, reason: 'joined the mix');

    final (left, silent) = listen();
    expect(left, greaterThan(0.05), reason: 'the left inlet plays left');
    expect(silent, lessThan(1e-4), reason: 'nothing is wired to the right');

    await wire(gain, dac, 1);
    final (both, right) = listen();
    expect(both, closeTo(left, 0.02 * left), reason: 'the left is no louder');
    expect(right, closeTo(left, 0.02 * left), reason: 'the right is as loud');

    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    await engine.dispose();
    project.dispose();
    settings.dispose();
    session.dispose();
  });
}
