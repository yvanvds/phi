import 'package:flutter/foundation.dart';

import 'roll_axis.dart';

/// Session-local zoom and scroll position of one piano roll
/// (`docs/design/midi-clips.md` §5). Immutable: a gesture produces a new one, which
/// the widget swaps in. **Never persisted.**
///
/// An axis that is `null` has not been zoomed or scrolled yet. It keeps fitting the
/// roll when the clip or the roll changes size: [beats] to the whole clip, [lanes] to
/// the pitches the roll opened with.
///
/// `PianoRollGeometry`, the painter, the gesture layer and the velocity lane all read
/// the *same* view, so a note is drawn, hit-tested and velocity-edited with one
/// arithmetic.
@immutable
class PianoRollView {
  const PianoRollView({this.beats, this.lanes});

  /// The time axis, in beats from the start of the clip.
  final RollAxis? beats;

  /// The pitch axis, in semitone lanes from the highest MIDI pitch down.
  final RollAxis? lanes;

  /// Zoom ceilings: a beat or a lane never gets larger than this, so a stuck wheel
  /// can't blow the geometry up.
  static const double maxPixelsPerBeat = 600;
  static const double maxLaneHeight = 64;

  PianoRollView copyWith({RollAxis? beats, RollAxis? lanes}) =>
      PianoRollView(beats: beats ?? this.beats, lanes: lanes ?? this.lanes);

  @override
  bool operator ==(Object other) =>
      other is PianoRollView && other.beats == beats && other.lanes == lanes;

  @override
  int get hashCode => Object.hash(beats, lanes);

  @override
  String toString() => 'PianoRollView(beats: $beats, lanes: $lanes)';
}
