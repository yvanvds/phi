import 'package:clock/clock.dart';
import 'package:phi/engine/bridge/materialised_synth.dart';
import 'package:phi/engine/bridge/midi_transport.dart';
import 'package:phi/engine/bridge/patch_clock.dart';
import 'package:phi/engine/bridge/transport_note.dart';

/// In-memory [MidiTransport] used in unit, widget, and integration tests.
///
/// Records every push so tests can assert the exact flattened note list a clip
/// produces — and that an edit while playing *re-pushes* — without touching
/// `package:yse` or its native library. The engine-driven counterpart of
/// [FakeMidiGateway]; the fake gateway mints one from [createTransport] and
/// keeps it on [FakeMidiGateway.transport] so tests can reach it.
///
/// Models the engine domain clock (issue #103): [beatPosition] free-runs as the
/// integral of [tempo] over elapsed time, read from `package:clock`'s
/// ambient [clock]. `fakeAsync` runs its callback inside `withClock`, so under a
/// `fakeAsync` test the beat advances exactly with `async.elapse`; in a
/// real-time integration test it advances with the wall clock — either way the
/// controller queries a real running clock, not a Dart accumulator it drives.
///
/// A transport made with [FakeMidiTransport.on] reads the shared clock's beat
/// instead (issue #685). Either way a [playAt] or [stopAt] happens once
/// [beatPosition] reaches its beat, worked out whenever the state is read.
class FakeMidiTransport implements MidiTransport {
  /// The clock name and tempo the gateway minted this transport with.
  FakeMidiTransport({this.clockName = '', this.tempo = 120})
    : sharedClock = null,
      _mark = clock.now();

  /// A transport on a published clock, as [FakeMidiGateway.createTransportOn]
  /// mints it. [setTempo] is ignored and [dispose] leaves [sharedClock] alone.
  FakeMidiTransport.on(PatchClock this.sharedClock)
    : clockName = sharedClock.name,
      tempo = sharedClock.currentTempo,
      _mark = clock.now();

  final String clockName;

  /// The published clock this transport shares, or `null` when it has its own.
  final PatchClock? sharedClock;

  /// Latest tempo pushed — the constructor value, then whatever [setTempo]
  /// last set.
  double tempo;

  /// Beats accumulated up to [_mark] at the tempo in force before it. Elapsed
  /// beats since [_mark] are added on read, so a mid-run [setTempo] integrates
  /// the two segments at their own tempos.
  double _accumBeats = 0;

  /// Wall-clock instant the current tempo segment began (play, construction, or
  /// the last [setTempo]).
  DateTime _mark;

  double _beatsSinceMark() =>
      clock.now().difference(_mark).inMicroseconds * 1e-6 * tempo / 60.0;

  /// The most recently pushed event list. Empty until the first [setEvents].
  List<TransportNote> events = const [];

  /// Loop length in beats from the most recent [setEvents].
  double loopBeats = 0;

  /// How many times [setEvents] was called — one per push. The initial play
  /// push is 1; each re-push on a revision bump adds another.
  int pushCount = 0;

  bool _playing = false;
  double _originBeat = 0;
  double? _playAt;
  double? _stopAt;

  /// The beat of a [playAt] that has not happened yet, or `null`.
  double? get pendingPlayAt {
    _settle();
    return _playAt;
  }

  /// The beat of a [stopAt] that has not happened yet, or `null`.
  double? get pendingStopAt {
    _settle();
    return _stopAt;
  }

  /// The clock beat the clip's own beat 0 is at: 0 after [play], the given beat
  /// once a [playAt] happened.
  double get originBeat {
    _settle();
    return _originBeat;
  }

  /// Carry out the pending start and stop the clock has reached, in beat order
  /// and the stop first on a tie, as the engine does.
  void _settle() {
    final now = beatPosition;
    void startIfDue() {
      final start = _playAt;
      if (start == null || start > now) return;
      _playing = true;
      _originBeat = start;
      _playAt = null;
    }

    final stop = _stopAt;
    if (stop != null && stop <= now) {
      final start = _playAt;
      if (start != null && start < stop) startIfDue();
      _playing = false;
      _stopAt = null;
    }
    startIfDue();
  }

  static void _checkBeat(double beat) {
    if (!beat.isFinite) {
      throw ArgumentError.value(beat, 'beat', 'must be finite');
    }
  }

  /// Ordered log of lifecycle calls (`play` / `stop` / `dispose`, and
  /// `playAt:<beat>` / `stopAt:<beat>` with their cancels), for tests
  /// that assert the transport was actually driven.
  final List<String> calls = [];

  @override
  void setEvents(List<TransportNote> events, {required double loopBeats}) {
    this.events = List<TransportNote>.of(events);
    this.loopBeats = loopBeats;
    pushCount++;
  }

  /// Synths connected via [connectSynth] and not since disconnected — lets a
  /// test assert exactly which internal voices a session wired to this
  /// transport.
  final List<MaterialisedSynth> connectedSynths = [];

  /// Whether the external MIDI-out port is currently connected.
  bool midiOutConnected = false;

  @override
  void connectSynth(MaterialisedSynth synth) {
    calls.add('connectSynth');
    if (!connectedSynths.contains(synth)) connectedSynths.add(synth);
  }

  @override
  void disconnectSynth(MaterialisedSynth synth) {
    calls.add('disconnectSynth');
    connectedSynths.remove(synth);
  }

  @override
  void connectMidiOut() {
    calls.add('connectMidiOut');
    midiOutConnected = true;
  }

  @override
  void disconnectMidiOut() {
    calls.add('disconnectMidiOut');
    midiOutConnected = false;
  }

  @override
  void setTempo(double bpm) {
    if (sharedClock != null) return;
    // A start or stop already reached happened at the old tempo.
    _settle();
    // Fold the beats accrued at the old tempo before the rate changes, so the
    // running integral stays continuous across the switch.
    _accumBeats += _beatsSinceMark();
    _mark = clock.now();
    tempo = bpm;
  }

  @override
  double get beatPosition =>
      sharedClock?.beatPosition ?? _accumBeats + _beatsSinceMark();

  @override
  void play() {
    _settle();
    _playing = true;
    _originBeat = 0;
    _playAt = null;
    calls.add('play');
  }

  @override
  void playAt(double beat) {
    _checkBeat(beat);
    _settle();
    _playAt = beat;
    calls.add('playAt:$beat');
  }

  @override
  void cancelPlayAt() {
    _settle();
    _playAt = null;
    calls.add('cancelPlayAt');
  }

  @override
  void stopAt(double beat) {
    _checkBeat(beat);
    _settle();
    _stopAt = beat;
    calls.add('stopAt:$beat');
  }

  @override
  void cancelStopAt() {
    _settle();
    _stopAt = null;
    calls.add('cancelStopAt');
  }

  @override
  void stop() {
    _playing = false;
    _playAt = null;
    _stopAt = null;
    calls.add('stop');
  }

  @override
  bool get isPlaying {
    _settle();
    return _playing;
  }

  @override
  void dispose() {
    _playing = false;
    _playAt = null;
    _stopAt = null;
    calls.add('dispose');
  }
}
