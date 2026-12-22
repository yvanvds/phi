import 'package:flutter/gestures.dart';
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
import 'package:phi/surfaces/tracks/master_column.dart';
import 'package:phi/surfaces/tracks/slots/clip_slot.dart';
import 'package:phi/surfaces/tracks/slots/slot_cell_view.dart';
import 'package:phi/surfaces/tracks/slots/slot_progress_painter.dart';
import 'package:phi/surfaces/tracks/slots/track_status_row.dart';
import 'package:phi/surfaces/tracks/track_column.dart';
import 'package:phi/surfaces/tracks/tracks_header.dart';

import '../test/domain/project/test_doubles/fake_app_settings_store.dart';
import '../test/domain/project/test_doubles/fake_journal_store.dart';
import '../test/domain/project/test_doubles/fake_project_directory_picker.dart';
import '../test/domain/project/test_doubles/fake_project_store.dart';
import '../test/engine/test_doubles/fake_midi_gateway.dart';
import '../test/engine/test_doubles/fake_patcher_gateway.dart';
import '../test/engine/test_doubles/fake_synth_gateway.dart';
import '../test/engine/test_doubles/fake_yse_gateway.dart';

/// The clip slots of the Tracks surface in the real app (issue #689): ghost the
/// starter clip onto a second track, launch both, see them play on the bar, and
/// make one unique. Then rename the clip, which the MIDI surface must follow.
/// Storage and audio are in-memory fakes, and the test moves the clock.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  EntityAddress addr(String dotted) => EntityAddress.parse(dotted);

  testWidgets('a ghosted clip plays on two tracks', (tester) async {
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
          newLocationPath: '/projects/slots.phi',
        ),
        autoStartProject: true,
      ),
    );
    await tester.pumpAndSettle();

    final lead = addr('track.lead');
    final second = addr('track.track_1');
    Finder cell(EntityAddress track, int row) =>
        find.byKey(SlotCellView.keyFor(SlotCell(track, row)));
    Finder inCell(EntityAddress track, int row, Finder what) =>
        find.descendant(of: cell(track, row), matching: what);
    Finder inColumn(EntityAddress track, Finder what) => find.descendant(
      of: find.byKey(TrackColumn.keyFor(track)),
      matching: what,
    );
    String clipOf(EntityAddress track) =>
        TrackTree(project.registry)
            .trackAt(track)!
            .slots
            .nonNulls
            .first
            .clip
            .name;

    Future<void> chord(LogicalKeyboardKey key) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(key);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
    }

    Future<void> pick(Finder slot, String item) async {
      await tester.tap(slot, buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      await tester.tap(find.text(item));
      await tester.pumpAndSettle();
    }

    // A second track, with a ghost of the clip on the first.
    await chord(LogicalKeyboardKey.digit8);
    await tester.tap(find.byKey(TracksHeader.addKey));
    await tester.pumpAndSettle();
    await tester.tap(find.text('add track'));
    await tester.pumpAndSettle();

    final drag = await tester.startGesture(tester.getCenter(cell(lead, 0)));
    await tester.pump();
    await drag.moveTo(tester.getCenter(cell(second, 1)));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await tester.pump();
    expect(find.text('ghost phrase_a'), findsOneWidget);
    await drag.up();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await tester.pumpAndSettle();
    expect(clipOf(second), 'phrase_a');
    for (final slot in [(lead, 0), (second, 1)]) {
      expect(
        inCell(slot.$1, slot.$2, find.byKey(ClipSlot.ghostKey)),
        findsOneWidget,
      );
    }

    // The first starts at once and sets the bar, the second waits for the next.
    final players = engine.tracks.players;
    final clock = patcher.clockNamed('domain.main')!;
    Future<void> goTo(double beat) async {
      clock.beatPosition = beat;
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 50));
    }

    await tester.tap(inCell(lead, 0, find.byKey(ClipSlot.launchKey)));
    await tester.pump();
    final barOne = players.gridOf(addr('domain.main'))!.origin;
    await goTo(barOne + 1.5);
    expect(players.at(lead)!.playing, isNotNull);
    await tester.tap(inCell(second, 1, find.byKey(ClipSlot.launchKey)));
    await tester.pump(const Duration(milliseconds: 50));
    expect(inColumn(second, find.text('→ phrase_a')), findsOneWidget);
    expect(
      midi.transports.map((transport) => transport.pendingPlayAt).nonNulls,
      [closeTo(barOne + 4, 1e-6)],
    );
    await goTo(barOne + 6);
    expect(players.at(lead)!.playing!.clip, players.at(second)!.playing!.clip);
    expect(inColumn(lead, find.text('2.3')), findsOneWidget);
    expect(inColumn(second, find.text('1.3')), findsOneWidget);

    // Between two beats only the line in the slot moves on (issue #747). In a hidden
    // tab nothing does, until it is shown again.
    double progress() => tester
        .widgetList<CustomPaint>(
          find.descendant(
            of: inCell(lead, 0, find.byKey(ClipSlot.progressKey)),
            matching: find.byType(CustomPaint),
          ),
        )
        .map((paint) => paint.painter)
        .whereType<SlotProgressPainter>()
        .single
        .fraction();
    expect(progress(), closeTo(6 / 16, 1e-6));
    await goTo(barOne + 6.5);
    expect(progress(), closeTo(6.5 / 16, 1e-6));
    expect(inColumn(lead, find.text('2.3')), findsOneWidget);
    await chord(LogicalKeyboardKey.digit7);
    await goTo(barOne + 7.5);
    await chord(LogicalKeyboardKey.digit8);
    expect(progress(), closeTo(7.5 / 16, 1e-6));
    expect(inColumn(lead, find.text('2.4')), findsOneWidget);
    expect(inColumn(second, find.text('1.4')), findsOneWidget);

    // The meters, the CPU load and the line move on. A screen reader gets nothing
    // new until the next beat (issue #748).
    void sound({required double level, required double load}) {
      yse
        ..masterPeakValue = level
        ..masterPeakOutputs = [level, level / 2]
        ..cpuLoadValue = load;
      for (final channel in yse.channels.values) {
        channel.peak = level;
      }
    }

    // The load stays under the 2.5 % that a screen reader hears as 3 %.
    sound(level: 0.3, load: 0.02);
    await goTo(barOne + 7.52);
    var updates = 0;
    void onUpdate() => updates++;
    final semantics = tester.binding.renderViews.single.owner!.semanticsOwner!
      ..addListener(onUpdate);
    for (var step = 0; step < 4; step++) {
      sound(level: 0.4 + step * 0.15, load: 0.021 + step * 0.001);
      await goTo(barOne + 7.55 + step * 0.05);
      expect(find.text('2.${1 + step} %'), findsOneWidget);
    }
    expect(updates, 0);
    sound(level: 0, load: 0.024);
    await goTo(barOne + 8.05);
    expect(updates, 1);
    semantics.removeListener(onUpdate);
    expect(
      tester
          .getSemantics(inColumn(lead, find.byKey(TrackStatusRow.positionKey)))
          .label,
      '3.1',
    );

    await pick(cell(second, 1), 'make unique');
    expect(clipOf(second), 'track_1_1');
    expect(find.byKey(ClipSlot.ghostKey), findsNothing);
    await goTo(barOne + 8.1);
    expect(players.at(second)!.playing!.clip, addr('clip.track_1_1'));

    await tester.tap(find.byKey(MasterColumn.stopAllKey));
    await tester.pumpAndSettle();
    expect(players.isPlaying.value, isFalse);
    expect(find.byKey(TrackStatusRow.positionKey), findsNothing);

    // The MIDI surface has phrase_a open. An edit there lands in the clip under
    // its new name, and after an undo under the old one.
    int notesIn(String clip) => ClipDocument.sourceOf(
      project.registry.entityAt(addr('clip.$clip'))!.payload,
    )!.notes.length;
    void addNote() => engine.midi.editor.addNote(
      const MidiNote(pitch: 60, start: 0, duration: 1, velocity: 0.8),
    );

    final before = notesIn('phrase_a');
    await pick(cell(lead, 0), 'rename clip');
    await tester.enterText(inCell(lead, 0, find.byType(EditableText)), 'Verse');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(clipOf(lead), 'verse');
    addNote();
    expect(notesIn('verse'), before + 1);
    await chord(LogicalKeyboardKey.keyZ);
    expect(clipOf(lead), 'phrase_a');
    addNote();
    expect(notesIn('phrase_a'), before + 2);

    // The keys work on the slots only while they are in view.
    await tester.tap(cell(lead, 0));
    await tester.pumpAndSettle();
    await chord(LogicalKeyboardKey.digit7);
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.pumpAndSettle();
    expect(clipOf(lead), 'phrase_a');

    expect(tester.takeException(), isNull);
    await engine.dispose();
    await midi.dispose();
    await yse.dispose();
    project.dispose();
    settings.dispose();
    session.dispose();
  });
}
