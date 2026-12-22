import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:phi/app.dart';
import 'package:phi/design/widgets/channel_strip/channel_strip.dart';
import 'package:phi/domain/midi/midi_clip.dart';
import 'package:phi/domain/midi/store/clip_document.dart';
import 'package:phi/domain/project/app_settings/app_settings_controller.dart';
import 'package:phi/domain/project/entity_address.dart';
import 'package:phi/domain/project/lifecycle/project_controller.dart';
import 'package:phi/domain/project/registry_seed.dart';
import 'package:phi/domain/project/store/registry_codecs.dart';
import 'package:phi/domain/session/session_state.dart';
import 'package:phi/domain/tracks/edit/slot_cell.dart';
import 'package:phi/domain/tracks/track_tree.dart';
import 'package:phi/engine/engine.dart';
import 'package:phi/engine/state/tracks/synth_track_instrument.dart';
import 'package:phi/shell/top_toolbar/metronome_control.dart';
import 'package:phi/surfaces/tracks/slots/clip_slot.dart';
import 'package:phi/surfaces/tracks/slots/empty_slot.dart';
import 'package:phi/surfaces/tracks/slots/slot_cell_view.dart';
import 'package:phi/surfaces/tracks/track_column.dart';

import '../test/domain/project/test_doubles/fake_app_settings_store.dart';
import '../test/domain/project/test_doubles/fake_journal_store.dart';
import '../test/domain/project/test_doubles/fake_project_directory_picker.dart';
import '../test/domain/project/test_doubles/fake_project_store.dart';
import '../test/engine/test_doubles/fake_midi_gateway.dart';
import '../test/engine/test_doubles/fake_patcher_gateway.dart';
import '../test/engine/test_doubles/fake_synth_gateway.dart';
import '../test/engine/test_doubles/fake_yse_gateway.dart';

/// Recording on the Tracks surface in the real app (issue #693): arm the starter
/// track, play it, record two notes into an empty slot, and hear them come back.
/// The MIDI input, storage and audio are in-memory fakes, and the test moves the
/// clock.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  EntityAddress addr(String dotted) => EntityAddress.parse(dotted);

  testWidgets('two notes are recorded into an empty slot and play back', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 1000);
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
          newLocationPath: '/projects/recording.phi',
        ),
        autoStartProject: true,
      ),
    );
    await tester.pumpAndSettle();

    final lead = addr('track.lead');
    final cell = find.byKey(SlotCellView.keyFor(SlotCell(lead, 2)));
    Finder inCell(Key key) =>
        find.descendant(of: cell, matching: find.byKey(key));
    final player = engine.tracks.players.at(lead)!;
    final synth =
        (engine.tracks.instruments.at(lead)! as SynthTrackInstrument).synth
            as FakeMaterialisedSynth;
    final clock = patcher.clockNamed('domain.main')!;

    Future<void> goTo(double beat) async {
      clock.beatPosition = beat;
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 50));
    }

    Future<void> play(int note, double from, double to) async {
      await goTo(from);
      midi.emitNoteOn('keys', note, 100);
      await tester.pump();
      expect(synth.heldNotes, {note});
      await goTo(to);
      midi.emitNoteOff('keys', note);
      await tester.pump();
      expect(synth.heldNotes, isEmpty);
    }

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.digit8);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();

    // An armed track plays from the input, and the click follows its domain.
    expect(inCell(EmptySlot.recordKey), findsNothing);
    await tester.tap(
      find.descendant(
        of: find.byKey(TrackColumn.keyFor(lead)),
        matching: find.byKey(ChannelStrip.armButtonKey),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('click · main'), findsOneWidget);
    await tester.tap(find.byKey(MetronomeControl.toggleKey));
    await tester.pump();
    await play(72, 0.1, 0.2);

    // Record into the empty slot, from the first bar.
    await tester.tap(inCell(EmptySlot.recordKey));
    await tester.pump();
    final start = player.lastDeck!.start;
    final slot = player.lastDeck!.slot;
    await play(60, start + 1, start + 1.5);
    expect(engine.tracks.recorder.isRecording, isTrue);
    await play(64, start + 2.25, start + 3);
    await tester.tap(inCell(ClipSlot.recordKey));
    await tester.pump();
    expect(engine.tracks.recorder.slot, isNull);

    MidiClip clip() =>
        ClipDocument.sourceOf(project.registry.entityAt(slot.clip)!.payload)!;
    expect(TrackTree(project.registry).trackAt(lead)!.rowOf(slot.id), 2);
    expect(
      [
        for (final note in clip().notes)
          (note.pitch, note.start, note.duration),
      ],
      [
        (60, closeTo(1, 1e-6), closeTo(0.5, 1e-6)),
        (64, closeTo(2.25, 1e-6), closeTo(0.75, 1e-6)),
      ].map(
        (note) => isA<(double, double, double)>()
            .having((n) => n.$1, 'pitch', note.$1)
            .having((n) => n.$2, 'start', note.$2)
            .having((n) => n.$3, 'duration', note.$3),
      ),
    );
    expect(project.isDirty.value, isTrue);

    // It plays on: the next time round, the notes are in what the track plays.
    await goTo(start + clip().totalBeats + 0.5);
    expect(player.playing?.id, slot.id);
    expect(player.position.value, closeTo(0.5, 1e-3));
    final playing = midi.transports.singleWhere(
      (transport) =>
          transport.isPlaying && transport.connectedSynths.contains(synth),
    );
    expect(playing.originBeat, start);
    expect([for (final event in playing.events) event.pitch], [60, 64]);

    // Panic stops the track, the click and the notes. The track stays armed.
    midi.emitNoteOn('keys', 67, 100);
    await tester.pump();
    expect(synth.heldNotes, {67});
    engine.panic();
    await tester.pumpAndSettle();
    expect(synth.heldNotes, isEmpty);
    expect(player.playing, isNull);
    expect(engine.metronome.enabled, isFalse);
    expect(engine.tracks.input.armed, lead);

    expect(tester.takeException(), isNull);
    await engine.dispose();
    await midi.dispose();
    await yse.dispose();
    project.dispose();
    settings.dispose();
    session.dispose();
  });
}
