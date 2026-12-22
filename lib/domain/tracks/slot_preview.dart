import '../midi/custom_transform_registry.dart';
import '../midi/graph/graph_eval_context.dart';
import '../midi/midi_clip.dart';
import '../midi/midi_note.dart';
import 'clip_interpreter.dart';
import 'devices/midi_device.dart';
import 'track_slot.dart';

/// What a track plays for a slot, to draw behind the notes of its clip.
///
/// The notes are placed on the beats of the clip, where the playhead is when they
/// sound: a slot that starts on beat 2 plays the note on beat 2 first, but it stays
/// on beat 2 here.
class SlotPreview {
  SlotPreview({CustomTransformRegistry? customTransforms})
    : _interpreter = ClipInterpreter(customTransforms: customTransforms);

  final ClipInterpreter _interpreter;

  /// The notes [clip] gives in [slot] on a track with the MIDI effects [midi], in
  /// the live [context].
  List<MidiNote> notesOf({
    required MidiClip clip,
    required TrackSlot slot,
    required List<MidiDevice> midi,
    GraphEvalContext context = const GraphEvalContext.empty(),
  }) {
    final played = _interpreter.interpret(
      clip: clip,
      slot: slot,
      midi: midi,
      context: context,
    );
    final length = clip.totalBeats;
    final wraps = slot.loop && length > 0;
    return [
      for (final note in played)
        note.copyWith(
          start: wraps
              ? _wrap(note.start + slot.offset, length)
              : note.start + slot.offset,
        ),
    ];
  }

  /// Rounding can put a note that belongs on beat 0 just before the end.
  static double _wrap(double beat, double length) {
    final wrapped = beat % length;
    return length - wrapped < 1e-9 ? 0 : wrapped;
  }
}
