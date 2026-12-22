import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/midi/midi_note.dart';
import 'package:phi/surfaces/midi/piano_roll_geometry.dart';
import 'package:phi/surfaces/midi/piano_roll_view.dart';
import 'package:phi/surfaces/midi/pitch_window.dart';
import 'package:phi/surfaces/midi/roll_axis.dart';

void main() {
  const geo = PianoRollGeometry(
    size: Size(400, 200),
    bars: 4,
    beatsPerBar: 4,
    pitches: PitchWindow(55, 76),
  );

  group('PianoRollGeometry', () {
    test('beat ↔ x round-trips', () {
      expect(geo.beatSpan, 16);
      expect(geo.xForBeat(8), 200);
      expect(geo.beatForX(200), 8);
      expect(geo.widthForBeats(4), 100);
    });

    test('pitch ↔ y maps the window to the height, a lane per pitch', () {
      expect(geo.laneHeight, closeTo(200 / 22, 1e-9));
      expect(geo.yForPitch(76), closeTo(geo.laneHeight / 2, 1e-9));
      expect(geo.yForPitch(55), closeTo(200 - geo.laneHeight / 2, 1e-9));
      expect(geo.pitchForY(1), 76);
      expect(geo.pitchForY(199), 55);
      expect(geo.visiblePitches, const PitchWindow(55, 76));
    });

    test('a fractional pitch lands between two lanes (issue #36)', () {
      final y60 = geo.yForPitch(60);
      final y61 = geo.yForPitch(61);
      expect(geo.yForPitch(60.5), closeTo((y60 + y61) / 2, 1e-9));
    });

    test('a pitch outside the window is outside the area (issue #723)', () {
      expect(geo.yForPitch(96), lessThan(0));
      expect(geo.yForPitch(36), greaterThan(200));
      expect(geo.pitchForY(geo.yForPitch(96)), 96);
      expect(geo.pitchForY(geo.yForPitch(36)), 36);
    });

    test('there is nothing above and below the MIDI pitches', () {
      expect(geo.yForPitch(200), geo.yForPitch(127));
      expect(geo.pitchForY(10000), 0);
      expect(geo.pitchForY(-10000), 127);
    });

    test('empty meter never divides by zero', () {
      const degenerate = PianoRollGeometry(
        size: Size(100, 100),
        bars: 0,
        beatsPerBar: 0,
      );
      expect(degenerate.beatSpan, 1);
      expect(degenerate.xForBeat(0), 0);
    });

    test('an area without a size gives numbers', () {
      const none = PianoRollGeometry(size: Size.zero, bars: 4, beatsPerBar: 4);
      expect(none.visiblePitches.low, inInclusiveRange(0, 127));
      expect(none.beatForX(0), 0);
    });

    test('hitTest resolves body / left / right zones', () {
      const note = MidiNote(pitch: 65, start: 4, duration: 4, velocity: 1);
      final left = geo.xForBeat(4);
      final right = geo.xForBeat(8);
      final y = geo.yForPitch(65);

      expect(
        geo.hitTest(const [note], Offset((left + right) / 2, y))?.edge,
        NoteEdge.body,
      );
      expect(
        geo.hitTest(const [note], Offset(left + 1, y))?.edge,
        NoteEdge.left,
      );
      expect(
        geo.hitTest(const [note], Offset(right - 1, y))?.edge,
        NoteEdge.right,
      );
    });

    test('hitTest misses empty space and returns the topmost note', () {
      const a = MidiNote(pitch: 60, start: 0, duration: 2, velocity: 1);
      const b = MidiNote(pitch: 60, start: 0, duration: 2, velocity: 1);
      // Same lane + span: the later note in the list wins (drawn on top).
      final hit = geo.hitTest(const [
        a,
        b,
      ], Offset(geo.xForBeat(1), geo.yForPitch(60)));
      expect(hit?.index, 1);
      expect(geo.hitTest(const [a], const Offset(399, 5)), isNull);
    });

    test('in thin lanes a note keeps a band to grab, and the nearest wins', () {
      const wide = PianoRollGeometry(
        size: Size(400, 128),
        bars: 4,
        beatsPerBar: 4,
        pitches: PitchWindow(0, 127),
      );
      const chord = [
        MidiNote(pitch: 60, start: 0, duration: 2, velocity: 1),
        MidiNote(pitch: 62, start: 0, duration: 2, velocity: 1),
      ];
      Offset at(double pitch) =>
          Offset(wide.xForBeat(1), wide.yForPitch(pitch));
      expect(wide.laneHeight, 1);
      expect(wide.hitRect(chord.first).height, 6);
      expect(wide.hitTest(chord, at(60))?.index, 0);
      expect(wide.hitTest(chord, at(62))?.index, 1);
      expect(wide.hitTest(chord, at(66)), isNull);
    });
  });

  group('PianoRollGeometry — with a zoom view (issue #189)', () {
    test('a null view fits the clip to the area (unchanged default)', () {
      // Same numbers as the fit-to-size group above.
      expect(geo.pixelsPerBeat, 400 / 16);
      expect(geo.xForBeat(8), 200);
      expect(geo.beatForX(200), 8);
    });

    test('panning moves a zoomed time axis within the clip', () {
      PianoRollGeometry zoomed(PianoRollView? view) => PianoRollGeometry(
        size: const Size(400, 200),
        bars: 4,
        beatsPerBar: 4,
        view: view,
      );
      final geo = zoomed(
        const PianoRollView(beats: RollAxis(scale: 40, scroll: 3)),
      );
      expect(geo.beatsPannedBy(-40), const RollAxis(scale: 40, scroll: 4));
      expect(geo.beatsPannedBy(400), const RollAxis(scale: 40));
      expect(geo.beatsPannedBy(-4000), const RollAxis(scale: 40, scroll: 6));
      expect(geo.beatsPannedBy(0), isNull);
      expect(zoomed(null).beatsPannedBy(-40), isNull);
    });

    test('pixels-per-beat + scroll parametrise the horizontal axis', () {
      const view = PianoRollView(
        beats: RollAxis(scale: 40, scroll: 3),
        lanes: RollAxis(scale: 12),
      );
      const zoomed = PianoRollGeometry(
        size: Size(400, 200),
        bars: 4,
        beatsPerBar: 4,
        view: view,
      );
      expect(zoomed.pixelsPerBeat, 40);
      // Beat 3 sits at the left edge; each beat is 40px wide.
      expect(zoomed.xForBeat(3), 0);
      expect(zoomed.xForBeat(5), 80);
      expect(zoomed.beatForX(0), 3);
      expect(zoomed.widthForBeats(2), 80);
    });

    test('lane-height + scroll parametrise the vertical axis', () {
      const view = PianoRollView(lanes: RollAxis(scale: 12, scroll: 2));
      const zoomed = PianoRollGeometry(
        size: Size(400, 200),
        bars: 4,
        beatsPerBar: 4,
        view: view,
      );
      expect(zoomed.laneHeight, 12);
      // The lanes of 127 and 126 are above the top edge.
      expect(zoomed.yForPitch(125), 6);
      expect(zoomed.pitchForY(1), 125);
      // The time axis still fits.
      expect(zoomed.pixelsPerBeat, 25);
    });

    test(
      'a view made for a smaller area or a longer clip still fills this one',
      () {
        const zoomed = PianoRollGeometry(
          size: Size(400, 200),
          bars: 1,
          beatsPerBar: 4,
          view: PianoRollView(
            beats: RollAxis(scale: 40, scroll: 10),
            lanes: RollAxis(scale: 10, scroll: 120),
          ),
        );
        expect(zoomed.beatForX(0), 0);
        expect(zoomed.beatForX(400), 4);
        expect(zoomed.visiblePitches, const PitchWindow(0, 19));
      },
    );
  });
}
