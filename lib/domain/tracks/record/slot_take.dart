import 'dart:collection';
import 'dart:math' as math;

import '../../midi/midi_note.dart';

/// Turns what is played on a keyboard while a slot plays into notes of its clip
/// (design `docs/design/tracks.md` §8, `docs/design/midi-recording.md` §2–§3).
///
/// The notes are as they were played: nothing is snapped or interpreted. Every
/// method takes the beat it happens on, which must never go back. Beats count on
/// from one repeat of the clip to the next: in a clip of 4 beats, beat 5 is beat 1
/// of the second repeat.
///
/// Each repeat is a pass, and [onPass] gets the notes of a pass when it is over.
/// With [grow] there is one pass: what is played past the end of the clip stays
/// there, for the clip to grow.
class SlotTake {
  /// Starts at [beat] with the keys in [held] down, by pitch with their velocity.
  /// [loopBeats] is the length of the clip, or 0 when it does not repeat.
  SlotTake({
    required double beat,
    required double loopBeats,
    required this.grow,
    required this.onPass,
    Map<int, double> held = const {},
  }) : _loopBeats = loopBeats,
       _passStart = _startOfPass(beat, loopBeats) {
    held.forEach((pitch, velocity) => noteOn(pitch, velocity, beat));
  }

  final bool grow;
  final void Function(List<MidiNote> notes) onPass;

  double _loopBeats;
  double _passStart;
  final Map<int, ({double start, double velocity})> _held = {};
  List<MidiNote> _finished = [];

  /// The shortest note that a key gives, in beats. The clock moves in steps, so the
  /// two ends of a short tap can come on the same beat.
  static const double shortest = 1 / 32;

  /// The beat on which the clip started for the current pass.
  double get passStart => _passStart;

  /// The notes of the current pass whose key was let go, on the beats of the clip.
  List<MidiNote> get finished => UnmodifiableListView(_finished);

  /// The beat of the clip where the last of the [finished] notes ends.
  double get end => _finished.fold(
    0,
    (end, note) => math.max(end, note.start + note.duration),
  );

  /// Moves on to [beat], and ends every pass that is over by then. A key that is
  /// still held there gives a note up to the end and one from the start of the next
  /// pass. [loopBeats] is what it is now.
  void advance(double beat, {required double loopBeats}) {
    if (grow) return;
    if (loopBeats != _loopBeats) {
      _loopBeats = loopBeats;
      if (loopBeats > 0) _passStart = _startOfPass(beat, loopBeats);
    }
    while (_loopBeats > 0 && beat - _passStart >= _loopBeats) {
      _closeAll(_loopBeats);
      _passStart += _loopBeats;
      _held.updateAll((_, note) => (start: 0, velocity: note.velocity));
      _endPass();
    }
  }

  /// A key goes down. [velocity] is `0..1`.
  void noteOn(int pitch, double velocity, double beat) {
    noteOff(pitch, beat);
    _held[pitch] = (start: beat - _passStart, velocity: velocity);
  }

  /// A key comes up. Does nothing when it was not down in this take.
  void noteOff(int pitch, double beat) {
    final note = _held.remove(pitch);
    if (note == null) return;
    var earliest = note.start + shortest;
    if (_loopBeats > note.start) earliest = math.min(earliest, _loopBeats);
    _finish(pitch, note, math.max(beat - _passStart, earliest));
  }

  /// Every key that is still down comes up.
  void releaseAll(double beat) {
    _closeAll(beat - _passStart);
    _held.clear();
  }

  /// Ends the last pass, with the keys that are still down.
  void stop(double beat) {
    releaseAll(beat);
    _endPass();
  }

  /// Counts beats from the start of the current pass from now on.
  void rebase() => _passStart = 0;

  void _closeAll(double end) => _held.forEach((pitch, note) {
    if (end > note.start) _finish(pitch, note, end);
  });

  void _finish(int pitch, ({double start, double velocity}) note, double end) =>
      _finished.add(
        MidiNote(
          pitch: pitch.toDouble(),
          start: note.start,
          duration: end - note.start,
          velocity: note.velocity,
        ),
      );

  void _endPass() {
    final notes = _finished;
    _finished = [];
    if (notes.isNotEmpty) onPass(notes);
  }

  static double _startOfPass(double beat, double loopBeats) =>
      loopBeats > 0 ? (beat / loopBeats).floor() * loopBeats : 0;
}
