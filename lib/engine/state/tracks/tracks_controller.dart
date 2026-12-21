import 'package:flutter/foundation.dart';

import '../../../domain/patcher/patch_tree.dart';
import '../../../domain/project/delete_impact.dart';
import '../../../domain/project/entity_address.dart';
import '../../../domain/project/name_slug.dart';
import '../../../domain/project/project_command.dart';
import '../../../domain/project/project_registry.dart';
import '../../../domain/project/registry_command.dart';
import '../../../domain/project/registry_group.dart';
import '../../../domain/project/registry_kinds.dart';
import '../../../domain/project/registry_node.dart';
import '../../../domain/project/undo_scope.dart';
import '../../../domain/tracks/devices/device_name_problem.dart';
import '../../../domain/tracks/devices/midi_rack_device.dart';
import '../../../domain/tracks/devices/track_device.dart';
import '../../../domain/tracks/edit/device_commands.dart';
import '../../../domain/tracks/edit/patch_effects.dart';
import '../../../domain/tracks/edit/rack_chain_location.dart';
import '../../../domain/tracks/edit/slot_location.dart';
import '../../../domain/tracks/edit/track_commands.dart';
import '../../../domain/tracks/track.dart';
import '../../../domain/tracks/track_payload.dart';
import '../../../domain/tracks/track_tree.dart';
import 'live_tracks.dart';
import 'track_buses.dart';
import 'track_strip.dart';

/// What the Tracks surface runs its edits through (issue #688, design
/// `docs/design/tracks.md` §7): each is one step in [undoScope]. The strips
/// themselves come from [live], which follows the project.
///
/// It notifies when the tracks, the time domains, the patches or where patches
/// are an effect change in the project.
///
/// A fader or send drag is `begin…`, any number of `drag…`, then `end…`, which
/// saves it as one step, or `cancel…`. Only one drag runs at a time.
///
/// It also holds which track is [selected], for the detail area, and the
/// [selectedSlot].
class TracksController extends ChangeNotifier {
  TracksController({
    required this._registry,
    required this.live,
    void Function(ProjectCommand command)? recordCommand,
  }) : undoScope = UndoScope(
         id: undoScopeId,
         label: 'Tracks',
         recordCommand: recordCommand,
       ) {
    _registry.addListener(_onRegistryChanged);
    _readProject();
  }

  static const String undoScopeId = 'tracks';

  /// The tracks as they sound.
  final LiveTracks live;

  final UndoScope undoScope;

  ProjectRegistry _registry;
  List<(EntityAddress, TrackPayload)> _tracks = const [];
  List<EntityAddress> _domains = const [];
  Map<EntityAddress, EntityAddress?> _patches = const {};

  /// The live value before the drag that is going on.
  double _beforeDrag = 0;

  TrackStrip? _selected;
  (TrackStrip, String)? _selectedSlot;

  /// The gesture behind the last device change, and the undo step it made.
  Object? _gesture;
  ProjectCommand? _gestureStep;

  TrackCommands get _commands => TrackCommands(_registry);
  DeviceCommands get _deviceCommands => DeviceCommands(_registry);

  /// The time domains of the project, in project order.
  List<EntityAddress> get domains => _domains;

  /// The selected track, return or group, or `null`. It stays selected through a
  /// rename or a move, until it is deleted.
  TrackStrip? get selected {
    final strip = _selected;
    if (strip == null) return null;
    return identical(live.stripAt(strip.address), strip) ? strip : null;
  }

  void select(TrackStrip strip) {
    if (identical(strip, _selected)) return;
    _selected = strip;
    notifyListeners();
  }

  /// The slot that Play launches when nothing was playing, or `null`. It follows
  /// its track through a rename or a move, and is gone when the slot is empty.
  SlotLocation? get selectedSlot {
    final (strip, id) = _selectedSlot ?? (null, '');
    if (strip == null || !identical(live.stripAt(strip.address), strip)) {
      return null;
    }
    final track = TrackTree(_registry).payloadAt(strip.address);
    return track is Track && track.slotById(id) != null
        ? SlotLocation(strip.address, id)
        : null;
  }

  void selectSlot(SlotLocation slot) {
    final strip = live.stripAt(slot.track);
    if (strip == null || slot == selectedSlot) return;
    _selectedSlot = (strip, slot.slotId);
    notifyListeners();
  }

  /// Follows the [registry] of another project, and forgets the undo history.
  void rebind(ProjectRegistry registry) {
    if (identical(registry, _registry)) return;
    _registry.removeListener(_onRegistryChanged);
    _registry = registry..addListener(_onRegistryChanged);
    undoScope.clear();
    _onRegistryChanged();
  }

  // Tracks --------------------------------------------------------------------

  void addTrack() => _run(_commands.addTrack());
  void addGroup() => _run(_commands.addGroup());
  void addReturn() => _run(_commands.addReturn());

  void rename(EntityAddress track, String name) =>
      _run(_commands.rename(track, name));

  void duplicate(EntityAddress track) => _run(_commands.duplicate(track));

  /// What still refers to [track] or to something in it.
  DeleteImpact impactOfDeleting(EntityAddress track) =>
      _registry.impactOfRemoving(track);

  /// Deletes [track], and the sends to it.
  void delete(EntityAddress track) => _run(_commands.delete(track));

  /// Whether [move] would change anything.
  bool canMove(
    EntityAddress track, {
    EntityAddress? group,
    EntityAddress? before,
  }) =>
      _exists(track) &&
      _commands.move(track, group: group, before: before) != null;

  /// Moves [track] into [group], or to the top level, in front of [before] or
  /// last.
  void move(
    EntityAddress track, {
    EntityAddress? group,
    EntityAddress? before,
  }) => _run(_commands.move(track, group: group, before: before));

  // Strip ---------------------------------------------------------------------

  void setColor(EntityAddress track, String color) =>
      _run(_commands.setColor(track, color));

  void setDomain(EntityAddress track, EntityAddress domain) =>
      _run(_commands.setDomain(track, domain));

  void toggleMute(TrackStrip strip) =>
      _run(_commands.setMuted(strip.address, muted: !strip.muted));

  void toggleSolo(TrackStrip strip) =>
      _run(_commands.setSoloed(strip.address, soloed: !strip.soloed));

  void beginVolumeDrag(TrackStrip strip) => _beforeDrag = strip.volume;

  void dragVolume(TrackStrip strip, double volume) =>
      live.setLiveVolume(strip.address, volume);

  void endVolumeDrag(TrackStrip strip) {
    if (!_exists(strip.address)) return;
    _run(_commands.setVolume(strip.address, strip.volume));
  }

  void cancelVolumeDrag(TrackStrip strip) =>
      live.setLiveVolume(strip.address, _beforeDrag);

  // Sends ---------------------------------------------------------------------

  /// The returns the send in [slot] of [track] can go to, or a new send for
  /// `null`. Empty when the strip has no room for another.
  List<EntityAddress> sendTargets(EntityAddress track, {int? slot}) {
    final strip = live.stripAt(track);
    if (strip == null || !_exists(track)) return const [];
    if (slot == null && strip.sends.length >= TrackBuses.sendSlots) {
      return const [];
    }
    return _commands.sendTargets(track, slot: slot);
  }

  void addSend(EntityAddress track, EntityAddress to) =>
      _run(_commands.addSend(track, to));

  void setSendTarget(EntityAddress track, int slot, EntityAddress to) =>
      _run(_commands.changeSend(track, slot, to: to));

  void setSendPreFader(
    EntityAddress track,
    int slot, {
    required bool preFader,
  }) => _run(_commands.changeSend(track, slot, preFader: preFader));

  void removeSend(EntityAddress track, int slot) =>
      _run(_commands.removeSend(track, slot));

  void dragSendLevel(TrackStrip strip, int slot, double level) =>
      live.setLiveSendLevel(strip.address, slot, level);

  void endSendLevelDrag(TrackStrip strip, int slot) {
    if (!_exists(strip.address) || slot >= strip.sends.length) return;
    _run(
      _commands.changeSend(strip.address, slot, level: strip.sends[slot].level),
    );
  }

  // Devices -------------------------------------------------------------------

  /// The patches [track] can get as an effect, each with the strip, track, group
  /// or return where it is one now, or `null`. [addDevice] moves it from there.
  Map<EntityAddress, EntityAddress?> patchesFor(EntityAddress track) => {
    for (final MapEntry(key: patch, value: place) in _patches.entries)
      if (place != track) patch: place,
  };

  /// Whether [patch] is in the project.
  bool hasPatch(EntityAddress? patch) => _patches.containsKey(patch);

  /// Where [patch] is an effect: a strip of the old mix, a track, a group or a
  /// return. `null` when it is none.
  EntityAddress? placeOfPatchEffect(EntityAddress patch) => _patches[patch];

  /// Adds [device] last in its section, or in [chain] of a MIDI rack. An
  /// instrument replaces the one that is there. A patch leaves the place where
  /// it was an effect.
  void addDevice(
    EntityAddress track,
    TrackDevice device, {
    RackChainLocation? chain,
  }) {
    if (!_deviceCommands.accepts(track, device.section, chain: chain)) return;
    _run(_deviceCommands.addDevice(track, device, chain: chain));
  }

  void removeDevice(EntityAddress track, String name) {
    if (_deviceAt(track, name) == null) return;
    _run(_deviceCommands.removeDevice(track, name));
  }

  /// Whether [moveDevice] would change anything.
  bool canMoveDevice(
    EntityAddress track,
    String name, {
    RackChainLocation? chain,
    String? before,
  }) => _moveDeviceCommand(track, name, chain, before) != null;

  /// Moves the device called [name] in front of the device [before], or last,
  /// in its section or in [chain] of a MIDI rack.
  void moveDevice(
    EntityAddress track,
    String name, {
    RackChainLocation? chain,
    String? before,
  }) => _run(_moveDeviceCommand(track, name, chain, before));

  /// Renames a device, making [newName] a valid name first. What is wrong with
  /// it when that cannot be done, else `null`.
  DeviceNameProblem? renameDevice(
    EntityAddress track,
    String name,
    String newName,
  ) {
    final device = _deviceAt(track, name);
    if (device == null) return null;
    final valid = NameSlug.of(newName, fallback: name);
    final problem = TrackTree(_registry)
        .checkDeviceName(track, valid, renaming: name);
    if (problem != null) return problem;
    _run(_deviceCommands.renameDevice(track, name, valid));
    return null;
  }

  void setDeviceActive(
    EntityAddress track,
    String name, {
    required bool active,
  }) {
    if (_deviceAt(track, name) == null) return;
    _run(_deviceCommands.setDeviceActive(track, name, active: active));
  }

  /// Puts what [change] makes of the device called [name] in its place.
  ///
  /// Changes in a row with the same [gesture], such as the field being typed in,
  /// are one undo step.
  void changeDevice(
    EntityAddress track,
    String name,
    TrackDevice Function(TrackDevice device) change, {
    Object? gesture,
  }) {
    final device = _deviceAt(track, name);
    if (device == null) return;
    final command = _deviceCommands.changeDevice(track, change(device));
    if (command == null) return;
    final continues =
        gesture != null &&
        gesture == _gesture &&
        identical(undoScope.lastCommand, _gestureStep) &&
        undoScope.lastEvent == UndoEvent.applied;
    continues ? undoScope.amend(command) : undoScope.run(command);
    _gesture = gesture;
    _gestureStep = undoScope.lastCommand;
  }

  // Helpers -------------------------------------------------------------------

  void _run(RegistryCommand? command) {
    if (command != null) undoScope.run(command);
  }

  TrackDevice? _deviceAt(EntityAddress track, String name) =>
      TrackTree(_registry).payloadAt(track)?.deviceNamed(name);

  /// The command of [moveDevice], or `null` when it cannot be done or would
  /// change nothing.
  RegistryCommand? _moveDeviceCommand(
    EntityAddress track,
    String name,
    RackChainLocation? chain,
    String? before,
  ) {
    final payload = TrackTree(_registry).payloadAt(track);
    final device = payload?.deviceNamed(name);
    if (payload == null ||
        device == null ||
        before == name ||
        !_deviceCommands.accepts(track, device.section, chain: chain) ||
        // A rack does not go inside itself.
        device.selfAndNested.any((nested) => nested.name == chain?.rack)) {
      return null;
    }
    final rack = chain == null ? null : payload.deviceNamed(chain.rack);
    final line = rack is MidiRackDevice
        ? rack.chains[chain!.chain].devices
        : payload.devices.where((other) => other.section == device.section);
    final others = [
      for (final other in line)
        if (other.name != name) other.name,
    ];
    final index = before == null ? -1 : others.indexOf(before);
    return _deviceCommands.moveDevice(
      track,
      name,
      index < 0 ? others.length : index,
      chain: chain,
    );
  }

  bool _exists(EntityAddress track) =>
      TrackTree(_registry).payloadAt(track) != null;

  void _onRegistryChanged() {
    if (_readProject()) notifyListeners();
  }

  /// Reads the tracks, domains and patches again. Whether they changed.
  bool _readProject() {
    final tracks = TrackTree(_registry).all;
    final domains = [
      for (final node in _registry.childrenOfKind(RegistryKinds.domain))
        ..._entitiesIn(
          node,
          EntityAddress(kind: RegistryKinds.domain, segments: [node.name]),
        ),
    ];
    final effects = PatchEffects(_registry);
    final patches = {
      for (final (patch, _) in PatchTree(_registry).all)
        patch: effects.placeOf(patch),
    };
    if (listEquals(tracks, _tracks) &&
        listEquals(domains, _domains) &&
        listEquals([...patches.keys], [..._patches.keys]) &&
        mapEquals(patches, _patches)) {
      return false;
    }
    _tracks = tracks;
    _patches = patches;
    _domains = List.unmodifiable(domains);
    return true;
  }

  static Iterable<EntityAddress> _entitiesIn(
    RegistryNode node,
    EntityAddress address,
  ) => node is RegistryGroup
      ? node.children.expand(
          (child) => _entitiesIn(child, address.child(child.name)),
        )
      : [address];

  @override
  void dispose() {
    _registry.removeListener(_onRegistryChanged);
    undoScope.dispose();
    super.dispose();
  }
}
