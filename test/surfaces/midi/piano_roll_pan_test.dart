import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phi/domain/midi/clip_editor.dart';
import 'package:phi/domain/midi/midi_clip.dart';
import 'package:phi/domain/midi/midi_note.dart';
import 'package:phi/surfaces/midi/piano_roll_editor.dart';
import 'package:phi/surfaces/midi/piano_roll_scrollbar.dart';
import 'package:phi/surfaces/midi/piano_roll_view.dart';
import 'package:phi/surfaces/midi/roll_axis.dart';

import '../../design/test_support/touchpad_scroll.dart';

// A 400×240 area over a 4-bar 4/4 clip (16 beats), so the fit scale is about 25
// px/beat.
const _bars = 4;
const _beatsPerBar = 4;

// Zoomed 4× (100 px/beat, 60 px/lane) at the origin: only a quarter of the clip is
// on-screen, so both scrollbars have room to move.
const _zoomedView = PianoRollView(
  beats: RollAxis(scale: 100),
  lanes: RollAxis(scale: 60),
);

MidiClip _clip(List<MidiNote> notes) => MidiClip(bars: _bars, notes: notes);

/// A parent that owns the session-local view exactly as [MidiViewport] does —
/// rebuilding the roll with each fresh view so pans and scrollbar drags are
/// visible to the next frame.
class _Harness extends StatefulWidget {
  const _Harness({required this.editor, this.initialView});

  final ClipEditor editor;
  final PianoRollView? initialView;

  @override
  State<_Harness> createState() => _HarnessState();
}

class _HarnessState extends State<_Harness> {
  PianoRollView? _view;

  @override
  void initState() {
    super.initState();
    _view = widget.initialView;
  }

  PianoRollView? get view => _view;

  @override
  Widget build(BuildContext context) => MaterialApp(
    home: Scaffold(
      body: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: 400,
          height: 240,
          child: PianoRollEditor(
            editor: widget.editor,
            ghostNotes: const [],
            showGhost: false,
            bars: _bars,
            beatsPerBar: _beatsPerBar,
            view: _view,
            onViewChanged: (v) => setState(() => _view = v),
          ),
        ),
      ),
    ),
  );
}

void main() {
  late ClipEditor editor;

  Future<_HarnessState> pump(
    WidgetTester tester, {
    PianoRollView? initialView,
  }) async {
    editor = ClipEditor(_clip(const []));
    await tester.pumpWidget(_Harness(editor: editor, initialView: initialView));
    await tester.pump();
    return tester.state<_HarnessState>(find.byType(_Harness));
  }

  Finder scrollbar(Axis axis) =>
      find.byWidgetPredicate((w) => w is PianoRollScrollbar && w.axis == axis);

  group('scrollbars (issue #198)', () {
    testWidgets('the un-zoomed roll only scrolls through the pitches', (
      tester,
    ) async {
      await pump(tester); // no view → fit-to-viewport
      expect(scrollbar(Axis.horizontal), findsNothing);
      expect(scrollbar(Axis.vertical), findsOneWidget);
    });

    testWidgets('the zoomed roll shows both scrollbars', (tester) async {
      await pump(tester, initialView: _zoomedView);
      expect(scrollbar(Axis.horizontal), findsOneWidget);
      expect(scrollbar(Axis.vertical), findsOneWidget);
    });

    testWidgets('dragging the horizontal thumb scrolls the view right', (
      tester,
    ) async {
      final state = await pump(tester, initialView: _zoomedView);
      expect(state.view!.beats!.scroll, 0);

      // The thumb sits at the left of the bar (scroll 0); grab it and pull right.
      final bar = tester.getRect(scrollbar(Axis.horizontal));
      await tester.dragFrom(
        Offset(bar.left + 16, bar.center.dy),
        const Offset(90, 0),
      );
      await tester.pump();

      expect(state.view!.beats!.scroll, greaterThan(0));
      // A horizontal drag leaves the vertical scroll untouched.
      expect(state.view!.lanes!.scroll, 0);
    });

    testWidgets('dragging the vertical thumb scrolls the view down', (
      tester,
    ) async {
      final state = await pump(tester, initialView: _zoomedView);
      expect(state.view!.lanes!.scroll, 0);

      final bar = tester.getRect(scrollbar(Axis.vertical));
      await tester.dragFrom(
        Offset(bar.center.dx, bar.top + 16),
        const Offset(0, 90),
      );
      await tester.pump();

      expect(state.view!.lanes!.scroll, greaterThan(0));
      expect(state.view!.beats!.scroll, 0);
    });
  });

  group('two fingers on a touchpad over a scrollbar (issue #733)', () {
    for (final axis in Axis.values) {
      testWidgets('scroll the roll as over the notes, ${axis.name}', (
        tester,
      ) async {
        final state = await pump(tester, initialView: _zoomedView);
        final bar = tester.getRect(scrollbar(axis));
        final onThumb = axis == Axis.horizontal
            ? Offset(bar.left + 16, bar.center.dy)
            : Offset(bar.center.dx, bar.top + 16);
        await touchpadScroll(tester, onThumb, const Offset(-100, -60));
        expect(state.view!.beats!.scroll, closeTo(1, 1e-9));
        expect(state.view!.lanes!.scroll, closeTo(1, 1e-9));
      });
    }
  });

  group('middle-drag pan (issue #198)', () {
    testWidgets('a middle-drag pans the zoomed roll on both axes', (
      tester,
    ) async {
      final state = await pump(tester, initialView: _zoomedView);
      final roll = tester.getRect(find.byType(PianoRollEditor));

      // Middle-press over the body and drag up-left: the content follows the
      // pointer, so the leading-edge scroll grows on both axes.
      final gesture = await tester.startGesture(
        roll.center,
        kind: PointerDeviceKind.mouse,
        buttons: kMiddleMouseButton,
      );
      await gesture.moveBy(const Offset(-60, -40));
      await gesture.up();
      await tester.pump();

      expect(state.view!.beats!.scroll, greaterThan(0));
      expect(state.view!.lanes!.scroll, greaterThan(0));
    });

    testWidgets('on the un-zoomed roll it moves only the pitches', (
      tester,
    ) async {
      final state = await pump(tester);
      final roll = tester.getRect(find.byType(PianoRollEditor));
      final gesture = await tester.startGesture(
        roll.center,
        kind: PointerDeviceKind.mouse,
        buttons: kMiddleMouseButton,
      );
      await gesture.moveBy(const Offset(-60, -40));
      await gesture.up();
      await tester.pump();

      expect(state.view!.lanes, isNotNull);
      expect(state.view!.beats, isNull, reason: 'the clip keeps fitting');
    });
  });
}
