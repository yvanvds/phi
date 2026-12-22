import 'package:flutter/foundation.dart';

import '../../../domain/project/entity_address.dart';
import '../../../domain/project/project_registry.dart';
import '../../../domain/project/registry_command.dart';
import '../../../domain/project/registry_group.dart';
import '../../../domain/project/registry_kinds.dart';
import '../../../domain/project/undo_scope.dart';
import '../../../domain/tracks/device_preset.dart';
import '../../../domain/tracks/edit/clip_usage.dart';
import '../../../domain/tracks/edit/library_commands.dart';
import '../../../domain/tracks/edit/slot_commands.dart';
import '../../../domain/tracks/preset_tree.dart';

/// The clips and presets of the project, for the browser of the Tracks surface
/// (issue #692, design `docs/design/tracks.md` §7), and the edits that organise
/// them. Each edit is one step in [undoScope].
///
/// A part of the `TracksController`, which calls [read] on every change of the
/// project and notifies when that says there is something new.
class TracksLibrary {
  TracksLibrary(this._registry, this.undoScope) {
    read(_registry);
  }

  final UndoScope undoScope;
  ProjectRegistry _registry;

  List<(EntityAddress, {bool isGroup})> _clips = const [];
  List<(EntityAddress, DevicePreset)> _presets = const [];
  Map<EntityAddress, int> _slotCounts = const {};
  List<EntityAddress> _unusedClips = const [];

  LibraryCommands get _commands => LibraryCommands(_registry);

  /// The clips and the groups they are in, a group before what is in it.
  List<(EntityAddress, {bool isGroup})> get clips => _clips;

  List<(EntityAddress, DevicePreset)> get presets => _presets;

  /// The clips that no slot, state or other entity uses.
  List<EntityAddress> get unusedClips => _unusedClips;

  /// How many slots use [clip]. From two on they are ghosts of each other.
  int slotCountOf(EntityAddress clip) => _slotCounts[clip] ?? 0;

  /// Reads the clips and presets of [registry]. Whether they changed.
  bool read(ProjectRegistry registry) {
    _registry = registry;
    final usage = ClipUsage(registry);
    final clips = [
      for (final (address, node) in registry.nodesOfKind(RegistryKinds.clip))
        (address, isGroup: node is RegistryGroup),
    ];
    final slotCounts = {
      for (final (address, isGroup: _) in clips)
        address: usage.countOf(address),
    };
    final presets = PresetTree(registry).all;
    if (listEquals(clips, _clips) &&
        listEquals(presets, _presets) &&
        mapEquals(slotCounts, _slotCounts) &&
        listEquals(usage.unused, _unusedClips)) {
      return false;
    }
    _clips = List.unmodifiable(clips);
    _presets = List.unmodifiable(presets);
    _slotCounts = slotCounts;
    _unusedClips = usage.unused;
    return true;
  }

  /// Makes an empty group of clips. Returns where it is.
  EntityAddress addClipGroup() {
    final command = _commands.addClipGroup();
    undoScope.run(command);
    return command.address;
  }

  /// Renames a clip, a group or a preset to the slug of [name], with a number when
  /// that is taken. Everything that refers to it follows.
  void rename(EntityAddress address, String name) =>
      _run(_commands.rename(address, name));

  /// Whether [move] would change anything.
  bool canMove(EntityAddress address, EntityAddress? group) =>
      _commands.move(address, group) != null;

  /// Moves a clip or a group into [group], or to the top level.
  void move(EntityAddress address, EntityAddress? group) =>
      _run(_commands.move(address, group));

  /// Deletes a clip, a preset, or a group with everything in it.
  void delete(EntityAddress address) => _run(_commands.delete(address));

  /// Deletes the [unusedClips].
  void deleteUnusedClips() => _run(SlotCommands(_registry).deleteUnusedClips());

  void _run(RegistryCommand? command) {
    if (command != null) undoScope.run(command);
  }
}
