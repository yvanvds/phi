import 'midi_note.dart';

/// The notes that were last copied or cut in a piano roll.
///
/// Not the clipboard of the system. The editors that get the same instance can
/// paste each other's notes.
class NoteClipboard {
  List<MidiNote> _notes = const [];

  /// With the start they had in their clip. Empty until something is copied.
  List<MidiNote> get notes => _notes;

  set notes(List<MidiNote> notes) => _notes = List.unmodifiable(notes);
}
