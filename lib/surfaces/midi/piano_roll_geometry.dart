import 'dart:math' as math;
import 'dart:ui';

import '../../domain/midi/midi_note.dart';
import '../../domain/midi/midi_pitch.dart';
import 'piano_roll_view.dart';
import 'pitch_window.dart';
import 'roll_axis.dart';

/// Which part of a note a pointer landed on — drives the drag gesture.
enum NoteEdge { left, body, right }

/// Result of a hit-test: the note's index plus the zone the pointer hit.
class NoteHit {
  const NoteHit(this.index, this.edge);
  final int index;
  final NoteEdge edge;
}

/// Pure pixel ↔ (pitch, beat) mapping for one piano-roll paint area.
///
/// Both [PianoRollPainter] and the gesture layer go through this so a note
/// is drawn and hit-tested with the exact same arithmetic — the classic
/// source of "I clicked the note but nothing happened" drift.
class PianoRollGeometry {
  const PianoRollGeometry({
    required this.size,
    required this.bars,
    required this.beatsPerBar,
    this.pitches = PitchWindow.usual,
    this.view,
  });

  final Size size;
  final int bars;
  final int beatsPerBar;

  /// What fills the height until [view] has a pitch axis.
  final PitchWindow pitches;

  /// Session-local zoom and scroll position. An axis it does not have fits the area:
  /// the whole clip in the width, [pitches] in the height.
  final PianoRollView? view;

  /// One lane for every MIDI pitch, the highest one at the top.
  static const int laneCount = MidiPitch.count;

  int get beatSpan {
    final span = bars * beatsPerBar;
    return span <= 0 ? 1 : span;
  }

  // An area that is squeezed to nothing still maps to numbers.
  double get _width => math.max(1, size.width);
  double get _height => math.max(1, size.height);

  RollAxis get beatAxis =>
      view?.beats?.within(viewport: _width, extent: beatSpan) ??
      RollAxis(scale: _width / beatSpan);

  RollAxis get laneAxis =>
      view?.lanes?.within(viewport: _height, extent: laneCount) ??
      RollAxis(
        scale: _height / pitches.count,
        scroll: (MidiPitch.max - pitches.high).toDouble(),
      );

  /// Pixels one beat occupies.
  double get pixelsPerBeat => beatAxis.scale;

  /// Pixels one semitone lane occupies.
  double get laneHeight => laneAxis.scale;

  double xForBeat(double beat) {
    final axis = beatAxis;
    return (beat - axis.scroll) * axis.scale;
  }

  double beatForX(double x) {
    final axis = beatAxis;
    return axis.scroll + x / axis.scale;
  }

  /// The time axis after the content moves by [dx] pixels, or null when it stays: an
  /// axis that has not been zoomed yet has all of the clip in view.
  RollAxis? beatsPannedBy(double dx) => dx == 0 || view?.beats == null
      ? null
      : beatAxis.scrolledTo(beatForX(-dx), viewport: _width, extent: beatSpan);

  double widthForBeats(double beats) => beats * pixelsPerBeat;

  /// The position at [y] on the pitch axis, in lanes from the top of the highest one.
  double laneForY(double y) {
    final axis = laneAxis;
    return axis.scroll + y / axis.scale;
  }

  double yForLane(double lane) {
    final axis = laneAxis;
    return (lane - axis.scroll) * axis.scale;
  }

  /// The middle of the lane of [pitch], where its notes are drawn. A fractional pitch
  /// lands proportionally between two lanes, so a microtonal note draws slightly off
  /// the semitone grid (issue #36).
  static double laneOfPitch(double pitch) =>
      MidiPitch.max + 0.5 - pitch.clamp(0, MidiPitch.max);

  /// The whole pitch at [lane]. Authoring snaps to whole semitones, so this
  /// deliberately rounds — fractional pitches come from transforms, not the pointer.
  static int pitchOfLane(double lane) =>
      (MidiPitch.max + 0.5 - lane).round().clamp(0, MidiPitch.max);

  double yForPitch(double pitch) => yForLane(laneOfPitch(pitch));

  int pitchForY(double y) => pitchOfLane(laneForY(y));

  /// The pitches of which some of the lane is in view.
  PitchWindow get visiblePitches =>
      PitchWindow(pitchForY(size.height - _laneEdge), pitchForY(_laneEdge));

  /// The clickable band for a note — a full lane-height row so thin notes
  /// stay grabbable, never smaller than [_minHitSize] either way.
  Rect hitRect(MidiNote note) {
    final x = xForBeat(note.start);
    final w = widthForBeats(note.duration);
    final y = yForPitch(note.pitch);
    return Rect.fromLTWH(
      x,
      y - math.max(laneHeight, _minHitSize) / 2,
      math.max(w, _minHitSize),
      math.max(laneHeight, _minHitSize),
    );
  }

  /// The note under [point], or null. Where thin lanes make the bands of several
  /// notes overlap, it is the one nearest to [point] in pitch, and the topmost
  /// (last-drawn) of those. The edge zones scale with note width but stay within
  /// `[3, 8]` px.
  NoteHit? hitTest(List<MidiNote> notes, Offset point) {
    int? nearest;
    var band = Rect.zero;
    for (var i = notes.length - 1; i >= 0; i--) {
      final r = hitRect(notes[i]);
      if (!r.contains(point)) continue;
      if (nearest != null &&
          (r.center.dy - point.dy).abs() >= (band.center.dy - point.dy).abs()) {
        continue;
      }
      nearest = i;
      band = r;
    }
    if (nearest == null) return null;
    final tol = (band.width * 0.25).clamp(3.0, 8.0);
    final NoteEdge edge;
    if (point.dx <= band.left + tol) {
      edge = NoteEdge.left;
    } else if (point.dx >= band.right - tol) {
      edge = NoteEdge.right;
    } else {
      edge = NoteEdge.body;
    }
    return NoteHit(nearest, edge);
  }

  static const double _minHitSize = 6;

  /// Less of a lane than this, in pixels, does not count as in view.
  static const double _laneEdge = 0.5;
}
