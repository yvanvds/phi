import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/project/entity_address.dart';
import 'package:phi/domain/project/project_command.dart';
import 'package:phi/domain/project/project_registry.dart';
import 'package:phi/domain/project/recovery/registry_command_codec.dart';
import 'package:phi/domain/project/registry_entity.dart';
import 'package:phi/domain/project/registry_group.dart';
import 'package:phi/domain/project/registry_node.dart';
import 'package:phi/domain/project/undo_scope.dart';

/// Runs commands the way a surface does, and checks for each one what every
/// track command promises: one undo step that restores the exact earlier
/// project, a redo that repeats it, and after each of these a journal that
/// reproduces the project.
class EditSession {
  /// [build] fills a registry. It is called twice: for the project being edited
  /// and for the "last save" that a crash recovery replays onto.
  EditSession(void Function(ProjectRegistry registry) build) {
    build(registry);
    build(recovered);
  }

  final ProjectRegistry registry = ProjectRegistry();

  /// What a crash recovery makes of the journal so far.
  final ProjectRegistry recovered = ProjectRegistry();
  late final UndoScope scope = UndoScope(id: 'tracks', recordCommand: _replay);

  void run(ProjectCommand? command) {
    expect(command, isNotNull, reason: 'the command changes something');
    final before = dump(registry);
    scope.run(command!);
    final after = dump(registry);
    expect(after, isNot(before));
    expect(dump(recovered), after, reason: 'crash after the edit');

    scope.undo();
    expect(dump(registry), before, reason: 'undo');
    expect(dump(recovered), before, reason: 'crash after the undo');
    scope.redo();
    expect(dump(registry), after, reason: 'redo');
    expect(dump(recovered), after, reason: 'crash after the redo');
  }

  /// Applies [command] to the "last save" by way of its journal line.
  void _replay(ProjectCommand command) {
    final line = jsonEncode(command.toJson());
    const RegistryCommandCodec()
        .decode((jsonDecode(line) as Map).cast(), recovered)
        .apply();
  }

  void dispose() {
    scope.dispose();
    registry.dispose();
    recovered.dispose();
  }

  /// Every node in order, with its payload's type and contents, the references
  /// it declares and who refers to it.
  static List<String> dump(ProjectRegistry registry) {
    final lines = <String>[];
    void visit(RegistryNode node, EntityAddress address) {
      final payload = switch (node) {
        final RegistryEntity entity => entity.payload,
        final RegistryGroup group => group.payload,
        _ => null,
      };
      final type = payload is Map ? 'Map' : '${payload.runtimeType}';
      final references = registry.referencesOf(address).map((a) => '$a');
      final referrers = registry.referrersOf(address).map((a) => '$a');
      final contents = jsonEncode(payload);
      lines.add(
        '$address $type $contents '
        '-> ${references.toList()..sort()} <- ${referrers.toList()..sort()}',
      );
      if (node is! RegistryGroup) return;
      for (final child in node.children) {
        visit(child, address.child(child.name));
      }
    }

    for (final kind in registry.kinds.toList()..sort()) {
      for (final node in registry.childrenOfKind(kind)) {
        visit(node, EntityAddress(kind: kind, segments: [node.name]));
      }
    }
    return lines;
  }
}
