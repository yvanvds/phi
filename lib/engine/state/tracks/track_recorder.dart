import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../../../domain/midi/midi_clip.dart';
import '../../../domain/midi/midi_note.dart';
import '../../../domain/project/entity_address.dart';
import '../../../domain/tracks/edit/slot_location.dart';
import '../../../domain/tracks/record/slot_take.dart';
import 'track_deck.dart';
import 'track_player.dart';
import 'track_players.dart';

/// Saves [notes], one pass of a recording, in the clip of [slot]. With [grow] the
/// clip becomes long enough for them.
typedef TakeWriter = void Function(
  SlotLocation slot,
  List<MidiNote> notes, {
  required bool grow,
});

/// Records what is played on the MIDI input into a slot while that plays (design
/// `docs/design/tracks.md` §8). `SlotTake` makes the notes, this ties it to what
/// the track plays.
///
/// It runs until [stop], or until the track plays something else or nothing. When
/// the same slot is launched again, it goes on from there. A finished note is heard
/// from the next repeat on, but it is written only at the end of its pass.
///
/// Notifies when [slot] or [isRecording] changes and when a note is finished.
class TrackRecorder extends ChangeNotifier {
  TrackRecorder({required this._players, required this._countInBars}) {
    _players.withTake = withTake;
  }

  final TrackPlayers _players;

  /// How many bars to wait when nothing plays in the time domain yet.
  final int Function() _countInBars;

  TrackPlayer? _player;
  String _slotId = '';
  bool _grow = false;
  TakeWriter? _write;

  /// The deck that plays the slot, and what was last seen of it: once it is done, it
  /// can be used again for something else.
  TrackDeck? _deck;
  double _start = 0;
  double _offset = 0;
  double _loopBeats = 0;
  double? _end;

  /// The beat of the clock that recording starts on.
  double _from = 0;

  /// The beat of the clock that everything was recorded up to. It never goes back:
  /// a clock that is gone can read 0.
  double _reached = double.negativeInfinity;

  /// `null` until the slot starts.
  SlotTake? _take;

  /// The keys that went down since [record] and are still held.
  final Map<int, double> _keys = {};

  /// The last result of [withTake], and the clip it was made from.
  MidiClip? _source;
  MidiClip? _sourceWithTake;

  /// The slot that is recorded into, or that will be once it starts. `null` when
  /// there is no recording.
  SlotLocation? get slot {
    final player = _player;
    return player == null ? null : SlotLocation(player.address, _slotId);
  }

  /// Whether what is played now is recorded. `false` while [slot] waits for its beat.
  bool get isRecording => _take != null;

  /// Whether [onFrame] has anything to do.
  bool get needsFrames => _player != null;

  /// Records into [slot] from now on when it plays, or else launches it and records
  /// from its start. Ends the recording that was going on. Whether it could.
  ///
  /// [write] saves each pass. [grow] says what happens at the end of the clip: it
  /// gets longer, or the next pass goes on top.
  bool record(
    SlotLocation slot, {
    required bool grow,
    required TakeWriter write,
  }) {
    stop();
    final deck = _players.bringIn(slot, countInBars: _countInBars());
    if (deck == null) return false;
    _player = _players.at(slot.track);
    _slotId = slot.slotId;
    _grow = grow;
    _write = write;
    _keys.clear();
    _follow(deck, from: math.max(deck.start, deck.clock.beatPosition));
    while (_step()) {}
    notifyListeners();
    return true;
  }

  /// Ends the recording and saves its last pass. What plays, plays on. A slot that
  /// still waits for its beat is not launched.
  void stop() {
    onFrame();
    final player = _player;
    if (player == null) return;
    final take = _take;
    if (take != null) {
      take.releaseAll(_beatOf(_reached));
      _keepPlace(take);
      _finish(take);
    } else if (player.queued?.id == _slotId) {
      _players.cancel(player.address);
    }
    _forget();
    notifyListeners();
  }

  /// Ends the recording without saving its last pass.
  void abandon() {
    if (_player == null) return;
    _forget();
    notifyListeners();
  }

  /// A key goes down. [velocity] is `0..1`. A key that is still held when the slot
  /// starts, counts from there.
  void noteOn(int pitch, double velocity) {
    onFrame();
    if (_player == null) return;
    _keys[pitch] = velocity;
    _take?.noteOn(pitch, velocity, _beatOf(_reached));
  }

  void noteOff(int pitch) {
    onFrame();
    _keys.remove(pitch);
    final take = _take;
    if (take == null) return;
    take.noteOff(pitch, _beatOf(_reached));
    _keepPlace(take);
    _sourceWithTake = null;
    notifyListeners();
  }

  /// Follows what the track plays. Call it on every frame, after the players.
  void onFrame() {
    final wasRecording = isRecording;
    final hadSlot = _player != null;
    while (_step()) {}
    if (isRecording != wasRecording || (_player != null) != hadSlot) {
      notifyListeners();
    }
  }

  /// [clip], which is at [address], as it is to be played: with the notes of the
  /// pass that is going on.
  MidiClip withTake(EntityAddress address, MidiClip clip) {
    final notes = _take?.finished;
    if (notes == null ||
        notes.isEmpty ||
        _player?.slotById(_slotId)?.clip != address) {
      return clip;
    }
    if (!identical(clip, _source)) _sourceWithTake = null;
    _source = clip;
    return _sourceWithTake ??= clip.withNotes(notes, grow: _grow);
  }

  // Helpers --------------------------------------------------------------------

  /// The beat of the clip, counted on through its repeats, on [beat] of the clock.
  double _beatOf(double beat) => _offset + beat - _start;

  void _follow(TrackDeck deck, {required double from}) {
    _deck = deck;
    _start = deck.start;
    _from = from;
    _reached = double.negativeInfinity;
    _look(deck);
  }

  void _look(TrackDeck deck) {
    _offset = deck.slot.offset;
    _loopBeats = deck.loopBeats;
    _end = deck.end;
  }

  /// Records up to now, or to where the deck ends. Returns `true` when another deck
  /// then takes over the slot.
  bool _step() {
    final player = _player;
    final deck = _deck;
    if (player == null || deck == null) return false;
    // A deck that is done keeps its last values until it plays something else.
    final isOurs = deck.start == _start && deck.slot.id == _slotId;
    if (isOurs) _look(deck);
    final plays = isOurs && player.uses(deck);
    final now = math.max(_reached, deck.clock.beatPosition);
    // Without a planned end, it was stopped at once.
    final end = plays ? _end : math.min(now, _end ?? now);
    _reached = end == null ? now : math.min(now, end);
    if (_take == null && _reached >= _from && (end == null || end > _from)) {
      _take = SlotTake(
        beat: _beatOf(_from),
        loopBeats: _loopBeats,
        grow: _grow,
        onPass: _save,
        held: _keys,
      );
    }
    _take?.advance(_beatOf(_reached), loopBeats: _loopBeats);
    if (end == null || now < end) return false;

    if (_take case final take?) _finish(take);
    final next = player.lastDeck;
    if (next != null &&
        next.slot.id == _slotId &&
        (!identical(next, deck) || next.start != _start)) {
      // On the same clock it can also be one that played before.
      final from = identical(next.clock, deck.clock)
          ? math.max(next.start, _reached)
          : next.start;
      _follow(next, from: from);
      return true;
    }
    _forget();
    return false;
  }

  void _finish(SlotTake take) {
    _take = null;
    take.stop(_beatOf(_reached));
  }

  void _save(List<MidiNote> notes) {
    _sourceWithTake = null;
    _write!(slot!, notes, grow: _grow);
  }

  /// Before the clip gets longer for [take]: lets the deck count from the repeat the
  /// recording started in, or it would jump to another place in the longer clip.
  void _keepPlace(SlotTake take) {
    final beats = take.passStart;
    if (!_grow || _loopBeats <= 0 || take.end <= _loopBeats || beats <= 0) {
      return;
    }
    // With an offset that repeat can start before the deck does.
    if (_start + beats > _reached) return;
    _deck!.moveStart(beats);
    _start = _deck!.start;
    take.rebase();
  }

  void _forget() {
    _player = null;
    _deck = null;
    _take = null;
    _write = null;
    _source = null;
    _sourceWithTake = null;
    _keys.clear();
  }
}
