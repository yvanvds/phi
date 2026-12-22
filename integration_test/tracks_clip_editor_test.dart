import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:phi/app.dart';
import 'package:phi/domain/midi/midi_note.dart';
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
import 'package:phi/surfaces/midi/piano_roll_editor.dart';
import 'package:phi/surfaces/midi/piano_roll_geometry.dart';
import 'package:phi/surfaces/midi/piano_roll_painter.dart';
import 'package:phi/surfaces/tracks/clip/slot_settings.dart';
import 'package:phi/surfaces/tracks/slots/clip_slot.dart';
import 'package:phi/surfaces/tracks/slots/slot_cell_view.dart';
import 'package:phi/surfaces/tracks/tracks_header.dart';

import '../test/domain/project/test_doubles/fake_app_settings_store.dart';
import '../test/domain/project/test_doubles/fake_journal_store.dart';
import '../test/domain/project/test_doubles/fake_project_directory_picker.dart';
import '../test/domain/project/test_doubles/fake_project_store.dart';
import '../test/engine/test_doubles/fake_midi_gateway.dart';
import '../test/engine/test_doubles/fake_patcher_gateway.dart';
import '../test/engine/test_doubles/fake_synth_gateway.dart';
import '../test/engine/test_doubles/fake_yse_gateway.dart';

/// The clip editor of the Tracks surface in the real app (issue #690): a note drawn
/// in one ghost turns up in the slot and the playback of the other track, and on
/// the MIDI surface. Notes are copied from one surface to the other. Storage and audio are in-memory fakes, and the test moves the
/// clock.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  EntityAddress addr(String dotted) => EntityAddress.parse(dotted);

  testWidgets('a note drawn in one ghost plays on both tracks', (tester) async {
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
          newLocationPath: '/projects/clip-editor.phi',
        ),
        autoStartProject: true,
      ),
    );
    await tester.pumpAndSettle();

    final lead = addr('track.lead');
    final second = addr('track.track_1');
    Finder cell(EntityAddress track, int row) =>
        find.byKey(SlotCellView.keyFor(SlotCell(track, row)));
    List<MidiNote> notes() => ClipDocument.sourceOf(
      project.registry.entityAt(addr('clip.phrase_a'))!.payload,
    )!.notes;

    Future<void> chord(LogicalKeyboardKey key) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(key);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
    }

    // The seeded clip is in `lead`. Ghost it onto a second track.
    await chord(LogicalKeyboardKey.digit8);
    await tester.tap(find.byKey(TracksHeader.addKey));
    await tester.pumpAndSettle();
    await tester.tap(find.text('add track'));
    await tester.pumpAndSettle();
    final drag = await tester.startGesture(tester.getCenter(cell(lead, 0)));
    await tester.pump();
    await drag.moveTo(tester.getCenter(cell(second, 0)));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await tester.pump();
    await drag.up();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await tester.pumpAndSettle();

    // The new ghost is open now. Only its own slot is transposed.
    expect(find.text('used in 2 slots'), findsOneWidget);
    await tester.enterText(
      find.descendant(
        of: find.byKey(SlotSettings.transposeKey),
        matching: find.byType(EditableText),
      ),
      '5',
    );
    await tester.pumpAndSettle();
    expect(
      [
        for (final track in [lead, second])
          TrackTree(project.registry)
              .trackAt(track)!
              .slots
              .nonNulls
              .single
              .transpose,
      ],
      [0, 5],
    );

    // Both play.
    final players = engine.tracks.players;
    final clock = patcher.clockNamed('domain.main')!;
    Future<void> goTo(double beat) async {
      clock.beatPosition = beat;
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 50));
    }

    for (final track in [lead, second]) {
      await tester.tap(
        find.descendant(
          of: cell(track, 0),
          matching: find.byKey(ClipSlot.launchKey),
        ),
      );
    }
    await tester.pump();
    final barOne = players.gridOf(addr('domain.main'))!.origin;
    await goTo(barOne + 5);
    expect(players.at(lead)!.playing, isNotNull);
    expect(players.at(second)!.playing, isNotNull);

    /// What the tracks play at [beat] of the clip.
    List<int> playedAt(double beat) => [
      for (final transport in midi.transports)
        if (transport.isPlaying)
          for (final event in transport.events)
            if ((event.startBeat - beat).abs() < 1e-6) event.pitch,
    ]..sort();

    final paint = find.descendant(
      of: find.byType(PianoRollEditor),
      matching: find.byWidgetPredicate(
        (widget) => widget is CustomPaint && widget.painter is PianoRollPainter,
      ),
    );
    PianoRollPainter painter() =>
        tester.widget<CustomPaint>(paint).painter! as PianoRollPainter;
    expect(painter().playhead, closeTo(5, 0.1));

    // Draw a note in the ghost on the second track.
    final before = notes().length;
    final area = tester.getRect(paint);
    final geometry = PianoRollGeometry(
      size: area.size,
      bars: 4,
      beatsPerBar: 4,
    );
    await tester.tapAt(
      area.topLeft + Offset(geometry.xForBeat(8.05), geometry.yForPitch(62)),
    );
    await goTo(barOne + 6);
    expect(notes(), hasLength(before + 1));
    expect((notes().last.pitch, notes().last.start), (62, 8));
    expect(playedAt(8), [62, 67]);
    expect(engine.midi.editor.clip.notes, notes());

    // The slot of the first track shows it, without the transpose.
    await tester.tap(cell(lead, 0));
    await goTo(barOne + 6.5);
    expect(painter().sourceNotes, notes());
    expect(painter().ghostNotes.last.pitch, 62);

    // One undo takes it out again, also on the MIDI surface. An edit there arrives here.
    await chord(LogicalKeyboardKey.keyZ);
    await goTo(barOne + 7);
    expect(notes(), hasLength(before));
    expect(playedAt(8), isEmpty);
    expect(engine.midi.editor.clip.notes, notes());
    engine.midi.editor.addNote(
      const MidiNote(pitch: 60, start: 12, duration: 1, velocity: 0.8),
    );
    await goTo(barOne + 7.5);
    expect(notes(), hasLength(before + 1));
    expect(playedAt(12), [60, 65]);
    expect(painter().sourceNotes, notes());

    // Notes copied here can be pasted on the MIDI surface (issue #724): after the
    // copied one, since it is the same clip.
    final copied = notes().last;
    final view = painter();
    final roll = PianoRollGeometry(
      size: tester.getSize(paint),
      bars: view.bars,
      beatsPerBar: view.beatsPerBar,
      pitches: view.pitches,
      view: view.view,
    );
    await tester.tapAt(
      tester.getTopLeft(paint) +
          Offset(roll.xForBeat(12.5), roll.yForPitch(copied.pitch)),
    );
    await goTo(barOne + 8);
    Future<void> ctrl(LogicalKeyboardKey key) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(key);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 50));
    }

    await ctrl(LogicalKeyboardKey.keyC);
    await ctrl(LogicalKeyboardKey.digit5);
    await tester.timedDragFrom(
      tester.getTopLeft(paint) + const Offset(20, 40),
      const Offset(30, 5),
      const Duration(milliseconds: 100),
    );
    await ctrl(LogicalKeyboardKey.keyV);
    expect(notes(), hasLength(before + 2));
    expect(notes().last, copied.copyWith(start: 13));
    expect(playedAt(13), [60, 65]);
    await ctrl(LogicalKeyboardKey.keyZ);
    expect(notes(), hasLength(before + 1));

    players.stopAll();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await engine.dispose();
    await midi.dispose();
    await yse.dispose();
    project.dispose();
    settings.dispose();
    session.dispose();
  });
}
