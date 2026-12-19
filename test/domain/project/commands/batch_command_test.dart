import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/project/commands/batch_command.dart';
import 'package:phi/domain/project/commands/create_entity_command.dart';
import 'package:phi/domain/project/commands/update_entity_payload_command.dart';
import 'package:phi/domain/project/entity_address.dart';
import 'package:phi/domain/project/project_registry.dart';
import 'package:phi/domain/project/recovery/registry_command_codec.dart';
import 'package:phi/domain/project/registry_exception.dart';

void main() {
  final a = EntityAddress.parse('clip.a');
  final b = EntityAddress.parse('clip.b');
  late ProjectRegistry registry;

  setUp(() => registry = ProjectRegistry());
  tearDown(() => registry.dispose());

  BatchCommand batch(ProjectRegistry target) => BatchCommand('two things', [
    CreateEntityCommand(target, a, payload: 1),
    UpdateEntityPayloadCommand(target, a, 2),
    CreateEntityCommand(target, b),
  ]);

  test('applies in order and reverts in reverse', () {
    final command = batch(registry)..apply();
    expect(registry.entityAt(a)!.payload, 2);
    expect(registry.contains(b), isTrue);
    expect(command.entitiesTouched, {a, b});

    command.revert();
    expect(registry.contains(a), isFalse);
    expect(registry.contains(b), isFalse);
  });

  test('a part that throws leaves nothing behind', () {
    registry.createEntity(b);
    expect(batch(registry).apply, throwsA(isA<RegistryException>()));
    expect(registry.contains(a), isFalse);
    expect(registry.contains(b), isTrue);
  });

  test('replays from its journal line', () {
    final line = jsonEncode(batch(ProjectRegistry()).toJson());
    const RegistryCommandCodec()
        .decode((jsonDecode(line) as Map).cast(), registry)
        .apply();
    expect(registry.entityAt(a)!.payload, 2);
    expect(registry.contains(b), isTrue);
  });

  test('a journal line without parts is refused', () {
    expect(
      () => const RegistryCommandCodec().decode({
        'type': 'batch',
        'label': 'x',
      }, registry),
      throwsFormatException,
    );
  });
}
