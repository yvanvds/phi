import '../../../domain/midi/custom_transform_registry.dart';
import '../../../domain/midi/graph/graph_eval_context.dart';
import '../../../domain/midi/midi_note.dart';
import '../../../domain/project/entity_address.dart';
import '../../../domain/tracks/midi_device_line.dart';
import '../../../domain/tracks/track.dart';
import '../playback_stage.dart';
import 'external_track_instrument.dart';
import 'track_instruments.dart';

/// The single notes that live code and the MIDI input play on the tracks, next to
/// what their clips play (design `docs/design/tracks.md` §4, §8, §10).
///
/// A note runs through the MIDI effects that work on single notes. What then
/// sounds is remembered with it, so that [off] releases exactly that, whatever
/// the effects do by then.
class TrackNotes {
  TrackNotes({
    required this._instruments,
    required this._stage,
    required this._customTransforms,
  });

  final TrackInstruments _instruments;
  final PlaybackStage? Function() _stage;
  final CustomTransformRegistry? Function() _customTransforms;

  /// Per track, the notes that sound for each pitch that is held.
  Map<EntityAddress, Map<int, List<int>>> _held = {};

  /// Plays [pitch] on [track], which is at [address], until [off]. [velocity] is
  /// `0..1`.
  void on(
    EntityAddress address,
    Track track, {
    required int pitch,
    required double velocity,
  }) {
    final instrument = _instruments.at(address);
    if (instrument == null) return;
    final stage = _stage();
    if (instrument is ExternalTrackInstrument) stage?.openOutput();
    off(address, pitch: pitch);
    final notes =
        MidiDeviceLine(
          track.midi,
          customTransforms: _customTransforms(),
        ).runLive(
          MidiNote(
            pitch: pitch.toDouble(),
            start: 0,
            duration: 1,
            velocity: velocity,
          ),
          stage?.liveContext() ?? const GraphEvalContext.empty(),
        );
    final sounding = <int>[];
    for (final note in notes) {
      final sounds = note.pitch.round().clamp(0, 127);
      instrument.noteOn(sounds, velocity: note.velocity.clamp(0.0, 1.0));
      sounding.add(sounds);
    }
    _held.putIfAbsent(address, () => {})[pitch] = sounding;
  }

  /// Releases [pitch] on the track at [address], or every note from [on].
  void off(EntityAddress address, {int? pitch}) {
    final held = _held[address];
    if (held == null) return;
    final released = pitch == null
        ? held.values.expand((notes) => notes).toList()
        : held[pitch] ?? const <int>[];
    pitch == null ? held.clear() : held.remove(pitch);
    // Two pitches can sound as one note, after a scale for example.
    final still = {for (final notes in held.values) ...notes};
    final instrument = _instruments.at(address);
    for (final note in released) {
      if (!still.contains(note)) instrument?.noteOff(note);
    }
  }

  /// Follows tracks to their new addresses. [moves] is old → new.
  void rekey(Map<EntityAddress, EntityAddress> moves) => _held = {
    for (final MapEntry(key: address, value: held) in _held.entries)
      moves[address] ?? address: held,
  };

  /// Forgets the notes: something else has silenced them.
  void clear() => _held.clear();
}
