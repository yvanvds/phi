import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:phi/app.dart';
import 'package:phi/domain/project/app_settings/app_settings_controller.dart';
import 'package:phi/domain/project/commands/create_entity_command.dart';
import 'package:phi/domain/project/entity_address.dart';
import 'package:phi/domain/project/lifecycle/project_controller.dart';
import 'package:phi/domain/project/registry_seed.dart';
import 'package:phi/domain/project/store/registry_codecs.dart';
import 'package:phi/domain/project/undo_scope.dart';
import 'package:phi/domain/session/session_state.dart';
import 'package:phi/domain/state_machine/slices/state_slice_category.dart';
import 'package:phi/domain/state_machine/state_transition.dart';
import 'package:phi/domain/state_machine/store/state_seed.dart';
import 'package:phi/domain/tracks/edit/slot_commands.dart';
import 'package:phi/domain/tracks/edit/slot_location.dart';
import 'package:phi/domain/tracks/track_seed.dart';
import 'package:phi/engine/bridge/bus_tap.dart';
import 'package:phi/engine/engine.dart';
import 'package:phi/shell/left_rail/rail_button.dart';
import 'package:phi/shell/left_rail/surface_id.dart';
import 'package:phi/shell/right_inspector/state_inspector_panel.dart';
import 'package:phi/surfaces/state/state_canvas.dart';

import '../test/domain/project/test_doubles/fake_app_settings_store.dart';
import '../test/domain/project/test_doubles/fake_journal_store.dart';
import '../test/domain/project/test_doubles/fake_project_directory_picker.dart';
import '../test/domain/project/test_doubles/fake_project_store.dart';
import '../test/engine/test_doubles/fake_midi_gateway.dart';
import '../test/engine/test_doubles/fake_patcher_gateway.dart';
import '../test/engine/test_doubles/fake_synth_gateway.dart';
import '../test/engine/test_doubles/fake_yse_gateway.dart';

/// Two states in which the same clip plays on different tracks, in the real app
/// (issue #695): capture each in the inspector, fire between them on the canvas,
/// then move the slot, and empty it. Last, a track that code plays on is left out
/// of a capture (#739). Storage and audio are in-memory fakes. Slots
/// are launched and edited through the engine and the project: the Tracks surface
/// has none before #689.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('states bring back which track plays a ghosted clip', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final yse = FakeYseGateway();
    final midi = FakeMidiGateway();
    final patcher = FakePatcherGateway();
    final engine = PhiEngine(
      yse,
      midiGateway: midi,
      synthGateway: FakeSynthGateway(),
      patcherGateway: patcher,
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
          newLocationPath: '/projects/slots.phi',
        ),
        autoStartProject: true,
      ),
    );
    await tester.pumpAndSettle();

    // --- A second track with a ghost of the seeded clip ----------------------
    final registry = project.registry;
    final edits = UndoScope(id: 'test', recordCommand: project.recordCommand);
    final lead = leadTrackAddress;
    final bass = EntityAddress.parse('track.bass');
    final players = engine.tracks.players;
    final slot = players.at(lead)!.track.slots.nonNulls.single;
    edits
      ..run(
        CreateEntityCommand(
          registry,
          bass,
          payload: leadTrack(clip: slot.clip),
        ),
      )
      ..run(SlotCommands(registry).placeClip(lead, 1, slot.clip));
    final onLead = SlotLocation(lead, slot.id);
    final onBass = SlotLocation(
      bass,
      players.at(bass)!.track.slots.nonNulls.single.id,
    );

    final sm = engine.stateMachine
      ..connect(verseStateAddress, introStateAddress);

    await tester.tap(
      find.byWidgetPredicate(
        (w) => w is RailButton && w.label == SurfaceId.state.label,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('INSPECTOR'));
    await tester.pumpAndSettle();

    Future<void> tapState(String name) async {
      await tester.tap(
        find.descendant(
          of: find.byType(StateCanvas),
          matching: find.text(name),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }

    Future<void> captureSlots() async {
      await tester.tap(
        find.byKey(StateInspectorPanel.captureKey(StateSliceCategory.slots)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }

    /// Lets a bar go by on the published clock.
    Future<void> aBarLater() async {
      patcher.clockNamed('domain.main')!.beatPosition += 4;
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));
    }

    /// Arms the transition to [target] and clicks its state.
    Future<void> fire(EntityAddress source, EntityAddress target) async {
      sm.toggleArmed(StateTransition(source: source, target: target));
      await tester.pump(const Duration(milliseconds: 100));
      await tapState(target.name);
      expect(sm.activeStateAddress, target);
    }

    void expectPlaying({String? lead, String? bass}) {
      expect(players.at(onLead.track)!.playing?.id, lead, reason: 'lead');
      expect(players.at(onBass.track)!.playing?.id, bass, reason: 'bass');
    }

    // --- Capture: intro has the clip on lead, verse on bass ------------------
    expect(players.launch([onLead]), isEmpty);
    await aBarLater();
    expectPlaying(lead: onLead.slotId);
    await tapState('intro');
    await captureSlots();
    expect(find.text('lead · ${slot.clip.name}'), findsOneWidget);
    expect(find.text('bass · stopped'), findsOneWidget);

    players
      ..launch([onBass])
      ..stop(lead);
    await aBarLater();
    expectPlaying(bass: onBass.slotId);
    await tapState('verse');
    await captureSlots();
    expect(find.text('lead · stopped'), findsOneWidget);
    expect(find.text('bass · ${slot.clip.name}'), findsOneWidget);

    // --- Fire between them: the switch waits for the bar ---------------------
    await fire(verseStateAddress, introStateAddress);
    expectPlaying(bass: onBass.slotId);
    expect(players.at(lead)!.queued?.id, onLead.slotId);
    await aBarLater();
    expectPlaying(lead: onLead.slotId);

    await fire(introStateAddress, verseStateAddress);
    await aBarLater();
    expectPlaying(bass: onBass.slotId);
    expect(engine.lastStateNotice.value, isNull);

    // --- The slot moves to lead, and verse follows it ------------------------
    await fire(verseStateAddress, introStateAddress);
    await aBarLater();
    edits.run(SlotCommands(registry).moveSlot(onBass, lead, 2)!);
    final moved = players.at(lead)!.track.slots[2]!.id;
    await fire(introStateAddress, verseStateAddress);
    await aBarLater();
    expectPlaying(lead: moved);

    // --- A slot that is gone is a notice, and the track plays on -------------
    await fire(verseStateAddress, introStateAddress);
    await aBarLater();
    edits.run(SlotCommands(registry).emptySlot(SlotLocation(lead, moved)));
    await fire(introStateAddress, verseStateAddress);
    await aBarLater();
    expectPlaying(lead: onLead.slotId);
    expect(
      engine.lastStateNotice.value!.message,
      contains('track.lead#$moved'),
    );
    expect(find.textContaining('track.lead#$moved'), findsOneWidget);

    // --- And again on the next entry, after a clean one (#720) ---------------
    await fire(verseStateAddress, introStateAddress);
    await aBarLater();
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.textContaining('track.lead#$moved'), findsNothing);
    await fire(introStateAddress, verseStateAddress);
    expect(find.textContaining('track.lead#$moved'), findsOneWidget);

    // --- A clip from code, not as the slot has it: capture leaves lead out ---
    yse.busTap.publish(
      'phi.ctl.track.lead.play',
      BusString('${slot.clip} transpose=7'),
    );
    await tester.pump(const Duration(milliseconds: 100));
    await aBarLater();
    final fromCode = players.at(lead)!.playing!;
    expect(fromCode.transpose, 7);
    expect(find.textContaining('lead · '), findsOneWidget);
    await captureSlots();
    expect(find.textContaining('lead · '), findsNothing);
    expect(find.text('bass · stopped'), findsNothing, reason: 'has no slots');

    // Entering that state does not touch the track.
    await fire(verseStateAddress, introStateAddress);
    players.cancel(lead); // intro does have an entry for it
    await aBarLater();
    expect(players.at(lead)!.playing, fromCode);
    await fire(introStateAddress, verseStateAddress);
    expect(players.at(lead)!.isStopping, isFalse);
    expect(players.at(lead)!.queued, isNull);
    await aBarLater();
    expect(players.at(lead)!.playing, fromCode);

    players.stopAll();
    await tester.pumpAndSettle();
    edits.dispose();
    await engine.dispose();
    await midi.dispose();
    await yse.dispose();
    project.dispose();
    settings.dispose();
    session.dispose();
  });
}
