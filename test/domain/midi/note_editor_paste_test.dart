import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/midi/clip_editor.dart';
import 'package:phi/domain/midi/midi_clip.dart';
import 'package:phi/domain/midi/midi_note.dart';
import 'package:phi/domain/midi/note_clipboard.dart';
import 'package:phi/domain/midi/registry_clip_editor.dart';
import 'package:phi/domain/midi/store/clip_document.dart';
import 'package:phi/domain/project/entity_address.dart';

import '../tracks/edit/edit_session.dart';

MidiNote _note(double pitch, double start, {double duration = 1}) => MidiNote(
  pitch: pitch,
  start: start,
  duration: duration,
  velocity: 0.8,
  voice: 'voice.bass',
);

/// Copy, cut and paste of notes (issue #724).
void main() {
  final clipboard = NoteClipboard();

  ClipEditor open(
    List<MidiNote> notes, {
    int bars = 4,
    double grid = 0.25,
    bool autoExtend = true,
  }) {
    final editor = ClipEditor(
      MidiClip(bars: bars, notes: notes),
      gridDivision: grid,
      autoExtend: autoExtend,
      clipboard: clipboard,
    );
    addTearDown(editor.dispose);
    return editor;
  }

  setUp(() => clipboard.notes = const []);

  List<double> starts(ClipEditor editor) => [
    for (final note in editor.clip.notes) note.start,
  ];

  test('a paste comes after the copied notes and is one undo step', () {
    final notes = [_note(60, 0), _note(64, 1), _note(67, 9)];
    final editor = open(notes)
      ..setSelection({1, 0})
      ..copySelection();
    expect(editor.canUndo, isFalse);

    expect(editor.paste(), 4);
    expect(editor.clip.notes, [...notes, _note(60, 2), _note(64, 3)]);
    expect(editor.selection, {3, 4});

    editor.undo();
    expect(editor.clip.notes, notes);
    expect(editor.canUndo, isFalse);
    editor.redo();
    expect(editor.clip.notes, hasLength(5));
    expect(editor.selection, {3, 4});
  });

  test('the next paste follows on, unless the last one was undone', () {
    final editor = open([_note(60, 0)])
      ..selectOnly(0)
      ..copySelection()
      ..paste()
      ..paste();
    expect(starts(editor), [0, 1, 2]);
    editor
      ..undo()
      ..paste();
    expect(starts(editor), [0, 1, 2]);
  });

  test('a paste keeps the place of the notes on the grid', () {
    final editor = open([_note(60, 0.02, duration: 0.9)], grid: 1)
      ..selectOnly(0)
      ..copySelection()
      ..paste();
    expect(starts(editor), [0.02, 1.02]);

    editor
      ..undo()
      ..gridDivision = 0
      ..paste();
    expect(starts(editor).last, closeTo(0.92, 1e-9));
  });

  test('at a beat, the first of the notes starts there', () {
    final editor = open([_note(60, 1), _note(64, 2)])
      ..setSelection({0, 1})
      ..copySelection();
    expect(editor.paste(at: 6), 8);
    expect(starts(editor), [1, 2, 6, 7]);
    editor.paste(at: 0);
    expect(starts(editor).skip(4), [0, 1]);
  });

  test('cut notes go back where they were', () {
    final notes = [_note(60, 0), _note(64, 1)];
    final editor = open(notes)
      ..selectOnly(1)
      ..cutSelection();
    expect(editor.clip.notes, [notes.first]);
    editor.paste();
    expect(editor.clip.notes, notes);
    editor
      ..undo()
      ..undo();
    expect(editor.clip.notes, notes);
    expect(editor.canUndo, isFalse);
  });

  test('without a selection the clipboard stays, and an empty one does '
      'nothing', () {
    final editor = open([_note(60, 0)]);
    expect(editor.paste(), isNull);
    editor
      ..copySelection()
      ..cutSelection();
    expect(editor.canUndo, isFalse);
    expect(clipboard.notes, isEmpty);

    editor
      ..selectOnly(0)
      ..copySelection()
      ..clearSelection()
      ..copySelection();
    expect(clipboard.notes, [_note(60, 0)]);
  });

  test('a paste past the end makes the clip longer in the same step', () {
    final editor = open([_note(60, 3)], bars: 1)
      ..selectOnly(0)
      ..copySelection()
      ..paste();
    expect((editor.clip.bars, starts(editor).last), (2, 4));
    editor.undo();
    expect((editor.clip.bars, editor.clip.notes.length), (1, 1));

    editor
      ..autoExtend = false
      ..paste();
    expect((editor.clip.bars, starts(editor).last), (1, 4));
  });

  test('notes go from a clip session into a clip of the project', () {
    final address = EntityAddress.parse('clip.b');
    final session = EditSession(
      (registry) => registry.createEntity(
        address,
        payload: ClipDocument(
          source: MidiClip(bars: 1, notes: [_note(50, 0)]),
          loop: true,
        ).toJson(),
      ),
    );
    addTearDown(session.dispose);
    final target = RegistryClipEditor(
      session.registry,
      address,
      session.scope,
      clipboard: clipboard,
    );
    addTearDown(target.dispose);
    MidiClip stored() =>
        ClipDocument.sourceOf(session.registry.entityAt(address)!.payload)!;

    open([_note(60, 2), _note(64, 5)])
      ..setSelection({0, 1})
      ..copySelection();
    target.paste();
    expect(stored().notes, [_note(50, 0), _note(60, 2), _note(64, 5)]);
    expect(stored().bars, 2);
    expect(target.selection, {1, 2});
    expect(
      EditSession.dump(session.recovered),
      EditSession.dump(session.registry),
    );

    session.scope.undo();
    expect(stored().bars, 1);
    expect(stored().notes, [_note(50, 0)]);
    expect(session.scope.canUndo, isFalse);
  });
}
