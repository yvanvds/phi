import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:phi/app.dart';
import 'package:phi/design/widgets/channel_strip/channel_strip.dart';
import 'package:phi/domain/project/app_settings/app_settings_controller.dart';
import 'package:phi/domain/project/lifecycle/project_controller.dart';
import 'package:phi/domain/project/registry_seed.dart';
import 'package:phi/domain/project/store/registry_codecs.dart';
import 'package:phi/domain/session/session_state.dart';
import 'package:phi/domain/state_machine/slices/state_slice_category.dart';
import 'package:phi/domain/state_machine/state_transition.dart';
import 'package:phi/domain/state_machine/store/state_seed.dart';
import 'package:phi/domain/tracks/track_seed.dart';
import 'package:phi/engine/bridge/code_evaluator_factory.dart';
import 'package:phi/engine/bridge/registry_mirror_factory.dart';
import 'package:phi/engine/engine.dart';
import 'package:phi/shell/left_rail/rail_button.dart';
import 'package:phi/shell/left_rail/surface_id.dart';
import 'package:phi/shell/right_inspector/state_inspector_panel.dart';
import 'package:phi/surfaces/state/state_canvas.dart';
import 'package:phi/surfaces/tracks/track_column.dart';

import '../test/domain/project/test_doubles/fake_app_settings_store.dart';
import '../test/domain/project/test_doubles/fake_journal_store.dart';
import '../test/domain/project/test_doubles/fake_project_directory_picker.dart';
import '../test/domain/project/test_doubles/fake_project_store.dart';
import '../test/engine/test_doubles/fake_code_evaluator.dart';
import '../test/engine/test_doubles/fake_yse_gateway.dart';

/// Live code hears where a fader is while it is dragged, and when a state recalls
/// a volume, in the real app (issue #722). The bundled engine has no Python, so a
/// [FakeCodeEvaluator] hears what it would run; what the `phi` library does with
/// that is in `python/tests/test_track.py`.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('code knows the fader of a drag and of a state', (tester) async {
    tester.view.physicalSize = const Size(1600, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final yse = FakeYseGateway();
    final python = FakeCodeEvaluator();
    final evaluator = buildCodeEvaluator(pythonEnabled: true, python: python);
    final engine = PhiEngine(
      yse,
      registryMirror: buildRegistryMirror(evaluator, pythonEnabled: true),
      liveCodeLibrary: liveCodeLibraryOf(evaluator),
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
        codeEvaluator: evaluator,
        directoryPicker: FakeProjectDirectoryPicker(
          newLocationPath: '/projects/volume.phi',
        ),
        autoStartProject: true,
      ),
    );
    await tester.pumpAndSettle();

    final strip = engine.tracks.stripAt(leadTrackAddress)!;
    List<String> volumes() => [
      for (final call in python.calls)
        if (call.startsWith("phi._sync_volume('track.lead', ")) call,
    ];
    String pushOf(double volume) => "phi._sync_volume('track.lead', $volume)";

    Future<void> show(SurfaceId surface) async {
      await tester.tap(
        find.byWidgetPredicate(
          (w) => w is RailButton && w.label == surface.label,
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> tapState(String name) async {
      await tester.tap(
        find.descendant(
          of: find.byType(StateCanvas),
          matching: find.text(name),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }

    // --- Verse holds the volume the track has now ----------------------------
    final recalled = strip.volume;
    await show(SurfaceId.state);
    await tester.tap(find.text('INSPECTOR'));
    await tester.pumpAndSettle();
    await tapState('verse');
    await tester.tap(
      find.byKey(StateInspectorPanel.captureKey(StateSliceCategory.mix)),
    );
    await tester.pumpAndSettle();
    expect(volumes(), isEmpty);

    // --- A drag, held still before it is released ----------------------------
    await show(SurfaceId.tracks);
    final drag = await tester.startGesture(
      tester.getCenter(
        find.descendant(
          of: find.byKey(TrackColumn.keyFor(leadTrackAddress)),
          matching: find.byKey(ChannelStrip.faderHitAreaKey),
        ),
      ),
    );
    const steps = 40;
    for (var step = 0; step < steps; step++) {
      await drag.moveBy(const Offset(0, 1));
    }
    await tester.pump(const Duration(milliseconds: 200));
    final dragged = strip.volume;
    expect(dragged, isNot(recalled));
    expect(strip.payload.volume, recalled, reason: 'not saved yet');
    expect(volumes().last, pushOf(dragged));
    expect(volumes().length, lessThan(steps ~/ 2));

    await drag.up();
    await tester.pumpAndSettle();
    expect(strip.payload.volume, dragged);
    expect(python.calls.last, startsWith("phi._sync_track('track.lead'"));

    // --- The state brings the old volume back --------------------------------
    python.calls.clear();
    await show(SurfaceId.state);
    engine.stateMachine.toggleArmed(
      StateTransition(source: introStateAddress, target: verseStateAddress),
    );
    await tester.pump(const Duration(milliseconds: 100));
    await tapState('verse');
    expect(engine.stateMachine.activeStateAddress, verseStateAddress);
    expect(strip.volume, recalled);
    expect(strip.payload.volume, dragged, reason: 'a state saves nothing');
    expect(volumes(), [pushOf(recalled)]);

    await engine.dispose();
    await evaluator.dispose();
    await yse.dispose();
    project.dispose();
    settings.dispose();
    session.dispose();
  });
}
