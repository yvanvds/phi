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
import 'package:phi/engine/engine.dart';
import 'package:phi/surfaces/midi/piano_roll_editor.dart';
import 'package:phi/surfaces/midi/piano_roll_geometry.dart';
import 'package:phi/surfaces/midi/piano_roll_painter.dart';
import 'package:phi/surfaces/tracks/slots/slot_cell_view.dart';

import '../test/domain/project/test_doubles/fake_app_settings_store.dart';
import '../test/domain/project/test_doubles/fake_journal_store.dart';
import '../test/domain/project/test_doubles/fake_project_directory_picker.dart';
import '../test/domain/project/test_doubles/fake_project_store.dart';
import '../test/engine/test_doubles/fake_midi_gateway.dart';
import '../test/engine/test_doubles/fake_patcher_gateway.dart';
import '../test/engine/test_doubles/fake_synth_gateway.dart';
import '../test/engine/test_doubles/fake_yse_gateway.dart';

/// Notes far from middle C in the piano roll of the real app (issue #723): seen,
/// moved and added in the clip editor of the Tracks surface and on the MIDI surface.
/// Storage and audio are in-memory fakes.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  EntityAddress addr(String dotted) => EntityAddress.parse(dotted);

  testWidgets('notes at 36 and 96 can be moved on both surfaces', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final yse = FakeYseGateway();
    final midi = FakeMidiGateway();
    final engine = PhiEngine(
      yse,
      midiGateway: midi,
      synthGateway: FakeSynthGateway(),
      patcherGateway: FakePatcherGateway(),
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
          newLocationPath: '/projects/roll-pitches.phi',
        ),
        autoStartProject: true,
      ),
    );
    await tester.pumpAndSettle();

    // The seeded clip, with a low and a high note at the end.
    final address = addr('clip.phrase_a');
    List<MidiNote> notes() =>
        ClipDocument.sourceOf(project.registry.entityAt(address)!.payload)!
            .notes;
    final seeded = notes().length;
    for (final (pitch, start) in [(36.0, 10.0), (96.0, 13.0)]) {
      engine.midi.editor.addNote(
        MidiNote(pitch: pitch, start: start, duration: 2, velocity: 0.8),
      );
    }
    await tester.pumpAndSettle();
    List<double> added() => [
      for (final note in notes().skip(seeded)) note.pitch,
    ];
    expect(added(), [36, 96]);

    final paint = find.descendant(
      of: find.byType(PianoRollEditor),
      matching: find.byWidgetPredicate(
        (widget) => widget is CustomPaint && widget.painter is PianoRollPainter,
      ),
    );
    PianoRollGeometry geometry() {
      final painter =
          tester.widget<CustomPaint>(paint).painter! as PianoRollPainter;
      return PianoRollGeometry(
        size: tester.getSize(paint),
        bars: painter.bars,
        beatsPerBar: painter.beatsPerBar,
        pitches: painter.pitches,
        view: painter.view,
      );
    }

    Offset at(double pitch, double beat) =>
        tester.getTopLeft(paint) +
        Offset(geometry().xForBeat(beat), geometry().yForPitch(pitch));

    Future<void> drag(Offset from, Offset to) async {
      final gesture = await tester.startGesture(
        from,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      await gesture.moveTo(to);
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
    }

    Future<void> openSurface(LogicalKeyboardKey digit) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(digit);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
    }

    // In the low detail area of the Tracks surface the clip opens on all its notes.
    await openSurface(LogicalKeyboardKey.digit8);
    await tester.tap(
      find.byKey(SlotCellView.keyFor(SlotCell(addr('track.lead'), 0))),
    );
    await tester.pumpAndSettle();
    expect(geometry().visiblePitches.low, lessThanOrEqualTo(36));
    expect(geometry().visiblePitches.high, greaterThanOrEqualTo(96));
    await drag(at(36, 11), at(43, 11));
    expect(added(), [43, 96]);

    // The wheel goes on to the highest pitch.
    final pointer = TestPointer(9, PointerDeviceKind.mouse)
      ..hover(tester.getCenter(paint));
    for (var i = 0; i < 20; i++) {
      await tester.sendEventToBinding(pointer.scroll(const Offset(0, -100)));
      await tester.pump();
    }
    expect(geometry().visiblePitches.high, 127);
    await tester.tapAt(at(127, 8.1));
    await tester.pumpAndSettle();
    expect(added(), [43, 96, 127]);

    // The MIDI surface has the same notes at the same pitches.
    await openSurface(LogicalKeyboardKey.digit5);
    await drag(at(96, 14), at(99, 14));
    expect(added(), [43, 99, 127]);

    expect(tester.takeException(), isNull);
    await engine.dispose();
    await midi.dispose();
    await yse.dispose();
    project.dispose();
    settings.dispose();
    session.dispose();
  });
}
