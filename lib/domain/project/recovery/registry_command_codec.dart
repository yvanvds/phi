import '../commands/batch_command.dart';
import '../commands/create_entity_command.dart';
import '../commands/create_group_command.dart';
import '../commands/move_entity_command.dart';
import '../commands/remove_entity_command.dart';
import '../commands/remove_group_command.dart';
import '../commands/reorder_child_command.dart';
import '../commands/update_entity_payload_command.dart';
import '../commands/update_group_payload_command.dart';
import '../entity_address.dart';
import '../project_registry.dart';
import '../registry_command.dart';
import '../store/entity_payload_codec.dart';
import '../store/registry_codecs.dart';

/// Reconstructs a [RegistryCommand] from the JSON a command's `toJson`
/// wrote to the journal — the read side of crash recovery (design
/// `docs/design/project-registry.md` §7).
///
/// Recovery is **domain-only replay**: each journal line is decoded back into a
/// command bound to the recovered [ProjectRegistry] and re-[RegistryCommand.apply]d
/// in order, so the pure-Dart tree ends up exactly as it was before the crash
/// (the engine is booted once from the final state, never during replay). This
/// codec is the inverse of the registry commands' `toJson`; it is
/// deliberately forward-only — replay never calls `revert`, because an undo is
/// journaled as the command [RegistryCommand.revert] returned.
///
/// The fine-grained clip-editor commands are *not* journaled directly (they
/// target a `MidiClip`, not the registry). Instead, a clip edit publishes its
/// new interpretation as an `update_payload` registry command on the `clip.`
/// entity (issue #135), which this codec reconstructs like any other — so a
/// crash replays the clip's edited state without needing note-level replay.
class RegistryCommandCodec {
  /// A const codec — it holds no state. [payloadCodecs] decodes the journaled
  /// payloads of the kinds it names; every other payload stays the JSON map it
  /// was journaled as.
  const RegistryCommandCodec({this.payloadCodecs = typedPayloadCodecs});

  /// The codecs of the kinds whose payloads are typed objects.
  final Map<String, EntityPayloadCodec> payloadCodecs;

  /// Decodes one journal entry ([json], a command's `toJson` map) into the
  /// command it recorded, bound to [registry] so replay mutates the recovered
  /// tree.
  ///
  /// Throws a [FormatException] when `type` is missing or names a command this
  /// codec does not know, so a corrupt or forward-incompatible journal fails
  /// loudly rather than silently dropping an edit.
  RegistryCommand decode(Map<String, Object?> json, ProjectRegistry registry) {
    final type = json['type'];
    switch (type) {
      case 'create_entity':
        return CreateEntityCommand(
          registry,
          _address(json, 'address'),
          payload: _payload(json),
          references: _references(json),
          index: _optionalInt(json, 'index'),
        );
      case 'create_group':
        return CreateGroupCommand(
          registry,
          _address(json, 'address'),
          payload: _payload(json),
          references: _references(json),
          index: _optionalInt(json, 'index'),
        );
      case 'move':
        return MoveEntityCommand(
          registry,
          _address(json, 'from'),
          _address(json, 'to'),
          held: _held(json),
          index: _optionalInt(json, 'index'),
        );
      case 'remove_entity':
        return RemoveEntityCommand(registry, _address(json, 'address'));
      case 'remove_group':
        return RemoveGroupCommand(registry, _address(json, 'address'));
      case 'reorder_child':
        final groupRaw = json['group'];
        return ReorderChildCommand(
          registry,
          kind: _string(json, 'kind'),
          group: groupRaw is String ? EntityAddress.parse(groupRaw) : null,
          childName: _string(json, 'child'),
          fromIndex: _int(json, 'from'),
          toIndex: _int(json, 'to'),
        );
      case 'update_payload':
        return UpdateEntityPayloadCommand(
          registry,
          _address(json, 'address'),
          _payload(json),
        );
      case 'update_group_payload':
        return UpdateGroupPayloadCommand(
          registry,
          _address(json, 'address'),
          _payload(json),
        );
      case 'batch':
        final parts = json['parts'];
        if (parts is! List) {
          throw FormatException('Journal batch is missing "parts": $json.');
        }
        return BatchCommand(_string(json, 'label'), [
          for (final part in parts) decode((part as Map).cast(), registry),
        ]);
      default:
        throw FormatException('Unknown journal command type: "$type".');
    }
  }

  /// The entry's payload, decoded for a kind in [payloadCodecs].
  Object? _payload(Map<String, Object?> json) {
    final raw = json['payload'];
    final codec = payloadCodecs[_address(json, 'address').kind];
    return codec == null ? raw : codec.decode(raw, codec.version);
  }

  EntityAddress _address(Map<String, Object?> json, String key) {
    final raw = json[key];
    if (raw is! String) {
      throw FormatException('Journal entry is missing string "$key": $json.');
    }
    return EntityAddress.parse(raw);
  }

  String _string(Map<String, Object?> json, String key) {
    final raw = json[key];
    if (raw is! String) {
      throw FormatException('Journal entry is missing string "$key": $json.');
    }
    return raw;
  }

  int _int(Map<String, Object?> json, String key) {
    final raw = json[key];
    if (raw is! num) {
      throw FormatException('Journal entry is missing number "$key": $json.');
    }
    return raw.toInt();
  }

  int? _optionalInt(Map<String, Object?> json, String key) =>
      json[key] == null ? null : _int(json, key);

  Map<EntityAddress, Set<EntityAddress>> _held(Map<String, Object?> json) {
    final raw = json['held'];
    if (raw == null) return const {};
    if (raw is! Map) {
      throw FormatException('Journal "held" must be a map: $raw.');
    }
    return {
      for (final MapEntry(:key, :value) in raw.entries)
        EntityAddress.parse(key as String): {
          for (final address in value as List)
            EntityAddress.parse(address as String),
        },
    };
  }

  Set<EntityAddress> _references(Map<String, Object?> json) {
    final raw = json['references'];
    if (raw == null) return const {};
    if (raw is! List) {
      throw FormatException('Journal "references" must be a list: $raw.');
    }
    return {for (final r in raw) EntityAddress.parse(r as String)};
  }
}
