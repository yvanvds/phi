import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phi/domain/midi/clip_editor.dart';
import 'package:phi/domain/midi/midi_clip.dart';
import 'package:phi/surfaces/midi/piano_roll_editor.dart';
import 'package:phi/surfaces/midi/piano_roll_painter.dart';
import 'package:phi/surfaces/midi/piano_roll_view.dart';
import 'package:phi/surfaces/midi/roll_axis.dart';

/// The playhead of the piano roll takes a frame only when it is on another pixel
/// (issue #747).
void main() {
  late ValueNotifier<double> playhead;

  setUp(() => playhead = ValueNotifier(0));
  tearDown(() => playhead.dispose());

  /// A roll of 4 beats, 402 wide with its border: 100 per beat, on a screen with 2
  /// pixels per unit.
  Future<void> pump(WidgetTester tester, {PianoRollView? view}) async {
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final editor = ClipEditor(MidiClip(bars: 1, notes: const []));
    addTearDown(editor.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 402,
            height: 242,
            child: PianoRollEditor(
              editor: editor,
              ghostNotes: const [],
              showGhost: false,
              bars: 1,
              beatsPerBar: 4,
              playhead: playhead,
              view: view,
            ),
          ),
        ),
      ),
    );
  }

  double painted(WidgetTester tester) => tester
      .widgetList<CustomPaint>(find.byType(CustomPaint))
      .map((paint) => paint.painter)
      .whereType<PianoRollPainter>()
      .single
      .playhead;

  /// Whether a move to [beat] takes a frame.
  Future<bool> moves(WidgetTester tester, double beat) async {
    playhead.value = beat;
    final takesAFrame = tester.binding.hasScheduledFrame;
    await tester.pump();
    return takesAFrame;
  }

  testWidgets('it moves by the pixel', (tester) async {
    await pump(tester);
    expect(await moves(tester, 1), isTrue);
    expect(painted(tester), 1);
    // A pixel is 0.005 beats.
    expect(await moves(tester, 1.002), isFalse);
    expect(await moves(tester, 1.005), isTrue);
    expect(painted(tester), 1.005);
  });

  testWidgets('it appears and goes at the start of the clip', (tester) async {
    await pump(tester);
    expect(await moves(tester, 0.0001), isTrue);
    expect(await moves(tester, 0), isTrue);
    expect(painted(tester), 0);
  });

  testWidgets('it takes no frames while it is out of view', (tester) async {
    // The second half of the clip, twice as large.
    await pump(
      tester,
      view: const PianoRollView(beats: RollAxis(scale: 200, scroll: 2)),
    );
    await moves(tester, 0.5);
    expect(await moves(tester, 1), isFalse);
    expect(await moves(tester, 1.5), isFalse);
    expect(await moves(tester, 2.5), isTrue);
    expect(painted(tester), 2.5);
  });
}
