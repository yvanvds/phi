import '../../project/commands/batch_command.dart';
import '../../project/commands/create_entity_command.dart';
import '../../project/entity_address.dart';
import '../../project/name_slug.dart';
import '../../project/project_registry.dart';
import '../../project/registry_command.dart';
import '../../project/registry_kinds.dart';
import '../device_preset.dart';
import '../devices/device_section.dart';
import '../devices/track_device.dart';
import '../track.dart';
import '../track_payload.dart';
import '../track_tree.dart';
import 'device_line.dart';
import 'patch_effects.dart';
import 'rack_chain_location.dart';

/// Builds the commands that edit the device line of a track, return or group
/// (design `docs/design/tracks.md` §3–§4). It never changes the registry itself:
/// the caller runs each command through its `UndoScope`, which records it.
///
/// - Every method returns **one** undo step, or `null` when nothing would
///   change.
/// - A command holds the new device line as it is now, so build it right before
///   running it.
/// - Devices are named, those inside MIDI racks included. An index counts within
///   the device's section, or within the rack chain given as `chain`.
/// - A track, device, chain or preset that does not exist, a device that does
///   not fit and a name that is refused throw an [ArgumentError]. Ask [accepts]
///   and `TrackTree.checkDeviceName` first to tell the user why.
class DeviceCommands {
  const DeviceCommands(this.registry);

  final ProjectRegistry registry;

  TrackTree get _tree => TrackTree(registry);

  /// Whether a device of [section] may go on [track], or in [chain] of a MIDI
  /// rack on it.
  bool accepts(
    EntityAddress track,
    DeviceSection section, {
    RackChainLocation? chain,
  }) {
    final payload = _tree.payloadAt(track);
    return payload != null &&
        DeviceLine(payload).accepts(section, chain: chain);
  }

  /// Adds [device] at [index], by default last in its section. It gets another
  /// name when its own is taken. An instrument replaces the current one. A patch
  /// used as an effect moves here from where it was ([PatchEffects]).
  RegistryCommand? addDevice(
    EntityAddress track,
    TrackDevice device, {
    int? index,
    RackChainLocation? chain,
  }) => _add(
    'add ${device.kindName}',
    track,
    device.section,
    device.withNamesApartFrom,
    index: index,
    chain: chain,
  );

  /// Adds a copy of the preset at [preset], placed and named as [addDevice]
  /// does. There is no link between the two afterwards.
  RegistryCommand? insertPreset(
    EntityAddress track,
    EntityAddress preset, {
    int? index,
    RackChainLocation? chain,
  }) {
    final saved = _presetAt(preset);
    return _add(
      'add $preset',
      track,
      saved.section,
      (taken) => saved.createDevice(taken: taken),
      index: index,
      chain: chain,
    );
  }

  /// Removes the device called [name], with everything inside it.
  RegistryCommand? removeDevice(EntityAddress track, String name) =>
      _edit('remove $name', track, (line) => line.remove(name));

  /// Moves the device called [name] to [index], its final position in its
  /// section or in [chain].
  RegistryCommand? moveDevice(
    EntityAddress track,
    String name,
    int index, {
    RackChainLocation? chain,
  }) => _edit(
    'move $name',
    track,
    (line) => line.move(name, index, chain: chain),
  );

  /// Renames the device called [name] to [newName].
  RegistryCommand? renameDevice(
    EntityAddress track,
    String name,
    String newName,
  ) {
    final problem = _tree.checkDeviceName(track, newName, renaming: name);
    if (problem != null) {
      throw ArgumentError.value(newName, 'newName', problem.message);
    }
    return _edit(
      'rename $name',
      track,
      (line) => line.replace(name, (device) => device.copyWith(name: newName)),
    );
  }

  /// Switches the device called [name] on or off.
  RegistryCommand? setDeviceActive(
    EntityAddress track,
    String name, {
    required bool active,
  }) => _edit(
    'switch $name ${active ? 'on' : 'off'}',
    track,
    (line) => line.replace(name, (device) => device.copyWith(active: active)),
  );

  /// Puts [device] in the place of the one with the same name: a parameter
  /// edit, or a change to a MIDI rack's chains.
  RegistryCommand? changeDevice(EntityAddress track, TrackDevice device) =>
      _edit(
        'change ${device.name}',
        track,
        (line) => line.replace(device.name, (_) => device),
      );

  /// Saves the device called [name] as a new preset, called [presetName] or
  /// else after the device. It gets a number when that name is taken.
  RegistryCommand savePreset(
    EntityAddress track,
    String name, {
    String? presetName,
  }) {
    final device = _payload(track).deviceNamed(name);
    if (device == null) {
      throw ArgumentError.value(name, 'name', 'no device has this name');
    }
    return CreateEntityCommand(
      registry,
      _presetAddress(presetName ?? name),
      payload: DevicePreset(device),
    );
  }

  // Helpers -----------------------------------------------------------------

  RegistryCommand? _add(
    String label,
    EntityAddress track,
    DeviceSection section,
    TrackDevice Function(Set<String> taken) make, {
    int? index,
    RackChainLocation? chain,
  }) {
    var payload = _payload(track);
    final patch = PatchEffects.patchOf(make(const {}));
    if (patch != null) payload = PatchEffects.without(payload, patch);
    final taken = {...payload.deviceNames, ..._tree.childTrackNames(track)};
    if (section == DeviceSection.instrument && payload is Track) {
      taken.remove(payload.instrument?.name);
    }
    final added = DeviceLine(payload)
        .insert(make(taken), index: index, chain: chain);
    final update = _tree.updateCommand(track, added);
    final elsewhere = PatchEffects(registry);
    final parts = [
      if (patch != null) ...[
        ...elsewhere.removeFromMix(patch),
        ...elsewhere.removeFromTracks(patch, except: track),
      ],
      ?update,
    ];
    return parts.isEmpty ? null : BatchCommand(label, parts);
  }

  RegistryCommand? _edit(
    String label,
    EntityAddress track,
    TrackPayload Function(DeviceLine line) change,
  ) {
    final update = _tree.updateCommand(
      track,
      change(DeviceLine(_payload(track))),
    );
    return update == null ? null : BatchCommand(label, [update]);
  }

  TrackPayload _payload(EntityAddress address) =>
      _tree.payloadAt(address) ??
      (throw ArgumentError.value('$address', 'track', 'no track is there'));

  /// `preset.<name>`, or the first of `<name>_2`, `<name>_3`, … that is free.
  EntityAddress _presetAddress(String name) {
    EntityAddress at(String leaf) =>
        EntityAddress(kind: RegistryKinds.preset, segments: [leaf]);
    var address = at(NameSlug.of(name, fallback: 'preset'));
    for (var n = 2; registry.contains(address); n++) {
      address = at(NameSlug.numbered(name, n, fallback: 'preset'));
    }
    return address;
  }

  DevicePreset _presetAt(EntityAddress address) {
    final payload = address.kind == RegistryKinds.preset
        ? registry.entityAt(address)?.payload
        : null;
    return switch (payload) {
      final DevicePreset preset => preset,
      final Map<Object?, Object?> json => DevicePreset.fromJson(json.cast()),
      _ => throw ArgumentError.value(
        '$address',
        'preset',
        'no preset is there',
      ),
    };
  }
}
