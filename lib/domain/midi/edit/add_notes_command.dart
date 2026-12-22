import '../midi_note.dart';
import 'clip_edit_command.dart';

/// Appends several notes to the clip, as one step: a paste.
class AddNotesCommand extends ClipEditCommand {
  AddNotesCommand(super.clip, List<MidiNote> notes, {super.clipAddress})
    : notes = List.unmodifiable(notes);

  final List<MidiNote> notes;
  int? _first;

  @override
  String get label =>
      notes.length == 1 ? 'paste note' : 'paste ${notes.length} notes';

  @override
  Set<int> get affectedIndices {
    final first = _first;
    if (first == null) return const {};
    return {for (var i = 0; i < notes.length; i++) first + i};
  }

  @override
  void apply() {
    _first = clip.notes.length;
    clip.notes.addAll(notes);
    clip.touch();
  }

  @override
  void revert() {
    final first = _first!;
    clip.notes.removeRange(first, first + notes.length);
    clip.touch();
  }

  @override
  Map<String, Object?> toJson() => {
    'type': 'add_notes',
    'notes': [for (final note in notes) noteToJson(note)],
  };
}
