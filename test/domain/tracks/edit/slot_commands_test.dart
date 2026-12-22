import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/midi/midi_clip.dart';
import 'package:phi/domain/midi/midi_note.dart';
import 'package:phi/domain/midi/smf/smf_exception.dart';
import 'package:phi/domain/midi/smf/smf_writer.dart';
import 'package:phi/domain/midi/store/clip_document.dart';
import 'package:phi/domain/project/commands/update_entity_payload_command.dart';
import 'package:phi/domain/project/entity_address.dart';
import 'package:phi/domain/project/project_registry.dart';
import 'package:phi/domain/project/registry_command.dart';
import 'package:phi/domain/time_domains/time_domain.dart';
import 'package:phi/domain/tracks/edit/clip_usage.dart';
import 'package:phi/domain/tracks/edit/slot_commands.dart';
import 'package:phi/domain/tracks/edit/slot_location.dart';
import 'package:phi/domain/tracks/edit/slot_references.dart';
import 'package:phi/domain/tracks/launch_quantisation.dart';
import 'package:phi/domain/tracks/return_track.dart';
import 'package:phi/domain/tracks/track.dart';
import 'package:phi/domain/tracks/track_slot.dart';
import 'package:phi/domain/tracks/track_tree.dart';

import '../track_fixtures.dart';
import 'edit_session.dart';

void main() {
  final bass = addr('track.bass');
  final kick = addr('track.drums.kick');
  final intro = addr('clip.intro');
  final walk = addr('clip.walk');
  final slot = SlotLocation(bass, 's1');

  late EditSession session;
  late ProjectRegistry registry;
  late SlotCommands commands;

  Map<String, Object?> clip(double pitch) => ClipDocument(
    source: MidiClip(
      notes: [MidiNote(pitch: pitch, start: 0, duration: 1, velocity: 0.8)],
      bars: 2,
      beatsPerBar: 4,
    ),
  ).toJson();

  // bass: intro (with its own settings), walk, empty. kick: walk.
  void build(ProjectRegistry registry) {
    registry
      ..createEntity(
        addr('domain.waltz'),
        payload: const TimeDomain(name: 'waltz', tempo: 90, beatsPerBar: 3),
      )
      ..createEntity(addr('state.verse'))
      ..createEntity(addr('code.notes'))
      ..createEntity(
        intro,
        payload: clip(60),
        references: {addr('state.verse')},
      )
      ..createEntity(walk, payload: clip(48))
      ..createEntity(
        bass,
        payload: Track(
          domain: addr('domain.waltz'),
          slots: [
            TrackSlot(
              id: 's1',
              clip: intro,
              transpose: 7,
              offset: 1.5,
              loop: false,
              launch: LaunchQuantisation.beat,
            ),
            TrackSlot(id: 's2', clip: walk),
            null,
          ],
        ),
      )
      ..createEntity(
        kick,
        payload: Track(
          slots: [TrackSlot(id: 's1', clip: walk)],
        ),
      )
      ..createEntity(addr('track.verb'), payload: ReturnTrack());
  }

  setUp(() {
    session = EditSession(build);
    registry = session.registry;
    commands = SlotCommands(registry);
  });
  tearDown(() => session.dispose());

  List<TrackSlot?> slots(EntityAddress track) =>
      TrackTree(registry).trackAt(track)!.slots;
  List<String?> row(EntityAddress track) => [
    for (final slot in slots(track))
      slot == null ? null : '${slot.id} ${slot.clip.name}',
  ];
  ClipDocument document(EntityAddress address) => ClipDocument.fromJson(
    (registry.entityAt(address)!.payload! as Map).cast(),
  );

  test('a new clip is named after the track and has its metre', () {
    session.run(commands.createClip(bass, 2));
    expect(row(bass), ['s1 intro', 's2 walk', 's3 bass_1']);
    final created = document(addr('clip.bass_1'));
    expect(created.source.notes, isEmpty);
    expect(created.source.beatsPerBar, 3);

    // Past the end of the column: the rows between are empty.
    session.run(commands.createClip(kick, 3));
    expect(row(kick), ['s1 walk', null, null, 's2 kick_1']);
    session.run(commands.createClip(kick, 1));
    expect(row(kick)[1], 's3 kick_2');
  });

  test('a new clip does not take the name of one that is still pointed at', () {
    registry.updateEntityPayload(
      bass,
      Track(
        slots: [TrackSlot(id: 's1', clip: addr('clip.bass_1'))],
      ),
    );
    commands.createClip(bass, 1).apply();
    expect(row(bass), ['s1 bass_1', 's2 bass_2']);
  });

  group('played notes', () {
    const notes = [
      MidiNote(pitch: 62, start: 7.25, duration: 0.75, velocity: 0.5),
      MidiNote(pitch: 64, start: 8.5, duration: 1, velocity: 1),
    ];

    test('are added as they are, in every slot on the clip', () {
      session.run(
        commands.addNotes(SlotLocation(kick, 's1'), notes, grow: false),
      );
      final source = document(walk).source;
      expect(source.notes.skip(1), notes);
      expect(source.bars, 2);
    });

    test('make the clip long enough when it may grow, never shorter', () {
      session.run(commands.addNotes(slot, notes, grow: true));
      expect(document(intro).source.bars, 3);
      session.run(commands.addNotes(slot, [notes.first], grow: true));
      expect(document(intro).source.bars, 3);
    });

    test('up to a bar line need no other bar', () {
      session.run(commands.addNotes(slot, [notes.first], grow: true));
      expect(document(intro).source.bars, 2);
    });

    test('are nothing to do when there are none', () {
      expect(commands.addNotes(slot, const [], grow: true), isNull);
    });
  });

  test('a MIDI file becomes a new clip, in place of the one there', () {
    final bytes = const SmfWriter().write(
      MidiClip(
        notes: const [MidiNote(pitch: 67, start: 1, duration: 1, velocity: 1)],
        bars: 1,
      ),
    );
    session.run(commands.importClip(bass, 0, bytes, fileName: 'Intro.mid'));
    final imported = slots(bass).first!.clip;
    expect(imported, isNot(intro));
    expect(imported.name, startsWith('intro'));
    expect(
      ClipDocument.sourceOf(registry.entityAt(imported)!.payload)!
          .notes
          .single
          .pitch,
      67,
    );
    expect(registry.contains(intro), isTrue);
  });

  test('an imported clip does not take a name that is still pointed at', () {
    registry.remove(walk);
    session.recovered.remove(walk);
    final bytes = const SmfWriter().write(MidiClip(notes: const [], bars: 1));
    session.run(commands.importClip(bass, 0, bytes, fileName: 'walk.mid'));
    expect(registry.contains(walk), isFalse);
    expect(slots(bass).first!.clip, addr('clip.walk_2'));
  });

  test('a file that is no MIDI file is refused', () {
    expect(
      () => commands.importClip(
        bass,
        0,
        Uint8List.fromList([1, 2, 3]),
        fileName: 'x.mid',
      ),
      throwsA(isA<SmfFormatException>()),
    );
  });

  test('placing a clip that is in use makes a ghost', () {
    session.run(commands.placeClip(kick, 1, intro));
    expect(slots(kick)[1], TrackSlot(id: 's2', clip: intro));
    expect(ClipUsage(registry).isGhost(intro), isTrue);
  });

  group('move', () {
    test('within a track keeps the slot and its id', () {
      final moved = slots(bass).first;
      session.run(commands.moveSlot(slot, bass, 2));
      expect(slots(bass), [null, TrackSlot(id: 's2', clip: walk), moved]);
    });

    test('replaces what was there', () {
      session.run(commands.moveSlot(slot, bass, 1));
      expect(row(bass), [null, 's1 intro', null]);
      expect(registry.contains(walk), isTrue);
    });

    test('to another track keeps the settings', () {
      final moved = slots(bass).first!;
      session.run(commands.moveSlot(slot, kick, 0));
      expect(row(bass), [null, 's2 walk', null]);
      expect(slots(kick), [moved.copyWith(id: 's2')]);
    });

    test('onto itself is no step', () {
      expect(commands.moveSlot(slot, bass, 0), isNull);
    });

    test('takes along what names the slot, in the same step', () {
      final references = _NamedSlots(registry, addr('code.notes'), {
        kick: {'s8'},
      });
      final from = SlotLocation(bass, 's1');
      final to = SlotLocation(kick, 's9');
      session.run(
        SlotCommands(registry, references: references).moveSlot(from, kick, 1),
      );
      expect(references.moves, [(from, to)]);
      expect(registry.entityAt(addr('code.notes'))!.payload, '$to');
      // 's8' is gone from the track but still named, so it is not handed out.
      expect(row(kick), ['s1 walk', 's9 intro']);
    });

    test('within a track leaves what names the slot alone', () {
      final references = _NamedSlots(registry, addr('code.notes'), const {});
      commands = SlotCommands(registry, references: references);
      session.run(commands.moveSlot(slot, bass, 2));
      expect(references.moves, isEmpty);
    });
  });

  test('a copy is a new clip, independent of the first', () {
    final original = slots(bass).first!;
    session.run(commands.copySlot(slot, kick, 1));
    final copy = addr('clip.kick_1');
    expect(slots(kick)[1], original.copyWith(id: 's2', clip: copy));
    expect(registry.entityAt(copy)!.payload, clip(60));
    expect(registry.referencesOf(copy), {addr('state.verse')});

    session.run(UpdateEntityPayloadCommand(registry, intro, clip(72)));
    expect(document(copy).source.notes.single.pitch, 60);
  });

  test('a copy stays in the group of its clip', () {
    registry.createEntity(addr('clip.fills.roll'), payload: clip(40));
    commands.placeClip(kick, 1, addr('clip.fills.roll')).apply();
    commands.copySlot(SlotLocation(kick, 's2'), bass, 2).apply();
    expect(slots(bass)[2]!.clip, addr('clip.fills.bass_1'));
  });

  test('a ghost shares its clip until it is made unique', () {
    session.run(commands.ghostSlot(slot, kick, 0));
    expect(slots(kick).single, slots(bass).first!.copyWith(id: 's2'));

    double heard(EntityAddress track) =>
        document(slots(track).first!.clip).source.notes.single.pitch;
    session.run(UpdateEntityPayloadCommand(registry, intro, clip(72)));
    expect((heard(bass), heard(kick)), (72, 72));

    session.run(commands.makeUnique(SlotLocation(kick, 's2')));
    expect(row(kick), ['s2 kick_1']);
    expect(ClipUsage(registry).isGhost(intro), isFalse);
    session.run(UpdateEntityPayloadCommand(registry, intro, clip(50)));
    expect((heard(bass), heard(kick)), (50, 72));
  });

  test('nothing to do is no step', () {
    expect(commands.ghostSlot(slot, bass, 0), isNull);
    expect(commands.makeUnique(slot), isNull);
    expect(commands.changeSlot(slot, transpose: 7), isNull);
  });

  test('emptying the last slot keeps the clip, as unused', () {
    session.run(commands.emptySlot(SlotLocation(kick, 's1')));
    expect(row(kick), [null]);
    expect(ClipUsage(registry).unused, isEmpty);

    session.run(commands.emptySlot(slot));
    expect(registry.contains(intro), isTrue);
    expect(ClipUsage(registry).unused, [intro]);
  });

  test('each slot setting can be changed', () {
    final ghost = SlotLocation(bass, 's2');
    session
      ..run(commands.changeSlot(ghost, transpose: -5))
      ..run(commands.changeSlot(ghost, offset: 2))
      ..run(commands.changeSlot(ghost, loop: false))
      ..run(commands.changeSlot(ghost, launch: LaunchQuantisation.none));
    expect(
      slots(bass)[1],
      TrackSlot(
        id: 's2',
        clip: walk,
        transpose: -5,
        offset: 2,
        loop: false,
        launch: LaunchQuantisation.none,
      ),
    );
    // The other slot on this clip is not touched.
    expect(slots(kick).single, TrackSlot(id: 's1', clip: walk));
  });

  test('deleting unused clips leaves the ones something points at', () {
    expect(commands.deleteUnusedClips(), isNull);
    session
      ..run(commands.emptySlot(slot))
      ..run(commands.createClip(kick, 1))
      ..run(commands.emptySlot(SlotLocation(kick, 's2')))
      ..run(commands.deleteUnusedClips());
    expect(registry.childrenOfKind('clip').map((node) => node.name), ['walk']);
  });

  test('what does not exist is refused', () {
    final nowhere = SlotLocation(bass, 's7');
    expect(() => commands.emptySlot(nowhere), throwsArgumentError);
    expect(() => commands.moveSlot(nowhere, kick, 0), throwsArgumentError);
    expect(
      () => commands.ghostSlot(slot, addr('track.verb'), 0),
      throwsArgumentError,
    );
    expect(
      () => commands.createClip(addr('track.drums'), 0),
      throwsArgumentError,
    );
    expect(
      () => commands.placeClip(bass, 0, addr('clip.nope')),
      throwsArgumentError,
    );
    expect(() => commands.moveSlot(slot, bass, -1), throwsArgumentError);
  });
}

/// Stands in for the states of #695: one entity that names one slot.
class _NamedSlots implements SlotReferences {
  _NamedSlots(this.registry, this.holder, this.ids);

  final ProjectRegistry registry;
  final EntityAddress holder;
  final Map<EntityAddress, Set<String>> ids;
  final List<(SlotLocation, SlotLocation)> moves = [];

  @override
  Set<String> idsNamedOn(EntityAddress track) => ids[track] ?? const {};

  @override
  List<RegistryCommand> commandsForMove(SlotLocation from, SlotLocation to) {
    moves.add((from, to));
    return [UpdateEntityPayloadCommand(registry, holder, '$to')];
  }
}
