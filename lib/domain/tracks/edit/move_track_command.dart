import '../../patcher/patch_tree.dart';
import '../../project/commands/batch_command.dart';
import '../../project/commands/move_entity_command.dart';
import '../../project/commands/update_entity_payload_command.dart';
import '../../project/entity_address.dart';
import '../../project/project_registry.dart';
import '../../project/registry_command.dart';

/// Moves or renames the track, group or return at [from] to [to]. The patches
/// that play on it, or on something in it, follow.
///
/// `PatchPayload.placement` is not a registry reference, so a plain
/// [MoveEntityCommand] leaves it behind. Both [apply] and [revert] move first
/// and then update the patches: the engine keeps a patch playing through a move,
/// but not when its track is not there yet.
class MoveTrackCommand implements RegistryCommand {
  MoveTrackCommand(this.registry, this.from, this.to, {int? index})
    : _move = MoveEntityCommand(registry, from, to, index: index);

  final ProjectRegistry registry;
  final EntityAddress from;
  final EntityAddress to;
  final MoveEntityCommand _move;

  List<RegistryCommand> _placements = const [];

  /// The patches that already named a track at [to], left over from a deleted
  /// one. [revert] leaves them alone.
  Set<EntityAddress> _leftOver = const {};

  @override
  String get label => _move.label;

  @override
  Set<EntityAddress> get entitiesTouched => {
    ..._move.entitiesTouched,
    for (final placement in _placements) ...placement.entitiesTouched,
  };

  @override
  void apply() {
    _leftOver = {
      for (final (patch, payload) in PatchTree(registry).all)
        if (_moved(payload.placement, to, from) != null) patch,
    };
    _move.apply();
    _placements = _follow(from, to);
  }

  @override
  RegistryCommand revert() {
    final back = _move.revert();
    return BatchCommand('undo $label', [
      back,
      ..._follow(to, from, except: _leftOver),
    ]);
  }

  @override
  Map<String, Object?> toJson() =>
      BatchCommand(label, [_move, ..._placements]).toJson();

  /// Points the patches placed in [old] at the same place in [now]. Returns the
  /// commands, already applied.
  List<RegistryCommand> _follow(
    EntityAddress old,
    EntityAddress now, {
    Set<EntityAddress> except = const {},
  }) {
    final commands = [
      for (final (patch, payload) in PatchTree(registry).all)
        if (!except.contains(patch))
          if (_moved(payload.placement, old, now) case final placement?)
            UpdateEntityPayloadCommand(
              registry,
              patch,
              payload.withPlacement(placement).toJson(),
            ),
    ];
    for (final command in commands) {
      command.apply();
    }
    return commands;
  }

  /// [placement] after a move of [old] to [now], or `null` when it is not in
  /// [old].
  static EntityAddress? _moved(
    EntityAddress? placement,
    EntityAddress old,
    EntityAddress now,
  ) {
    if (placement == null) return null;
    if (placement != old && !placement.isDescendantOf(old)) return null;
    return EntityAddress(
      kind: now.kind,
      segments: [
        ...now.segments,
        ...placement.segments.skip(old.segments.length),
      ],
    );
  }
}
