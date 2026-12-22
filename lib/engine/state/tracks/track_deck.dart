import 'dart:math' as math;

import '../../../domain/midi/custom_transform_registry.dart';
import '../../../domain/midi/graph/graph_eval_context.dart';
import '../../../domain/midi/midi_clip.dart';
import '../../../domain/midi/midi_note.dart';
import '../../../domain/project/entity_address.dart';
import '../../../domain/tracks/clip_interpreter.dart';
import '../../../domain/tracks/track.dart';
import '../../../domain/tracks/track_payload.dart';
import '../../../domain/tracks/track_slot.dart';
import '../../bridge/midi_transport.dart';
import '../../bridge/patch_clock.dart';
import '../../bridge/transport_note.dart';
import '../playback_stage.dart';
import 'deck_agents.dart';
import 'track_instrument.dart';

/// One transport of a track, playing one slot from a given beat of a time
/// domain's clock (design `docs/design/tracks.md` §6).
///
/// A track switches between two of these, so that one can stop on the beat where
/// the other starts. `TrackPlayer` decides which plays when.
///
/// Use: [load], [startAt], then [follow] and [advance] on every frame, and
/// [halt]. After that it can be loaded again.
class TrackDeck {
  TrackDeck({
    required this.domain,
    required this.clock,
    required this._transport,
    required this._stage,
    CustomTransformRegistry? customTransforms,
  }) : _agents = DeckAgents(_stage),
       _interpreter = ClipInterpreter(customTransforms: customTransforms);

  /// The time domain it runs in.
  final EntityAddress domain;

  /// The clock of [domain]. All beats here are beats of this clock.
  final PatchClock clock;

  final MidiTransport _transport;
  final PlaybackStage _stage;
  final DeckAgents _agents;
  final ClipInterpreter _interpreter;

  TrackInstrument? _instrument;
  late TrackSlot _slot;
  double _start = 0;
  double? _stop;

  /// The loop length, or 0 when the slot does not loop.
  double _loopBeats = 0;

  /// How long one pass takes when the slot does not loop.
  double _passBeats = 0;

  /// Where the pass that is playing started, in beats from [start], when the
  /// slot does not loop. Not 0 after its loop was switched off on the way.
  double _passStart = 0;

  /// What the transport has: the notes and how they were sent.
  List<MidiNote>? _sentNotes;
  Object? _sentAs;

  /// Up to where [advance] has placed agents, in beats from [start].
  double _agentsUpTo = 0;

  /// What it plays, as of the last [follow].
  TrackSlot get slot => _slot;

  /// The beat it starts on.
  double get start => _start;

  /// The beat it was told to stop on, or `null`.
  double? get stop => _stop;

  bool get hasStarted => clock.beatPosition >= _start;

  /// How long the clip is before it repeats, or 0 when it does not.
  double get loopBeats => _loopBeats;

  /// The beat it stops on: [stop], or the end of a slot that does not loop. `null`
  /// while it goes on.
  double? get end {
    final stop = _stop;
    if (_loopBeats > 0) return stop;
    final last = _start + _passStart + _passBeats;
    return stop == null ? last : math.min(stop, last);
  }

  /// Whether it has stopped, or has played a slot that does not loop to the end.
  bool get isOver {
    final end = this.end;
    return end != null && clock.beatPosition >= end;
  }

  /// Where in the clip it is, in beats.
  double get position {
    final at = _slot.offset + math.max(0, clock.beatPosition - _start);
    return _loopBeats > 0 ? at % _loopBeats : at - _passStart;
  }

  /// The beat that comes [seconds] from now at the current tempo.
  double beatIn(double seconds) =>
      clock.beatPosition + seconds * clock.currentTempo / 60;

  /// How long until [start], at the current tempo.
  double get secondsUntilStart {
    final tempo = clock.currentTempo;
    return tempo > 0 ? (_start - clock.beatPosition) * 60 / tempo : 0;
  }

  /// Gets [slot] of [track] ready on [instrument], without starting it.
  void load(
    TrackSlot slot,
    MidiClip clip,
    Track track,
    TrackInstrument? instrument,
  ) {
    _loopBeats = 0;
    _passStart = 0;
    _sentNotes = null;
    connect(instrument);
    follow(slot, clip, track, _stage.liveContext());
  }

  /// Takes over what changed in the slot, its clip, the track's devices or the
  /// live [context], without losing its place.
  void follow(
    TrackSlot slot,
    MidiClip clip,
    Track track,
    GraphEvalContext context,
  ) {
    _slot = slot;
    final notes = _interpreter.interpret(
      clip: clip,
      slot: slot,
      midi: track.midi,
      context: context,
    );
    final loopBeats = slot.loop ? clip.totalBeats : 0.0;
    if (loopBeats > 0) {
      _passStart = 0;
    } else if (_loopBeats > 0) {
      // The loop was switched off: play the current pass to its end.
      final elapsed = math.max(0, clock.beatPosition - _start);
      _passStart = (elapsed / _loopBeats).floor() * _loopBeats;
    }
    _loopBeats = loopBeats;
    _passBeats = notes.fold(
      clip.totalBeats - slot.offset,
      (end, note) => math.max(end, note.start + note.duration),
    );
    _send(notes);
  }

  /// Plays on [instrument] from now on, or on nothing.
  void connect(TrackInstrument? instrument) {
    if (identical(instrument, _instrument)) return;
    _instrument?.disconnect(_transport);
    _instrument = instrument?..connect(_transport);
  }

  /// Starts on [beat], which must still be to come.
  void startAt(double beat) {
    _start = beat;
    _stop = null;
    _agentsUpTo = 0;
    _transport.playAt(beat);
  }

  /// Counts the clip from [beats] later than its [start]. That must have passed.
  /// Do this with whole repeats before the clip gets longer: it then plays on where
  /// it is.
  void moveStart(double beats) {
    _start += beats;
    _agentsUpTo -= beats;
    _agents.moveStart(beats);
    _transport.playAt(_start);
    if (_stop case final stop?) _transport.stopAt(stop);
  }

  /// Stops on [beat], or now when that has passed.
  void stopAt(double beat) {
    if (beat == _stop) return;
    _stop = beat;
    _transport.stopAt(beat);
  }

  /// Drops a [stopAt] that is still to come.
  void playOn() {
    _stop = null;
    _transport.cancelStopAt();
  }

  /// Stops now, or never starts.
  void halt() {
    _transport.stop();
    connect(null);
    _agents.clear();
  }

  /// Places and removes the scene agents for the time since the last call.
  void advance(Track track) {
    final elapsed = clock.beatPosition - _start;
    if (elapsed <= _agentsUpTo) return;
    _agents.advance(
      _interpreter.spawns,
      from: _agentsUpTo,
      to: elapsed,
      clipStart: _passStart,
      loopBeats: _loopBeats,
      voiceIndex: math.max(0, TrackPayload.colors.indexOf(track.color)),
    );
    _agentsUpTo = elapsed;
  }

  void dispose() {
    halt();
    _transport.dispose();
  }

  void _send(List<MidiNote> notes) {
    final channel = _instrument?.channel ?? 0;
    final microtonal = _stage.microtonal;
    final sentAs = (channel, microtonal, _loopBeats, _passStart);
    if (identical(notes, _sentNotes) && sentAs == _sentAs) return;
    _sentNotes = notes;
    _sentAs = sentAs;
    _transport.setEvents([
      for (final note in notes)
        TransportNote.of(
          _passStart == 0
              ? note
              : note.copyWith(start: note.start + _passStart),
          channel: channel,
          microtonal: microtonal,
        ),
    ], loopBeats: _loopBeats);
  }
}
