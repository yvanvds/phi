import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phi/domain/midi/clip_editor.dart';
import 'package:phi/domain/midi/midi_clip.dart';
import 'package:phi/domain/midi/midi_note.dart';
import 'package:phi/surfaces/midi/clip_notes_view.dart';
import 'package:phi/surfaces/midi/piano_roll_editor.dart';
import 'package:phi/surfaces/midi/piano_roll_geometry.dart';
import 'package:phi/surfaces/midi/piano_roll_painter.dart';
import 'package:phi/surfaces/midi/piano_roll_scrollbar.dart';
import 'package:phi/surfaces/midi/piano_roll_view.dart';
import 'package:phi/surfaces/midi/pitch_window.dart';
import 'package:phi/surfaces/midi/roll_axis.dart';
import 'package:phi/surfaces/midi/velocity_lane_painter.dart';

const _low = MidiNote(pitch: 36, start: 2, duration: 2, velocity: 0.8);
const _high = MidiNote(pitch: 96, start: 8, duration: 2, velocity: 0.8);

/// Every MIDI pitch can be seen and edited in the piano roll (issue #723).
void main() {
  late ClipEditor editor;
  PianoRollView? view;

  final paintFinder = find.descendant(
    of: find.byType(PianoRollEditor),
    matching: find.byWidgetPredicate(
      (w) => w is CustomPaint && w.painter is PianoRollPainter,
    ),
  );
  PianoRollPainter painter(WidgetTester tester) =>
      tester.widget<CustomPaint>(paintFinder).painter! as PianoRollPainter;
  PianoRollGeometry geometry(WidgetTester tester) {
    final shown = painter(tester);
    return PianoRollGeometry(
      size: tester.getSize(paintFinder),
      bars: shown.bars,
      beatsPerBar: shown.beatsPerBar,
      pitches: shown.pitches,
      view: shown.view,
    );
  }

  Offset at(WidgetTester tester, double pitch, double beat) {
    final geo = geometry(tester);
    return tester.getTopLeft(paintFinder) +
        Offset(geo.xForBeat(beat), geo.yForPitch(pitch));
  }

  PitchWindow visible(WidgetTester tester) => geometry(tester).visiblePitches;
  List<double> pitches() => [for (final n in editor.clip.notes) n.pitch];

  Future<void> pump(
    WidgetTester tester,
    List<MidiNote> notes, {
    List<MidiNote> ghostNotes = const [],
    double height = 300,
    PianoRollView? initialView,
  }) async {
    editor = ClipEditor(MidiClip(bars: 4, notes: notes));
    addTearDown(editor.dispose);
    view = initialView;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 500,
              height: height,
              child: StatefulBuilder(
                builder: (context, setState) => ListenableBuilder(
                  listenable: editor,
                  builder: (context, _) => ClipNotesView(
                    editor: editor,
                    ghostNotes: ghostNotes,
                    showGhost: true,
                    view: view,
                    onViewChanged: (next) => setState(() => view = next),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> wheel(WidgetTester tester, double dy) async {
    final pointer = TestPointer(7, PointerDeviceKind.mouse);
    pointer.hover(tester.getCenter(paintFinder));
    await tester.sendEventToBinding(pointer.scroll(Offset(0, dy)));
    await tester.pump();
  }

  /// Drags with the mouse from [from] to [to], where [during] can do something
  /// before it is let go.
  Future<void> drag(
    WidgetTester tester,
    Offset from,
    Offset to, {
    Future<Offset> Function()? during,
  }) async {
    final gesture = await tester.startGesture(
      from,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    await gesture.moveTo(to);
    await tester.pump();
    if (during != null) {
      await gesture.moveTo(await during());
      await tester.pump();
    }
    await gesture.up();
    await tester.pump(kDoubleTapTimeout);
  }

  Future<void> focusRoll(WidgetTester tester) async {
    final focus = find.descendant(
      of: find.byType(PianoRollEditor),
      matching: find.byType(Focus),
    );
    tester.widget<Focus>(focus.first).focusNode!.requestFocus();
    await tester.pump();
  }

  testWidgets(
    'a clip opens on its notes, and they land where they are dropped',
    (tester) async {
      await pump(tester, const [_low, _high]);
      expect(visible(tester).low, lessThanOrEqualTo(36));
      expect(visible(tester).high, greaterThanOrEqualTo(96));

      final window = visible(tester);
      await drag(tester, at(tester, 36, 3), at(tester, 43, 3));
      expect(pitches(), [43, 96]);
      expect(editor.clip.notes.first.start, 2);
      await drag(tester, at(tester, 96, 9), at(tester, 40, 5));
      expect(pitches(), [43, 40]);
      expect(editor.clip.notes.last.start, 4);
      expect(visible(tester), window, reason: 'the roll stays where it is');

      // It is drawn where it can be clicked.
      await tester.tapAt(at(tester, 40, 5));
      await tester.pump(kDoubleTapTimeout);
      expect(editor.selection, {1});
      expect(editor.clip.notes, hasLength(2));
    },
  );

  testWidgets('moving a note in time leaves its pitch alone', (tester) async {
    await pump(tester, const [_low]);
    await drag(tester, at(tester, 36, 3), at(tester, 36, 7));
    expect(pitches(), [36]);
    expect(editor.clip.notes.single.start, 6);
  });

  testWidgets('the wheel reaches every pitch, also in a low roll', (
    tester,
  ) async {
    // The height the notes have in the detail area of the Tracks surface.
    await pump(tester, const [], height: 170);
    expect(visible(tester), PitchWindow.usual);

    Future<Set<int>> scrollAll(double dy) async {
      final seen = <int>{};
      for (var i = 0; i < 60; i++) {
        final window = visible(tester);
        for (var p = window.low; p <= window.high; p++) {
          seen.add(p);
        }
        await wheel(tester, dy);
      }
      return seen;
    }

    await scrollAll(-120);
    expect(visible(tester).high, 127);
    final seen = await scrollAll(120);
    expect(visible(tester).low, 0);
    expect(seen, {for (var p = 0; p <= 127; p++) p});
    expect(view!.beats, isNull, reason: 'the clip keeps fitting the width');

    await tester.tapAt(at(tester, 1, 4));
    await tester.pump(kDoubleTapTimeout);
    expect(pitches(), [1]);
  });

  testWidgets('a note can be taken along while the wheel turns', (
    tester,
  ) async {
    await pump(tester, const [
      MidiNote(pitch: 60, start: 4, duration: 4, velocity: 0.8),
    ]);
    await drag(
      tester,
      at(tester, 60, 6),
      at(tester, 62, 6),
      during: () async {
        for (var i = 0; i < 6; i++) {
          await wheel(tester, -100);
        }
        expect(visible(tester).low, greaterThan(76));
        return at(tester, 101, 6);
      },
    );
    expect(pitches(), [101]);
    expect(editor.clip.notes.single.start, 4);
  });

  testWidgets('two fingers on a touchpad scroll and leave the notes alone', (
    tester,
  ) async {
    await pump(tester, const [_low, _high]);
    final before = visible(tester);
    final pad = await tester.createGesture(kind: PointerDeviceKind.trackpad);
    await pad.panZoomStart(at(tester, 96, 9));
    await pad.panZoomUpdate(at(tester, 96, 9), pan: const Offset(0, 40));
    await tester.pump();
    await pad.panZoomUpdate(at(tester, 96, 9), pan: const Offset(0, 80));
    await tester.pump();
    await pad.panZoomEnd();
    await tester.pump();
    expect(visible(tester).high, greaterThan(before.high));
    expect(pitches(), [36, 96]);
    expect(editor.selection, isEmpty);
  });

  testWidgets('zooming out vertically shows all pitches', (tester) async {
    await pump(tester, const [_low]);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    for (var i = 0; i < 20; i++) {
      await wheel(tester, 100);
    }
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    expect(visible(tester), const PitchWindow(0, 127));
  });

  testWidgets('the keys scroll along with the caret and the selection', (
    tester,
  ) async {
    await pump(tester, const []);
    await focusRoll(tester);
    for (var i = 0; i < 70; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    }
    await tester.pump();
    expect(visible(tester).high, 127);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(pitches(), [127]);

    // Without the caret the arrows move the selected note.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    for (var i = 0; i < 60; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    }
    await tester.pump();
    expect(pitches(), [67]);
    expect(visible(tester).low, 67);
  });

  testWidgets('notes that come in from elsewhere are visible', (tester) async {
    await pump(tester, const []);
    editor.addNote(_low);
    await tester.pump();
    expect(visible(tester), const PitchWindow(36, 76));

    // Unless the roll was put somewhere by hand.
    await wheel(tester, -50);
    final window = visible(tester);
    editor.addNote(_high);
    await tester.pump();
    expect(visible(tester), window);
  });

  testWidgets('a paste scrolls to the notes', (tester) async {
    await pump(
      tester,
      const [_high],
      initialView: const PianoRollView(
        beats: RollAxis(scale: 60),
        lanes: RollAxis(scale: 20, scroll: 80),
      ),
    );
    editor
      ..selectOnly(0)
      ..copySelection();
    await focusRoll(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    for (var i = 0; i < 4; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
      await tester.pump();
    }
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    // The last one made the clip longer.
    expect((editor.clip.bars, editor.clip.notes.last.start), (5, 16));
    final shown = geometry(tester).hitRect(editor.clip.notes.last);
    final area = Offset.zero & tester.getSize(paintFinder);
    expect(area.inflate(0.01).expandToInclude(shown), area.inflate(0.01));
  });

  testWidgets('the dim notes are at the pitch that sounds', (tester) async {
    const dim = MidiNote(pitch: 84, start: 2, duration: 2, velocity: 0.8);
    await pump(tester, const [_low], ghostNotes: const [dim]);
    expect(painter(tester).ghostNotes, const [dim]);
    expect(geometry(tester).yForPitch(84), lessThan(0));
    for (var i = 0; i < 10; i++) {
      await wheel(tester, -100);
    }
    expect(visible(tester).high, greaterThan(84));
    expect(geometry(tester).pitchForY(geometry(tester).yForPitch(84)), 84);
  });

  testWidgets('velocities stay under their notes, beside the scrollbar', (
    tester,
  ) async {
    await pump(tester, const [
      _low,
    ], initialView: const PianoRollView(beats: RollAxis(scale: 60, scroll: 1)));
    final velocity = find.byWidgetPredicate(
      (w) => w is CustomPaint && w.painter is VelocityLanePainter,
    );
    final roll = tester.getRect(paintFinder);
    expect(tester.getRect(velocity).left, roll.left);
    expect(tester.getRect(velocity).right, closeTo(roll.right, 1));

    final bar = tester.getRect(
      find.byWidgetPredicate(
        (w) => w is PianoRollScrollbar && w.axis == Axis.vertical,
      ),
    );
    expect(bar.left, greaterThanOrEqualTo(roll.right));
  });
}
