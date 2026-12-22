import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/midi/edit/edit_clip_command.dart';
import 'package:phi/domain/midi/midi_clip.dart';
import 'package:phi/domain/midi/midi_note.dart';
import 'package:phi/domain/midi/registry_clip_editor.dart';
import 'package:phi/domain/midi/store/clip_document.dart';
import 'package:phi/domain/project/commands/update_entity_payload_command.dart';
import 'package:phi/domain/project/entity_address.dart';

import '../tracks/edit/edit_session.dart';

void main() {
  final address = EntityAddress.parse('clip.a');
  final other = EntityAddress.parse('clip.b');

  MidiNote note(double pitch, double start) =>
      MidiNote(pitch: pitch, start: start, duration: 1, velocity: 0.8);
  Map<String, Object?> payload(List<MidiNote> notes, {int bars = 1}) =>
      ClipDocument(
        source: MidiClip(notes: notes, bars: bars),
        loop: false,
      ).toJson();

  late EditSession session;
  late RegistryClipEditor editor;

  setUp(() {
    session = EditSession(
      (registry) => registry
        ..createEntity(address, payload: payload([note(60, 0), note(62, 1)]))
        ..createEntity(other, payload: payload([])),
    );
    editor = RegistryClipEditor(session.registry, address, session.scope);
  });

  tearDown(() {
    editor.dispose();
    session.dispose();
  });

  MidiClip stored() =>
      ClipDocument.sourceOf(session.registry.entityAt(address)!.payload)!;
  List<double> pitches() => [for (final n in stored().notes) n.pitch];

  test('an edit is one undo step in the project, and keeps the rest', () {
    editor
      ..selectOnly(1)
      ..moveSelection(dPitch: 3);
    expect(pitches(), [60, 65]);
    expect(editor.selection, {1});
    final document = ClipDocument.fromJson(
      (session.registry.entityAt(address)!.payload! as Map)
          .cast<String, Object?>(),
    );
    expect(document.loop, isFalse);
    expect(session.scope.lastCommand, isA<EditClipCommand>());

    session.scope.undo();
    expect(pitches(), [60, 62]);
    editor.refresh();
    expect(editor.clip.notes, stored().notes);
    expect(editor.selection, isEmpty);

    session.scope.redo();
    editor.refresh();
    expect(pitches(), [60, 65]);
    expect(editor.clip.notes, stored().notes);
  });

  test('a note past the end makes the clip longer in the same step', () {
    editor.addNote(note(64, 5));
    expect((stored().bars, stored().notes.length), (2, 3));
    session.scope.undo();
    expect((stored().bars, stored().notes.length), (1, 2));
  });

  test('every step can be recovered from the journal', () {
    editor
      ..addNote(note(64, 2))
      ..setLength(bars: 4, beatsPerBar: 3);
    expect(
      EditSession.dump(session.recovered),
      EditSession.dump(session.registry),
    );
    session.scope.undo();
    expect(
      EditSession.dump(session.recovered),
      EditSession.dump(session.registry),
    );
  });

  test('follows a change from elsewhere', () {
    editor.selectOnly(1);
    session.scope.run(
      UpdateEntityPayloadCommand(
        session.registry,
        address,
        payload([note(70, 0)], bars: 2),
      ),
    );
    final clip = editor.clip;
    editor.refresh();
    expect(editor.clip, same(clip));
    expect(clip.notes, [note(70, 0)]);
    expect(clip.bars, 2);
    expect(editor.selection, isEmpty);
  });

  test('other steps leave the selection alone', () {
    editor.selectOnly(0);
    session.scope.run(
      UpdateEntityPayloadCommand(
        session.registry,
        other,
        payload([note(1, 0)]),
      ),
    );
    editor.refresh();
    expect(editor.selection, {0});
  });

  test('does nothing when the clip is gone', () {
    session.registry.remove(address);
    editor
      ..refresh()
      ..addNote(note(64, 2));
    expect(session.scope.canUndo, isFalse);
    expect(RegistryClipEditor.canEdit(session.registry, address), isFalse);
  });
}
