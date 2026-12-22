import '../../fx/fx_kind.dart';
import '../../patcher/patch_payload.dart';
import '../../project/commands/batch_command.dart';
import '../../project/commands/create_entity_command.dart';
import '../../project/commands/create_group_command.dart';
import '../../project/commands/remove_entity_command.dart';
import '../../project/commands/remove_group_command.dart';
import '../../project/commands/reorder_child_command.dart';
import '../../project/commands/update_entity_payload_command.dart';
import '../../project/entity_address.dart';
import '../../project/name_slug.dart';
import '../../project/project_registry.dart';
import '../../project/registry_command.dart';
import '../../project/registry_kinds.dart';
import '../devices/device_names.dart';
import '../devices/instrument_device.dart';
import '../return_track.dart';
import '../track.dart';
import '../track_group.dart';
import '../track_payload.dart';
import '../track_send.dart';
import '../track_tree.dart';
import 'move_track_command.dart';

/// Builds the commands that add, move and remove whole tracks, groups and
/// returns, and that edit their strips (design `docs/design/tracks.md` §3, §7).
/// It never changes the registry itself: the caller runs each command through
/// its `UndoScope`, which records it.
///
/// - Every method returns **one** undo step, or `null` when nothing would
///   change or the edit is not allowed.
/// - A command holds the payloads as they are now, so build it right before
///   running it.
/// - A name that is taken, also by a device on the group around it, gets a
///   number. So does one that `phi` uses itself ([DeviceNames.reserved]), at
///   the top level and in a group: `stop` becomes `stop_2`.
/// - An address without a track, group or return throws an [ArgumentError].
class TrackCommands {
  const TrackCommands(this.registry);

  final ProjectRegistry registry;

  TrackTree get _tree => TrackTree(registry);

  /// A new track on `domain.main`, last in [group] or at the top level. It has no
  /// instrument unless one is given.
  CreateEntityCommand addTrack({
    EntityAddress? group,
    InstrumentDevice? instrument,
  }) => CreateEntityCommand(
    registry,
    _numbered('track', group: group),
    payload: Track(color: _nextColor, instrument: instrument),
  );

  /// Lets [patch] make its sound on [track], which may also be a group or a
  /// return.
  RegistryCommand? placePatch(EntityAddress patch, EntityAddress track) {
    _payload(track);
    return _place(patch, track);
  }

  /// [create] and in the same step lets [patch] make its sound on that new track.
  RegistryCommand addTrackForPatch(
    CreateEntityCommand create,
    EntityAddress patch,
  ) => BatchCommand('add ${create.address}', [
    create,
    ?_place(patch, create.address),
  ]);

  /// A new empty group, last at the top level.
  RegistryCommand addGroup() => CreateGroupCommand(
    registry,
    _numbered('group'),
    payload: TrackGroup(color: _nextColor),
  );

  /// A new return, after the others.
  RegistryCommand addReturn() => CreateEntityCommand(
    registry,
    _numbered('return'),
    payload: ReturnTrack(color: _nextColor),
  );

  /// Renames [address] to the slug of [name]. Everything that refers to it
  /// follows, and so do the patches that play on it.
  RegistryCommand? rename(EntityAddress address, String name) {
    _payload(address);
    if (name.trim().isEmpty) return null;
    final to = _free(
      address.parent,
      NameSlug.of(name, fallback: 'track'),
      current: address,
    );
    return to == address ? null : MoveTrackCommand(registry, address, to);
  }

  /// A copy of [address] right after it. A copied group has copies of
  /// everything in it.
  ///
  /// The slots of a copied track point at the same clips. A patch used as an
  /// effect is left out, because a patch can be an effect in only one place.
  RegistryCommand duplicate(EntityAddress address) {
    final payload = _payload(address);
    final copy = _free(address.parent, NameSlug.of('${address.name}_copy'));
    final index = registry.indexOf(address) + 1;
    if (payload is! TrackGroup) {
      return CreateEntityCommand(
        registry,
        copy,
        payload: _copyOf(payload),
        index: index,
      );
    }
    return BatchCommand('duplicate $address', [
      CreateGroupCommand(
        registry,
        copy,
        payload: _copyOf(payload),
        index: index,
      ),
      for (final (at, inside) in _tree.all)
        if (at.isDescendantOf(address))
          _create(
            EntityAddress(
              kind: at.kind,
              segments: [
                ...copy.segments,
                ...at.segments.skip(address.segments.length),
              ],
            ),
            _copyOf(inside),
          ),
    ]);
  }

  /// Deletes [address], a group with everything in it, and the sends to it.
  RegistryCommand delete(EntityAddress address) {
    final group = _payload(address) is TrackGroup;
    return BatchCommand('delete $address', [
      for (final (at, payload) in _tree.all)
        if (payload.sends.any((send) => send.to == address) && at != address)
          ?_tree.updateCommand(
            at,
            payload.copyWith(
              sends: [
                for (final send in payload.sends)
                  if (send.to != address) send,
              ],
            ),
          ),
      if (group)
        RemoveGroupCommand(registry, address)
      else
        RemoveEntityCommand(registry, address),
    ]);
  }

  /// Moves [address] into [group], or to the top level for `null`, in front of
  /// [before], or last for `null`.
  ///
  /// `null` when it is already there, for a group into itself, for a return into
  /// a group, and for a return among the tracks or a track among the returns.
  RegistryCommand? move(
    EntityAddress address, {
    EntityAddress? group,
    EntityAddress? before,
  }) {
    final payload = _payload(address);
    if (before == address) return null;
    if (before != null && before.parent != group) {
      throw ArgumentError.value('$before', 'before', 'is not in $group');
    }
    if (before != null && _isReturn(before) != payload is ReturnTrack) {
      return null;
    }
    if (group != null) {
      if (_payload(group) is! TrackGroup) {
        throw ArgumentError.value('$group', 'group', 'is not a group');
      }
      if (payload is ReturnTrack) return null;
      if (group == address || group.isDescendantOf(address)) return null;
    }
    final stays = address.parent == group;
    if (stays && siblingAfter(address) == before) return null;

    final names = [
      for (final node in _childrenOf(group))
        if (!stays || node != address.name) node,
    ];
    final index = before == null ? names.length : names.indexOf(before.name);
    if (stays) {
      return ReorderChildCommand(
        registry,
        kind: RegistryKinds.track,
        group: group,
        childName: address.name,
        fromIndex: registry.indexOf(address),
        toIndex: index,
      );
    }
    return MoveTrackCommand(
      registry,
      address,
      _free(group, address.name),
      index: index,
    );
  }

  /// What is shown right after [address]: the next track or group in the same
  /// group, or the next return. `null` for the last one.
  EntityAddress? siblingAfter(EntityAddress address) {
    final isReturn = _isReturn(address);
    return [
      for (final name in _childrenOf(address.parent)) _at(address.parent, name),
    ].skip(registry.indexOf(address) + 1).where((sibling) {
      return _isReturn(sibling) == isReturn;
    }).firstOrNull;
  }

  RegistryCommand? setColor(EntityAddress address, String color) =>
      _update(address, (payload) => payload.copyWith(color: color));

  RegistryCommand? setVolume(EntityAddress address, double volume) =>
      _update(address, (payload) => payload.copyWith(volume: volume));

  RegistryCommand? setMuted(EntityAddress address, {required bool muted}) =>
      _update(address, (payload) => payload.copyWith(muted: muted));

  /// `null` for a return, which has no solo.
  RegistryCommand? setSoloed(EntityAddress address, {required bool soloed}) =>
      _update(address, (payload) => payload.copyWith(soloed: soloed));

  /// Puts the track at [address] on the time domain [domain]. `null` for a group
  /// or a return, which has none.
  RegistryCommand? setDomain(EntityAddress address, EntityAddress domain) =>
      _update(
        address,
        (payload) =>
            payload is Track ? payload.copyWith(domain: domain) : payload,
      );

  /// Where the send in [slot] of [from] can go, or a new send for `null`: the
  /// returns, but not [from] itself, one it already sends to, or one that sends
  /// back to it.
  List<EntityAddress> sendTargets(EntityAddress from, {int? slot}) {
    final returns = {
      for (final (address, payload) in _tree.all)
        if (payload is ReturnTrack) address: payload,
    };
    final used = {
      for (final (i, send) in _payload(from).sends.indexed)
        if (i != slot) send.to,
    };
    bool sendsBack(EntityAddress to, Set<EntityAddress> seen) =>
        to == from ||
        seen.add(to) &&
            (returns[to]?.sends ?? const []).any(
              (send) => sendsBack(send.to, seen),
            );
    return [
      for (final address in returns.keys)
        if (!used.contains(address) && !sendsBack(address, {})) address,
    ];
  }

  /// Adds a send after the fader, at full level.
  RegistryCommand? addSend(EntityAddress from, EntityAddress to) {
    _tree.validateSend(from, to);
    return _updateSends(from, (sends) => [...sends, TrackSend(to: to)]);
  }

  /// Changes the given settings of the send in [slot].
  RegistryCommand? changeSend(
    EntityAddress from,
    int slot, {
    EntityAddress? to,
    double? level,
    bool? preFader,
  }) {
    if (to != null) _tree.validateSend(from, to);
    return _updateSends(
      from,
      (sends) => [
        for (final (i, send) in sends.indexed)
          i == slot
              ? send.copyWith(to: to, level: level, preFader: preFader)
              : send,
      ],
    );
  }

  RegistryCommand? removeSend(EntityAddress from, int slot) => _updateSends(
    from,
    (sends) => [
      for (final (i, send) in sends.indexed)
        if (i != slot) send,
    ],
  );

  // Helpers -----------------------------------------------------------------

  RegistryCommand? _update(
    EntityAddress address,
    TrackPayload Function(TrackPayload payload) change,
  ) => _tree.updateCommand(address, change(_payload(address)));

  RegistryCommand? _updateSends(
    EntityAddress address,
    List<TrackSend> Function(List<TrackSend> sends) change,
  ) => _update(
    address,
    (payload) => payload.copyWith(sends: change(payload.sends)),
  );

  RegistryCommand _create(EntityAddress address, TrackPayload payload) =>
      payload is TrackGroup
      ? CreateGroupCommand(registry, address, payload: payload)
      : CreateEntityCommand(registry, address, payload: payload);

  static TrackPayload _copyOf(TrackPayload payload) => payload.copyWith(
    effects: [
      for (final effect in payload.effects)
        if (effect.kind != FxKind.patcherInsert) effect,
    ],
  );

  TrackPayload _payload(EntityAddress address) =>
      _tree.payloadAt(address) ??
      (throw ArgumentError.value('$address', 'address', 'no track is there'));

  bool _isReturn(EntityAddress address) =>
      _tree.payloadAt(address) is ReturnTrack;

  Iterable<String> _childrenOf(EntityAddress? group) =>
      (group == null
              ? registry.childrenOfKind(RegistryKinds.track)
              : registry.childrenOfGroup(group))
          .map((node) => node.name);

  static EntityAddress _at(EntityAddress? group, String name) =>
      group?.child(name) ??
      EntityAddress(kind: RegistryKinds.track, segments: [name]);

  RegistryCommand? _place(EntityAddress patch, EntityAddress track) {
    final entity = registry.entityAt(patch);
    if (patch.kind != RegistryKinds.patch || entity == null) {
      throw ArgumentError.value('$patch', 'patch', 'no patch is there');
    }
    final payload = PatchPayload.of(entity.payload);
    if (payload.placement == track) return null;
    return UpdateEntityPayloadCommand(
      registry,
      patch,
      payload.withPlacement(track),
    );
  }

  /// The first of `<stem>_1`, `<stem>_2`, … that is free in [group].
  EntityAddress _numbered(String stem, {EntityAddress? group}) {
    final isFree = _freeIn(group);
    for (var n = 1; ; n++) {
      final address = _at(group, '${stem}_$n');
      if (isFree(address)) return address;
    }
  }

  /// Whether a new track in [group] can have a certain address.
  bool Function(EntityAddress address) _freeIn(EntityAddress? group) {
    final devices = group == null
        ? const <String>{}
        : _payload(group).deviceNames;
    return (address) =>
        !DeviceNames.reserved.contains(address.name) &&
        !registry.contains(address) &&
        !devices.contains(address.name);
  }

  /// [name] in [group], or the first of `<name>_2`, `<name>_3`, … that is free.
  /// The address that is being renamed, [current], counts as free.
  EntityAddress _free(
    EntityAddress? group,
    String name, {
    EntityAddress? current,
  }) {
    final isFree = _freeIn(group);
    var address = _at(group, name);
    for (var n = 2; address != current && !isFree(address); n++) {
      address = _at(group, NameSlug.numbered(name, n));
    }
    return address;
  }

  /// The colours in turn.
  String get _nextColor =>
      TrackPayload.colors[_tree.all.length % TrackPayload.colors.length];
}
