import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../../domain/midi/midi_note.dart';
import '../../domain/midi/midi_pitch.dart';

/// The pitches that a piano roll shows until it is scrolled or zoomed vertically:
/// [low] to [high], both included.
@immutable
class PitchWindow {
  const PitchWindow(this.low, this.high);

  /// Shows all of [notes]. It is [usual] when they fit in there, or when there are
  /// none.
  factory PitchWindow.of(Iterable<MidiNote> notes) {
    final range = _rangeOf(notes);
    if (range == null || usual._contains(range)) return usual;
    var low = math.max(0, range.low - _margin);
    var high = math.min(MidiPitch.max, range.high + _margin);
    final missing = usual.count - (high - low + 1);
    if (missing > 0) {
      low = (low - missing ~/ 2).clamp(0, MidiPitch.count - usual.count);
      high = low + usual.count - 1;
    }
    return PitchWindow(low, high);
  }

  /// G3 to E5: around middle C.
  static const PitchWindow usual = PitchWindow(55, 76);

  /// Free lanes above and below the notes.
  static const int _margin = 2;

  final int low;
  final int high;

  int get count => high - low + 1;

  /// This window, made larger where [notes] are outside it.
  PitchWindow including(Iterable<MidiNote> notes) {
    final range = _rangeOf(notes);
    if (range == null || _contains(range)) return this;
    return PitchWindow(math.min(low, range.low), math.max(high, range.high));
  }

  bool _contains(PitchWindow other) => low <= other.low && other.high <= high;

  static PitchWindow? _rangeOf(Iterable<MidiNote> notes) {
    if (notes.isEmpty) return null;
    var low = MidiPitch.max.toDouble();
    var high = 0.0;
    for (final note in notes) {
      low = math.min(low, note.pitch);
      high = math.max(high, note.pitch);
    }
    return PitchWindow(
      low.floor().clamp(0, MidiPitch.max),
      high.ceil().clamp(0, MidiPitch.max),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is PitchWindow && other.low == low && other.high == high;

  @override
  int get hashCode => Object.hash(low, high);

  @override
  String toString() => 'PitchWindow($low–$high)';
}
