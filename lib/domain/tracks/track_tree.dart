import '../project/commands/update_entity_payload_command.dart';
import '../project/commands/update_group_payload_command.dart';
import '../project/entity_address.dart';
import '../project/project_registry.dart';
import '../project/registry_command.dart';
import '../project/registry_entity.dart';
import '../project/registry_group.dart';
import '../project/registry_kinds.dart';
import '../project/registry_node.dart';
import 'devices/device_name_problem.dart';
import 'devices/device_names.dart';
import 'return_track.dart';
import 'track.dart';
import 'track_group.dart';
import 'track_payload.dart';

/// The `track.` part of a [ProjectRegistry], read as [TrackPayload]s, and the
/// rules one payload cannot check alone (design `docs/design/tracks.md` §3).
///
/// Holds nothing but the registry, so make one whenever it is needed. Writing
/// goes through registry commands. The registry does not know these rules:
/// [updateCommand] checks [validatePlacement], any other edit does so itself, and
/// a new send needs [validateSend].
class TrackTree {
  const TrackTree(this.registry);

  final ProjectRegistry registry;

  /// What is at [address], or `null` when it is not a track node. A group
  /// nothing was set on yet reads as a default [TrackGroup].
  TrackPayload? payloadAt(EntityAddress address) {
    if (address.kind != RegistryKinds.track) return null;
    return _payloadOf(registry.nodeAt(address));
  }

  /// The [Track] at [address], or `null` when there is none or it is a return
  /// or a group.
  Track? trackAt(EntityAddress address) => switch (payloadAt(address)) {
    final Track track => track,
    _ => null,
  };

  /// Every track, return and group in registry order, a group before its
  /// children.
  List<(EntityAddress, TrackPayload)> get all {
    final result = <(EntityAddress, TrackPayload)>[];
    void visit(RegistryNode node, EntityAddress address) {
      final payload = _payloadOf(node);
      if (payload != null) result.add((address, payload));
      if (node is! RegistryGroup) return;
      for (final child in node.children) {
        visit(child, address.child(child.name));
      }
    }

    for (final node in registry.childrenOfKind(RegistryKinds.track)) {
      visit(
        node,
        EntityAddress(kind: RegistryKinds.track, segments: [node.name]),
      );
    }
    return result;
  }

  /// Whether a send may target [address]: a top-level return.
  bool isReturn(EntityAddress address) =>
      address.isTopLevel && payloadAt(address) is ReturnTrack;

  /// Throws an [ArgumentError] unless the strip at [from] may send to [to]:
  /// [to] is a return, and not [from] itself.
  void validateSend(EntityAddress from, EntityAddress to) {
    if (!isReturn(to)) {
      throw ArgumentError.value('$to', 'to', 'a send must go to a return');
    }
    if (from == to) {
      throw ArgumentError.value('$to', 'to', 'a return cannot send to itself');
    }
  }

  /// Throws an [ArgumentError] when [payload] may not sit at [address]: call it
  /// before creating, moving, renaming or editing a track.
  ///
  /// - A return is top level only.
  /// - A device on a group may not share a name with a child track, seen from
  ///   either side: the group's devices and the new child's name.
  ///
  /// When a group is being moved or renamed, pass its current address as
  /// [movedFrom], so its children are found where they still are.
  void validatePlacement(
    EntityAddress address,
    TrackPayload payload, {
    EntityAddress? movedFrom,
  }) {
    if (address.kind != RegistryKinds.track) {
      throw ArgumentError.value('$address', 'address', 'not a track address');
    }
    if (payload is ReturnTrack && !address.isTopLevel) {
      throw ArgumentError.value(
        '$address',
        'address',
        'a return cannot be in a group',
      );
    }
    final parent = address.parent;
    final group = parent == null ? null : payloadAt(parent);
    if (group != null && group.deviceNames.contains(address.name)) {
      throw ArgumentError.value(
        '$address',
        'address',
        'a device on $parent already has this name',
      );
    }
    if (payload is TrackGroup) {
      final children = childTrackNames(movedFrom ?? address);
      for (final name in payload.deviceNames.where(children.contains)) {
        throw ArgumentError.value(
          name,
          'device name',
          DeviceNameProblem.childTrack.message,
        );
      }
    }
  }

  /// The command that gives the existing track, return or group at [address] a
  /// new [payload], or `null` when it already has it. Throws an [ArgumentError]
  /// when there is none, when [payload] is of another type, or when
  /// [validatePlacement] refuses it.
  RegistryCommand? updateCommand(EntityAddress address, TrackPayload payload) {
    final current = payloadAt(address);
    if (current?.type != payload.type) {
      throw ArgumentError.value(
        '$address',
        'address',
        'no ${payload.type.wire} is there',
      );
    }
    if (current == payload) return null;
    validatePlacement(address, payload);
    return payload is TrackGroup
        ? UpdateGroupPayloadCommand(registry, address, payload)
        : UpdateEntityPayloadCommand(registry, address, payload);
  }

  /// What is wrong with [name] for a device on the track at [address], or
  /// `null`. When renaming, pass the device's current name as [renaming].
  DeviceNameProblem? checkDeviceName(
    EntityAddress address,
    String name, {
    String? renaming,
  }) => DeviceNames.check(
    name,
    taken: {...?payloadAt(address)?.deviceNames}..remove(renaming),
    childTracks: childTrackNames(address),
  );

  /// The names of the tracks and groups directly in the group at [address];
  /// empty for anything else.
  Set<String> childTrackNames(EntityAddress address) => {
    for (final child in registry.childrenOfGroup(address)) child.name,
  };

  static TrackPayload? _payloadOf(RegistryNode? node) {
    final payload = switch (node) {
      final RegistryEntity entity => entity.payload,
      final RegistryGroup group => group.payload ?? TrackGroup(),
      _ => null,
    };
    return switch (payload) {
      final TrackPayload typed => typed,
      final Map<Object?, Object?> json => TrackPayload.fromJson(json.cast()),
      _ => null,
    };
  }
}
