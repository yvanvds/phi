import '../../fx/fx_definition.dart';
import '../../fx/fx_kind.dart';
import '../../mix/mix_strip.dart';
import '../../project/commands/update_entity_payload_command.dart';
import '../../project/commands/update_group_payload_command.dart';
import '../../project/entity_address.dart';
import '../../project/project_registry.dart';
import '../../project/registry_command.dart';
import '../../project/registry_entity.dart';
import '../../project/registry_group.dart';
import '../../project/registry_kinds.dart';
import '../../project/registry_node.dart';
import '../devices/effect_device.dart';
import '../devices/track_device.dart';
import '../track_payload.dart';
import '../track_tree.dart';

/// Where patches are used as an audio effect: on a track, group or return, or as
/// an insert on the old Mix surface (design `docs/design/tracks.md` §11). A patch
/// can be an effect in only one place.
///
/// Holds nothing but the registry, so make one whenever it is needed.
class PatchEffects {
  const PatchEffects(this.registry);

  final ProjectRegistry registry;

  /// The patch that [device] plays as an effect, or `null`.
  static EntityAddress? patchOf(TrackDevice device) =>
      device is EffectDevice && device.kind == FxKind.patcherInsert
      ? device.fx.patch
      : null;

  /// [payload] without the effects that play [patch].
  static TrackPayload without(TrackPayload payload, EntityAddress patch) =>
      payload.copyWith(
        effects: [
          for (final effect in payload.effects)
            if (patchOf(effect) != patch) effect,
        ],
      );

  /// The strip, track, group or return that has [patch] as an effect, or `null`.
  EntityAddress? placeOf(EntityAddress patch) =>
      mixPlaceOf(patch) ?? _tracksWith(patch).firstOrNull?.$1;

  /// The `mix.` strip or group that has [patch] as an insert, or `null`.
  EntityAddress? mixPlaceOf(EntityAddress patch) =>
      _stripsWith(patch).firstOrNull?.$1;

  /// The commands that take [patch] off every track, group and return but
  /// [except].
  List<RegistryCommand> removeFromTracks(
    EntityAddress patch, {
    EntityAddress? except,
  }) => [
    for (final (address, payload) in _tracksWith(patch))
      if (address != except)
        ?TrackTree(registry).updateCommand(address, without(payload, patch)),
  ];

  /// The commands that take [patch] out of the inserts on the Mix surface. Its
  /// `fx.` stays, as it does when an insert is removed there.
  List<RegistryCommand> removeFromMix(EntityAddress patch) => [
    for (final (address, strip) in _stripsWith(patch))
      _updateStrip(
        address,
        strip.copyWith(
          inserts: [
            for (final insert in strip.inserts)
              if (_patchOfInsert(insert) != patch) insert,
          ],
        ),
      ),
  ];

  Iterable<(EntityAddress, TrackPayload)> _tracksWith(EntityAddress patch) =>
      TrackTree(registry).all.where(
        (track) => track.$2.effects.any((effect) => patchOf(effect) == patch),
      );

  List<(EntityAddress, MixStrip)> _stripsWith(EntityAddress patch) {
    final result = <(EntityAddress, MixStrip)>[];
    void visit(RegistryNode node, EntityAddress address) {
      final strip = switch (node) {
        final RegistryEntity entity => _stripOf(entity.payload),
        final RegistryGroup group => _stripOf(group.payload),
        _ => null,
      };
      if (strip != null &&
          strip.inserts.any((insert) => _patchOfInsert(insert) == patch)) {
        result.add((address, strip));
      }
      if (node is! RegistryGroup) return;
      for (final child in node.children) {
        visit(child, address.child(child.name));
      }
    }

    for (final node in registry.childrenOfKind(RegistryKinds.mix)) {
      visit(
        node,
        EntityAddress(kind: RegistryKinds.mix, segments: [node.name]),
      );
    }
    return result;
  }

  RegistryCommand _updateStrip(EntityAddress address, MixStrip strip) =>
      registry.groupAt(address) != null
      ? UpdateGroupPayloadCommand(registry, address, strip.toJson())
      : UpdateEntityPayloadCommand(registry, address, strip.toJson());

  static MixStrip? _stripOf(Object? payload) => switch (payload) {
    final MixStrip strip => strip,
    final Map<Object?, Object?> json => MixStrip.fromJson(json.cast()),
    _ => null,
  };

  /// The patch the `fx.` at [insert] wraps, or `null`.
  EntityAddress? _patchOfInsert(EntityAddress insert) {
    final FxDefinition fx;
    switch (registry.entityAt(insert)?.payload) {
      case final FxDefinition typed:
        fx = typed;
      case final Map<Object?, Object?> json:
        try {
          fx = FxDefinition.fromJson(json.cast());
        } on FormatException {
          return null;
        }
      default:
        return null;
    }
    return fx.kind == FxKind.patcherInsert ? fx.patch : null;
  }
}
