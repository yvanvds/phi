import 'package:flutter/foundation.dart';

import '../midi/agent_spawn.dart';
import '../midi/custom_transform_registry.dart';
import '../midi/graph/graph_eval_context.dart';
import '../midi/midi_clip.dart';
import '../midi/midi_note.dart';
import '../midi/transforms/transpose_transform.dart';
import 'devices/midi_device.dart';
import 'midi_device_line.dart';
import 'track_slot.dart';

/// Turns a clip into the notes a track plays (design `docs/design/tracks.md`
/// §4): clip notes → slot offset → slot transpose → the track's MIDI effects.
///
/// Remembers its last result, so keep one interpreter per slot. Asking again
/// returns the same list instance until something that matters has changed: the
/// notes, the slot's placement, a device, a live-coded transform, or which rack
/// chains are open.
class ClipInterpreter {
  ClipInterpreter({this.customTransforms});

  /// Where live-coded transforms are looked up.
  final CustomTransformRegistry? customTransforms;

  MidiClip? _clip;
  int _clipRevision = -1;
  Object? _placement;
  List<MidiDevice> _midi = const [];
  List<Object> _dependencies = const [];
  List<MidiNote> _notes = const [];
  List<AgentSpawn> _spawns = const [];

  /// The scene agents that the last [interpret] gave, from the track's
  /// agent-spawn devices. In beats like the notes.
  List<AgentSpawn> get spawns => _spawns;

  /// The notes [clip] gives when played from [slot] through the MIDI effects
  /// [midi]. [context] holds the live state and runtime variables that rack
  /// conditions read. The result cannot be modified.
  List<MidiNote> interpret({
    required MidiClip clip,
    required TrackSlot slot,
    required List<MidiDevice> midi,
    GraphEvalContext context = const GraphEvalContext.empty(),
  }) {
    final line = MidiDeviceLine(midi, customTransforms: customTransforms);
    final dependencies = line.dependencies(context);
    final rotates = slot.loop && slot.offset != 0;
    final placement = (
      slot.transpose,
      slot.offset,
      rotates,
      rotates ? clip.totalBeats : 0.0,
    );
    if (identical(_clip, clip) &&
        _clipRevision == clip.revision &&
        _placement == placement &&
        listEquals(_midi, midi) &&
        listEquals(_dependencies, dependencies)) {
      return _notes;
    }

    var notes = _fromOffset(clip, slot);
    if (slot.transpose != 0) {
      notes = TransposeTransform(
        semitones: slot.transpose,
        label: '',
      ).apply(notes);
    }
    final spawns = <AgentSpawn>[];
    _notes = List.unmodifiable(line.run(notes, context, spawns));
    _spawns = List.unmodifiable(spawns);
    _clip = clip;
    _clipRevision = clip.revision;
    _placement = placement;
    _midi = List.of(midi);
    _dependencies = dependencies;
    return _notes;
  }

  /// The clip's notes with beat 0 at the slot's offset. A loop rotates: what
  /// came before the offset moves to the end. A one-shot leaves it out.
  static List<MidiNote> _fromOffset(MidiClip clip, TrackSlot slot) {
    final length = clip.totalBeats;
    if (!slot.loop) {
      if (slot.offset == 0) return clip.notes;
      return [
        for (final note in clip.notes)
          if (note.start - slot.offset > -_epsilon)
            note.copyWith(start: _snapToZero(note.start - slot.offset)),
      ];
    }
    // A note past the clip's end is never heard. The engine would wrap it in.
    bool isHeard(MidiNote note) => note.start >= 0 && note.start < length;
    final offset = length > 0 ? slot.offset % length : 0.0;
    if (offset == 0) {
      return length <= 0 || clip.notes.every(isHeard)
          ? clip.notes
          : clip.notes.where(isHeard).toList();
    }
    return [
      for (final note in clip.notes)
        if (isHeard(note))
          note.copyWith(start: _wrap(note.start - offset, length)),
    ];
  }

  /// Rounding can put a note that belongs on beat 0 just before the loop's end,
  /// or on it, where it would come a whole loop late or never.
  static double _wrap(double beat, double length) {
    final wrapped = beat % length;
    return length - wrapped < _epsilon ? 0 : _snapToZero(wrapped);
  }

  static double _snapToZero(double beat) => beat.abs() < _epsilon ? 0 : beat;

  static const double _epsilon = 1e-9;
}
