import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phi/domain/midi/clip_editor.dart';
import 'package:phi/domain/midi/midi_clip.dart';
import 'package:phi/domain/midi/midi_note.dart';
import 'package:phi/surfaces/midi/clip_notes_view.dart';
import 'package:phi/surfaces/midi/piano_roll_painter.dart';
import 'package:phi/surfaces/midi/piano_roll_view.dart';
import 'package:phi/surfaces/midi/roll_axis.dart';
import 'package:phi/surfaces/midi/velocity_lane_painter.dart';

const _zoomed = PianoRollView(beats: RollAxis(scale: 60, scroll: 2));

void main() {
  late ClipEditor editor;
  PianoRollView? view;

  final lane = find.byWidgetPredicate(
    (w) => w is CustomPaint && w.painter is VelocityLanePainter,
  );
  final roll = find.byWidgetPredicate(
    (w) => w is CustomPaint && w.painter is PianoRollPainter,
  );
  List<double> velocities() => [for (final n in editor.clip.notes) n.velocity];

  /// Notes at beats 4 and 6, at 120 and 240 pixels in the [_zoomed] view.
  Future<void> pump(WidgetTester tester, {PianoRollView? initialView}) async {
    editor = ClipEditor(
      MidiClip(
        bars: 4,
        notes: const [
          MidiNote(pitch: 60, start: 4, duration: 1, velocity: 0.8),
          MidiNote(pitch: 64, start: 6, duration: 1, velocity: 0.8),
        ],
      ),
    );
    addTearDown(editor.dispose);
    view = initialView;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 500,
              height: 300,
              child: StatefulBuilder(
                builder: (context, setState) => ListenableBuilder(
                  listenable: editor,
                  builder: (context, _) => ClipNotesView(
                    editor: editor,
                    ghostNotes: const [],
                    showGhost: false,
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

  /// Scrolls with two fingers from the stem of the first note. The [pans] all come in
  /// before the next frame.
  Future<void> scroll(WidgetTester tester, List<Offset> pans) async {
    final at = tester.getTopLeft(lane) + const Offset(120, 30);
    final pad = await tester.createGesture(kind: PointerDeviceKind.trackpad);
    await pad.panZoomStart(at);
    for (final pan in pans) {
      await pad.panZoomUpdate(at, pan: pan);
    }
    await tester.pump();
    await pad.panZoomEnd();
    await tester.pump();
  }

  testWidgets('two fingers on a touchpad leave the velocities alone', (
    tester,
  ) async {
    await pump(tester, initialView: _zoomed);
    await scroll(tester, const [Offset(0, 20), Offset(0, 40)]);
    expect(velocities(), [0.8, 0.8]);
    expect(editor.canUndo, isFalse);
    expect(view, _zoomed, reason: 'the lane has nothing to scroll vertically');
  });

  testWidgets('a horizontal scroll over the lane moves the zoomed roll', (
    tester,
  ) async {
    await pump(tester, initialView: _zoomed);
    await scroll(tester, const [Offset(-30, 5), Offset(-60, 10)]);
    expect(view, const PianoRollView(beats: RollAxis(scale: 60, scroll: 3)));
    expect(velocities(), [0.8, 0.8]);

    // To the end, which is the same one as in the roll.
    await scroll(tester, const [Offset(-5000, 0)]);
    expect(
      view!.beats!.scroll,
      closeTo(16 - tester.getSize(roll).width / 60, 1e-9),
    );
  });

  testWidgets('a roll that is not zoomed keeps fitting the clip', (
    tester,
  ) async {
    await pump(tester);
    await scroll(tester, const [Offset(-60, 0)]);
    expect(view, isNull);
    expect(velocities(), [0.8, 0.8]);
  });

  testWidgets('the mouse still sets and paints velocities', (tester) async {
    await pump(tester, initialView: _zoomed);
    final area = tester.getRect(lane);
    await tester.tapAt(area.topLeft + Offset(120, area.height / 2));
    await tester.pump(kDoubleTapTimeout);
    expect(velocities(), [closeTo(0.5, 1e-9), 0.8]);

    final y = area.top + area.height / 4;
    final drag = await tester.startGesture(
      Offset(area.left + 80, y),
      kind: PointerDeviceKind.mouse,
    );
    for (final x in [100.0, 120.0, 240.0]) {
      await drag.moveTo(Offset(area.left + x, y));
      await tester.pump();
    }
    await drag.up();
    await tester.pump();
    expect(velocities(), [closeTo(0.75, 1e-9), closeTo(0.75, 1e-9)]);
    editor.undo();
    expect(velocities(), [closeTo(0.5, 1e-9), 0.8]);
  });
}
