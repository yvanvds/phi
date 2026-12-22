import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phi/domain/midi/midi_clip.dart';
import 'package:phi/domain/midi/midi_note.dart';
import 'package:phi/domain/midi/smf/smf_reader.dart';
import 'package:phi/domain/midi/smf/smf_writer.dart';
import 'package:phi/domain/session/session_state.dart';
import 'package:phi/domain/tracks/edit/slot_cell.dart';
import 'package:phi/domain/tracks/launch_quantisation.dart';
import 'package:phi/domain/tracks/track_slot.dart';
import 'package:phi/domain/tracks/track_tree.dart';
import 'package:phi/engine/state/tracks/note_preview.dart';
import 'package:phi/engine/state/tracks/synth_track_instrument.dart';
import 'package:phi/engine/state/tracks/tracks_controller.dart';
import 'package:phi/engine/state/tracks/tracks_detail.dart';
import 'package:phi/surfaces/midi/clip_transport_row.dart';
import 'package:phi/surfaces/midi/piano_roll_editor.dart';
import 'package:phi/surfaces/midi/piano_roll_geometry.dart';
import 'package:phi/surfaces/midi/piano_roll_painter.dart';
import 'package:phi/surfaces/tracks/clip/clip_detail.dart';
import 'package:phi/surfaces/tracks/clip/slot_clip_view.dart';
import 'package:phi/surfaces/tracks/clip/slot_settings.dart';
import 'package:phi/surfaces/tracks/detail_header.dart';
import 'package:phi/surfaces/tracks/slots/slot_cell_view.dart';
import 'package:phi/surfaces/tracks/tracks_detail_area.dart';
import 'package:phi/surfaces/tracks/tracks_surface.dart';

import '../../domain/tracks/track_fixtures.dart';
import '../../engine/state/tracks/track_players_rig.dart';
import '../../engine/test_doubles/fake_synth_gateway.dart';
import '../midi/fake_midi_file_io.dart';
import '../patcher/test_support/desktop_file_drag.dart';

/// The clip editor in the detail area (issue #690): `bass` has the clips `a`, `b`
/// and `c`. `keys` has only `c`, an octave up in its slot and a fifth up by a
/// device.
void main() {
  late TrackPlayersRig rig;
  late SessionState session;
  late TracksController controller;
  late FakeMidiFileIo files;
  late List<String> notices;

  setUp(() {
    rig = TrackPlayersRig()
      ..add('bass', TrackPlayersRig.track())
      ..add(
        'keys',
        TrackPlayersRig.track(
          midi: [transposeDevice(7)],
          slots: [TrackPlayersRig.slot('c', transpose: 3)],
        ),
      );
    session = SessionState();
    controller = TracksController(
      registry: rig.registry,
      live: rig.engine.tracks,
    );
    files = FakeMidiFileIo();
    notices = [];
  });

  tearDown(() async {
    controller.dispose();
    session.dispose();
    await rig.dispose();
  });

  Future<void> pumpSurface(
    WidgetTester tester, {
    Size size = const Size(1200, 800),
    bool visible = true,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // What still sounds has a timer.
    addTearDown(rig.engine.tracks.panic);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: IndexedStack(
            index: visible ? 0 : 1,
            children: [
              TracksSurface(
                engine: rig.engine,
                session: session,
                controller: controller,
                midiFileIo: files,
                onNotice: notices.add,
              ),
              const SizedBox(),
            ],
          ),
        ),
      ),
    );
  }

  SlotCell cell(String track, int row) => SlotCell(addr('track.$track'), row);
  Finder cellAt(String track, int row) =>
      find.byKey(SlotCellView.keyFor(cell(track, row)));

  Future<void> select(WidgetTester tester, String track, int row) async {
    await tester.tap(cellAt(track, row));
    await tester.pumpAndSettle();
  }

  TrackSlot slot(String track, [int row = 0]) =>
      TrackTree(rig.registry).trackAt(addr('track.$track'))!.slots[row]!;
  MidiClip clip(String name) => controller.clipAt(addr('clip.$name'))!;
  List<double> pitches(String name) => [
    for (final note in clip(name).notes) note.pitch,
  ];

  Finder paintOf() => find.descendant(
    of: find.byType(PianoRollEditor),
    matching: find.byWidgetPredicate(
      (widget) => widget is CustomPaint && widget.painter is PianoRollPainter,
    ),
  );
  PianoRollPainter painter(WidgetTester tester) =>
      tester.widget<CustomPaint>(paintOf()).painter! as PianoRollPainter;
  List<double> dimPitches(WidgetTester tester) => [
    for (final note in painter(tester).ghostNotes) note.pitch,
  ];
  Offset at(WidgetTester tester, double pitch, double beat) {
    final rect = tester.getRect(paintOf());
    final source = controller.clipEditor!.clip;
    final geometry = PianoRollGeometry(
      size: rect.size,
      bars: source.bars,
      beatsPerBar: source.beatsPerBar,
      pitches: painter(tester).pitches,
      view: painter(tester).view,
    );
    return rect.topLeft +
        Offset(geometry.xForBeat(beat), geometry.yForPitch(pitch));
  }

  Finder fieldIn(Key key) =>
      find.descendant(of: find.byKey(key), matching: find.byType(TextField));

  Uint8List midiFile(double pitch) => const SmfWriter().write(
    MidiClip(
      notes: [MidiNote(pitch: pitch, start: 0, duration: 1, velocity: 0.8)],
      bars: 1,
    ),
  );

  testWidgets('selecting a slot opens its clip', (tester) async {
    await pumpSurface(tester);
    expect(find.byType(SlotClipView), findsNothing);
    await select(tester, 'keys', 0);
    expect(find.byType(SlotClipView), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(DetailHeader.nameKey)).data,
      'keys · c',
    );

    await tester.tap(find.byKey(DetailHeader.keyFor(TracksDetail.devices)));
    await tester.pumpAndSettle();
    expect(find.byType(SlotClipView), findsNothing);
    expect(find.text('MIDI EFFECTS'), findsOneWidget);
    expect(controller.selected!.name, 'keys');

    // A closed area opens on a tab, and for another slot.
    await tester.tap(find.byKey(TracksDetailArea.toggleKey));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(DetailHeader.keyFor(TracksDetail.clip)));
    await tester.pumpAndSettle();
    expect(find.byType(SlotClipView), findsOneWidget);
    await tester.tap(find.byKey(TracksDetailArea.toggleKey));
    await tester.pumpAndSettle();
    await select(tester, 'bass', 1);
    expect(find.byType(SlotClipView), findsOneWidget);
  });

  testWidgets('an edit is one step, for every slot on the clip', (
    tester,
  ) async {
    await pumpSurface(tester);
    await select(tester, 'bass', 2);
    await tester.tapAt(at(tester, 70, 2));
    await tester.pumpAndSettle();
    expect(pitches('c'), [64, 70]);
    expect(painter(tester).sourceNotes, hasLength(2));

    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.pumpAndSettle();
    expect(pitches('c'), [64]);
    expect(slot('bass', 2).clip, addr('clip.c'), reason: 'the roll has focus');
    controller.undoScope
      ..undo()
      ..undo();
    await tester.pumpAndSettle();
    expect(pitches('c'), [64]);
    expect(painter(tester).sourceNotes, hasLength(1));
  });

  testWidgets('notes can be copied from one clip to another', (tester) async {
    Future<void> ctrl(LogicalKeyboardKey key) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(key);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
    }

    await pumpSurface(tester);
    await select(tester, 'bass', 2);
    await tester.tapAt(at(tester, 70, 2));
    await tester.pumpAndSettle();
    final copied = clip('c').notes.last;
    await ctrl(LogicalKeyboardKey.keyC);

    // While the slots have the focus, the keys are not for the notes.
    await select(tester, 'bass', 0);
    final before = clip('a').notes.toList();
    await ctrl(LogicalKeyboardKey.keyV);
    expect(clip('a').notes, before);

    // A drag over nothing gives the roll the focus.
    await tester.dragFrom(at(tester, 72, 2.5), const Offset(30, 5));
    await tester.pumpAndSettle();
    await ctrl(LogicalKeyboardKey.keyV);
    expect(clip('a').notes, [...before, copied]);
    expect(controller.clipEditor!.selection, {before.length});

    await ctrl(LogicalKeyboardKey.keyX);
    expect(clip('a').notes, before);
    controller.undoScope
      ..undo()
      ..undo();
    await tester.pumpAndSettle();
    expect(clip('a').notes, before);
    expect(clip('c').notes.last, copied);
  });

  testWidgets('behind the notes is what the selected track plays', (
    tester,
  ) async {
    await pumpSurface(tester);
    await select(tester, 'bass', 2);
    expect(dimPitches(tester), [64]);
    await select(tester, 'keys', 0);
    expect(painter(tester).sourceNotes.single.pitch, 64);
    expect(dimPitches(tester), [74]);

    rig.change(
      'keys',
      TrackPlayersRig.track(slots: [TrackPlayersRig.slot('c', transpose: -2)]),
    );
    await tester.pumpAndSettle();
    expect(dimPitches(tester), [62]);
  });

  testWidgets('a clicked note is heard on the track, as that plays it', (
    tester,
  ) async {
    await pumpSurface(tester);
    await select(tester, 'keys', 0);
    final synth =
        (rig.engine.tracks.instruments.at(addr('track.keys'))!
                    as SynthTrackInstrument)
                .synth
            as FakeMaterialisedSynth;
    await tester.tapAt(at(tester, 64, 0.5));
    await tester.pump();
    // Three up by the slot and seven by the device.
    expect(synth.heldNotes, {74});
    await tester.pump(NotePreview.hold);
    expect(synth.heldNotes, isEmpty);
    await tester.pumpAndSettle();
  });

  testWidgets('notes that are being recorded are dim until they are saved', (
    tester,
  ) async {
    await pumpSurface(tester);
    await select(tester, 'bass', 0);
    controller.toggleRecording(cell('bass', 0));
    rig.go(1);
    rig.engine.tracks.recorder.noteOn(67, 1);
    rig.go(2);
    rig.engine.tracks.recorder.noteOff(67);
    await tester.pump();
    expect(pitches('a'), [60]);
    expect(dimPitches(tester), [60, 67]);

    controller.toggleRecording(cell('bass', 0));
    await tester.pump();
    expect(pitches('a'), [60, 67]);
  });

  testWidgets('the playhead follows the selected slot while it plays', (
    tester,
  ) async {
    await pumpSurface(tester);
    await select(tester, 'keys', 0);
    PianoRollEditor roll() => tester.widget(find.byType(PianoRollEditor));
    expect(roll().playhead, isNull);

    rig.launch('keys', 'c');
    rig.go(rig.clock().beatPosition + 1);
    await tester.pump();
    final start = rig.players.gridOf(addr('domain.main'))!.origin;
    rig.go(start + 1.5);
    await tester.pump();
    expect(roll().playhead!.value, closeTo(1.5, 1e-3));
    rig.go(start + 6);
    await tester.pump();
    expect(roll().playhead!.value, closeTo(2, 1e-3));

    // The same clip on a track that is silent has none.
    await select(tester, 'bass', 2);
    expect(roll().playhead, isNull);
    rig.players.stopAll();
  });

  testWidgets('no playhead for a clip that code plays outside the slot', (
    tester,
  ) async {
    await pumpSurface(tester);
    await select(tester, 'keys', 0);
    PianoRollEditor roll() => tester.widget(find.byType(PianoRollEditor));
    final keys = addr('track.keys');

    for (final (clip, transpose) in [('a', null), ('c', 12)]) {
      expect(
        rig.players.playClip(
          keys,
          addr('clip.$clip'),
          transpose: transpose,
          quantisation: LaunchQuantisation.none,
        ),
        isTrue,
      );
      rig.go(rig.clock().beatPosition + 1);
      await tester.pump();
      expect(rig.player('keys').playing!.clip, addr('clip.$clip'));
      expect(roll().playhead, isNull);
    }

    // With the transpose of the slot, it is the slot that plays.
    rig.players.playClip(
      keys,
      addr('clip.c'),
      quantisation: LaunchQuantisation.none,
    );
    rig.go(rig.clock().beatPosition + 1);
    await tester.pump();
    expect(roll().playhead, isNotNull);
    rig.players.stopAll();
  });

  testWidgets('the settings change the slot, not the clip', (tester) async {
    await pumpSurface(tester);
    await select(tester, 'bass', 2);
    await tester.enterText(fieldIn(SlotSettings.transposeKey), '-1');
    await tester.enterText(fieldIn(SlotSettings.transposeKey), '-12');
    await tester.enterText(fieldIn(SlotSettings.offsetKey), '1.5');
    await tester.tap(
      find.descendant(
        of: find.byKey(SlotSettings.loopKey),
        matching: find.byWidgetPredicate(
          (w) => '${w.runtimeType}' == 'PhiToggle',
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('on the bar'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('on the beat').last);
    await tester.pumpAndSettle();
    expect(
      slot('bass', 2),
      TrackSlot(
        id: 'c',
        clip: addr('clip.c'),
        transpose: -12,
        offset: 1.5,
        loop: false,
        launch: LaunchQuantisation.beat,
      ),
    );
    expect(slot('keys').transpose, 3);
    expect(pitches('c'), [64]);

    for (var i = 0; i < 4; i++) {
      controller.undoScope.undo();
    }
    await tester.pumpAndSettle();
    expect(slot('bass', 2), TrackPlayersRig.slot('c'));
    expect(controller.undoScope.canUndo, isFalse);
    expect(
      tester
          .widget<TextField>(fieldIn(SlotSettings.transposeKey))
          .controller!
          .text,
      '0',
    );

    // The start stays within the clip.
    await tester.enterText(fieldIn(SlotSettings.offsetKey), '99');
    expect(slot('bass', 2).offset, 4);
  });

  testWidgets('a shared clip says so, and can be made unique', (tester) async {
    await pumpSurface(tester);
    await select(tester, 'bass', 0);
    expect(find.byKey(SlotSettings.makeUniqueKey), findsNothing);
    await select(tester, 'keys', 0);
    expect(find.text('used in 2 slots'), findsOneWidget);

    await tester.tap(find.byKey(SlotSettings.makeUniqueKey));
    await tester.pumpAndSettle();
    expect(find.textContaining('used in'), findsNothing);
    final own = slot('keys').clip;
    expect(own, isNot(addr('clip.c')));
    await tester.tapAt(at(tester, 70, 2));
    await tester.pumpAndSettle();
    expect(pitches(own.name), [64, 70]);
    expect(pitches('c'), [64]);
  });

  testWidgets('a shorter clip asks before it leaves notes out', (tester) async {
    await pumpSurface(tester);
    await select(tester, 'bass', 0);
    controller.clipEditor!.addNote(
      const MidiNote(pitch: 60, start: 3, duration: 1, velocity: 0.8),
    );
    await tester.pumpAndSettle();
    final beats = find.byKey(ClipTransportRow.beatsPerBarFieldKey);
    await tester.enterText(beats, '2');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(clip('a').beatsPerBar, 4);
    await tester.tap(find.text('shrink'));
    await tester.pumpAndSettle();
    expect(clip('a').beatsPerBar, 2);
  });

  testWidgets('an empty slot can be filled from here', (tester) async {
    await pumpSurface(tester);
    await select(tester, 'keys', 1);
    expect(find.byType(ClipDetail), findsNothing, reason: 'nothing to show');
    await tester.tap(find.byKey(TracksDetailArea.toggleKey));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ClipDetail.newKey));
    await tester.pumpAndSettle();
    expect(slot('keys', 1).clip, addr('clip.keys_1'));
    expect(find.byType(SlotClipView), findsOneWidget);
  });

  group('MIDI files', () {
    testWidgets('import replaces the slot, export saves the notes', (
      tester,
    ) async {
      await pumpSurface(tester);
      await select(tester, 'keys', 0);
      await tester.tap(find.byKey(SlotClipView.importKey));
      await tester.pumpAndSettle();
      expect(slot('keys').clip, addr('clip.c'), reason: 'cancelled');

      files
        ..openBytes = midiFile(67)
        ..openName = 'Big Riff.mid';
      await tester.tap(find.byKey(SlotClipView.importKey));
      await tester.pumpAndSettle();
      expect(slot('keys').clip, addr('clip.big_riff'));
      expect(slot('bass', 2).clip, addr('clip.c'));

      await tester.tap(find.byKey(SlotClipView.exportKey));
      await tester.pumpAndSettle();
      expect(files.savedName, 'big_riff.mid');
      // Without the device of the track.
      final saved = const SmfReader().read(files.savedBytes!);
      expect(saved.notes.single.pitch, 67);
    });

    testWidgets('a file that is no MIDI file gives a notice', (tester) async {
      await pumpSurface(tester);
      await select(tester, 'keys', 0);
      files
        ..openBytes = Uint8List.fromList([1, 2, 3])
        ..openName = 'broken.mid';
      await tester.tap(find.byKey(SlotClipView.importKey));
      await tester.pumpAndSettle();
      expect(notices.single, startsWith('Could not import broken.mid'));
      expect(slot('keys').clip, addr('clip.c'));
    });

    group('dropped', () {
      late Directory folder;
      late String path;

      setUp(() {
        folder = Directory.systemTemp.createTempSync('phi_clip_detail');
        path = '${folder.path}/dropped.mid';
        File(path).writeAsBytesSync(midiFile(69));
      });
      tearDown(() => folder.deleteSync(recursive: true));

      Future<void> drop(WidgetTester tester, Offset at, List<String> paths) =>
          tester.runAsync(() async {
            await DesktopFileDrag.drop(tester, at, paths);
            await Future<void>.delayed(const Duration(milliseconds: 100));
          });

      SlotCellView view(WidgetTester tester, String track, int row) =>
          tester.widget(cellAt(track, row));

      testWidgets('on a slot, which lights up', (tester) async {
        await pumpSurface(tester);
        final target = tester.getCenter(cellAt('keys', 2));
        await DesktopFileDrag.hover(tester, target);
        await tester.pump();
        expect(view(tester, 'keys', 2).fileOver, isTrue);
        expect(view(tester, 'keys', 1).fileOver, isFalse);
        await DesktopFileDrag.leave(tester);
        await tester.pump();
        expect(view(tester, 'keys', 2).fileOver, isFalse);

        await drop(tester, target, ['/x/notes.txt', path]);
        await tester.pumpAndSettle();
        expect(slot('keys', 2).clip, addr('clip.dropped'));
        expect(pitches('dropped'), [69]);
        expect(controller.selectedCell, cell('keys', 2));
        expect(view(tester, 'keys', 2).fileOver, isFalse);
      });

      testWidgets('on the editor, into the selected slot', (tester) async {
        await pumpSurface(tester);
        await select(tester, 'bass', 1);
        await drop(tester, tester.getCenter(find.byType(SlotClipView)), [path]);
        await tester.pumpAndSettle();
        expect(slot('bass', 1).clip, addr('clip.dropped'));
        expect(slot('bass').clip, addr('clip.a'));
      });

      testWidgets('but not while another surface is in front', (tester) async {
        await pumpSurface(tester);
        final target = tester.getCenter(cellAt('keys', 2));
        await pumpSurface(tester, visible: false);
        await drop(tester, target, [path]);
        await tester.pumpAndSettle();
        expect(rig.registry.contains(addr('clip.dropped')), isFalse);
      });
    });
  });

  testWidgets('low and high notes can be edited, and stay in place', (
    tester,
  ) async {
    await pumpSurface(tester);
    controller.importClip(
      cell('bass', 1),
      const SmfWriter().write(
        MidiClip(
          notes: const [
            MidiNote(pitch: 36, start: 0, duration: 2, velocity: 0.8),
            MidiNote(pitch: 96, start: 2, duration: 2, velocity: 0.8),
          ],
          bars: 1,
        ),
      ),
      fileName: 'wide.mid',
    );
    await select(tester, 'bass', 1);
    await tester.dragFrom(
      at(tester, 36, 1),
      at(tester, 41, 1) - at(tester, 36, 1),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    expect(pitches('wide'), [41, 96]);

    // The wheel goes to the notes, not to the pane around them.
    final pointer = TestPointer(9, PointerDeviceKind.mouse)
      ..hover(tester.getCenter(paintOf()));
    for (var i = 0; i < 12; i++) {
      await tester.sendEventToBinding(pointer.scroll(const Offset(0, -100)));
      await tester.pump();
    }
    await tester.tapAt(at(tester, 127, 3.1));
    await tester.pumpAndSettle();
    expect(pitches('wide'), [41, 96, 127]);
  });

  testWidgets('it fits in a small pane', (tester) async {
    for (final size in const [Size(700, 420), Size(300, 200), Size(60, 40)]) {
      await pumpSurface(tester, size: size);
      controller.selectCell(cell('bass', 2));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '$size');
    }
  });
}
