import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/mix/mix_send.dart';
import 'package:phi/domain/mix/mix_strip.dart';
import 'package:phi/domain/project/commands/create_entity_command.dart';
import 'package:phi/domain/project/commands/create_group_command.dart';
import 'package:phi/domain/project/commands/move_entity_command.dart';
import 'package:phi/domain/project/commands/remove_entity_command.dart';
import 'package:phi/domain/project/commands/update_entity_payload_command.dart';
import 'package:phi/domain/project/commands/update_group_payload_command.dart';
import 'package:phi/domain/project/entity_address.dart';
import 'package:phi/domain/project/project_registry.dart';
import 'package:phi/domain/project/recovery/registry_command_codec.dart';
import 'package:phi/domain/project/registry_command.dart';

EntityAddress addr(String dotted) => EntityAddress.parse(dotted);

/// The entry the journal has for [command].
Map<String, Object?> _written(RegistryCommand command) =>
    (jsonDecode(jsonEncode(command.toJson())) as Map).cast();

void main() {
  const codec = RegistryCommandCodec();

  test('decoded create_entity replays payload and references', () {
    // The command as it was journaled on the original registry.
    final journaled = CreateEntityCommand(
      ProjectRegistry(),
      addr('clip.bells'),
      payload: {'gain': 0.5},
      references: {addr('mix.perc')},
    ).toJson();

    // Replay it onto a fresh registry — the recovery path.
    final registry = ProjectRegistry();
    codec.decode(journaled, registry).apply();

    expect(registry.entityAt(addr('clip.bells'))!.payload, {'gain': 0.5});
    expect(registry.referencesOf(addr('clip.bells')), {addr('mix.perc')});
    expect(registry.referrersOf(addr('mix.perc')), {addr('clip.bells')});
  });

  test('decoded create_entity without payload or references replays a '
      'bare entity', () {
    final journaled = CreateEntityCommand(
      ProjectRegistry(),
      addr('clip.lead_line'),
    ).toJson();

    final registry = ProjectRegistry();
    codec.decode(journaled, registry).apply();

    final entity = registry.entityAt(addr('clip.lead_line'));
    expect(entity, isNotNull);
    expect(entity!.payload, isNull);
    expect(entity.references, isEmpty);
  });

  test('decoded create_group replays the group', () {
    final journaled = CreateGroupCommand(
      ProjectRegistry(),
      addr('clip.drums'),
    ).toJson();

    final registry = ProjectRegistry();
    codec.decode(journaled, registry).apply();

    expect(registry.groupAt(addr('clip.drums')), isNotNull);
  });

  test('decoded create_group replays a group bus payload and sends', () {
    // A group bus (issue #165) is journaled with its payload and references.
    final original = ProjectRegistry();
    original.createEntity(addr('mix.verb'));
    final bus = MixStrip(
      voice: 2,
      volume: 0.5,
      sends: [MixSend(to: addr('mix.verb'))],
    );
    final journaled = _written(
      CreateGroupCommand(original, addr('mix.drums'), payload: bus),
    );

    final registry = ProjectRegistry();
    registry.createEntity(addr('mix.verb'));
    codec.decode(journaled, registry).apply();

    expect(registry.groupAt(addr('mix.drums'))!.payload, bus);
    expect(registry.referrersOf(addr('mix.verb')), {addr('mix.drums')});
  });

  test('decoded update_group_payload replays the bus payload change', () {
    final original = ProjectRegistry();
    const before = MixStrip(voice: 1);
    const after = MixStrip(voice: 1, volume: 0.2);
    original.createGroup(addr('mix.drums'), payload: before);
    final journaled = _written(
      UpdateGroupPayloadCommand(original, addr('mix.drums'), after),
    );
    expect(journaled['type'], 'update_group_payload');

    final registry = ProjectRegistry();
    registry.createGroup(addr('mix.drums'), payload: before);
    codec.decode(journaled, registry).apply();

    expect(registry.groupAt(addr('mix.drums'))!.payload, after);
  });

  test('decoded move replays the relocation and refactor', () {
    // Original: an entity that a referent points at, then a rename.
    final original = ProjectRegistry();
    original.createEntity(addr('mix.perc'));
    original.createEntity(addr('voice.bells'), references: {addr('mix.perc')});
    final journaled = MoveEntityCommand(
      original,
      addr('mix.perc'),
      addr('mix.percussion'),
    ).toJson();

    // Replay onto a fresh registry seeded to the pre-move state.
    final registry = ProjectRegistry();
    registry.createEntity(addr('mix.perc'));
    registry.createEntity(addr('voice.bells'), references: {addr('mix.perc')});
    codec.decode(journaled, registry).apply();

    expect(registry.entityAt(addr('mix.perc')), isNull);
    expect(registry.entityAt(addr('mix.percussion')), isNotNull);
    // Rename = refactor: the referent followed the address.
    expect(registry.referencesOf(addr('voice.bells')), {
      addr('mix.percussion'),
    });
  });

  test('a decoded inverse move leaves the references it held alone', () {
    ProjectRegistry afterTheMove() => ProjectRegistry()
      ..createEntity(addr('clip.b'))
      ..createEntity(addr('voice.old'), references: {addr('clip.b')})
      ..createEntity(addr('voice.both'), references: {addr('clip.b')})
      ..createEntity(addr('voice.live'), references: {addr('clip.b')});
    final journaled = jsonDecode(
      jsonEncode(
        MoveEntityCommand(
          afterTheMove(),
          addr('clip.b'),
          addr('clip.a'),
          held: {
            addr('voice.old'): {addr('clip.b')},
            addr('voice.both'): {addr('clip.a'), addr('clip.b')},
          },
        ).toJson(),
      ),
    );

    final registry = afterTheMove();
    final command = codec.decode((journaled as Map).cast(), registry)..apply();

    expect(registry.referencesOf(addr('voice.old')), {addr('clip.b')});
    expect(registry.referencesOf(addr('voice.both')), {
      addr('clip.a'),
      addr('clip.b'),
    });
    expect(registry.referencesOf(addr('voice.live')), {addr('clip.a')});
    expect(command.entitiesTouched, isNot(contains(addr('voice.old'))));
  });

  test('decoded remove_entity replays the deletion', () {
    final journaled = RemoveEntityCommand(
      ProjectRegistry(),
      addr('clip.a'),
    ).toJson();

    final registry = ProjectRegistry();
    registry.createEntity(addr('clip.a'));
    codec.decode(journaled, registry).apply();

    expect(registry.entityAt(addr('clip.a')), isNull);
  });

  test('decoded update_payload replays the clip payload change', () {
    // A clip edit journals its new interpretation as an update_payload command.
    final original = ProjectRegistry();
    original.createEntity(addr('clip.phrase_a'), payload: {'v': 1});
    final journaled = UpdateEntityPayloadCommand(
      original,
      addr('clip.phrase_a'),
      {'v': 2, 'chain': const <Object?>[]},
    ).toJson();
    expect(journaled['type'], 'update_payload');

    // Replay onto a fresh registry seeded to the pre-edit state.
    final registry = ProjectRegistry();
    registry.createEntity(addr('clip.phrase_a'), payload: {'v': 1});
    codec.decode(journaled, registry).apply();

    expect(registry.entityAt(addr('clip.phrase_a'))!.payload, {
      'v': 2,
      'chain': const <Object?>[],
    });
  });

  test('an unknown command type throws a FormatException', () {
    expect(
      () => codec.decode({'type': 'frobnicate'}, ProjectRegistry()),
      throwsFormatException,
    );
  });

  test('a missing address field throws a FormatException', () {
    expect(
      () => codec.decode({'type': 'create_entity'}, ProjectRegistry()),
      throwsFormatException,
    );
  });
}
