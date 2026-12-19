import 'package:flutter/foundation.dart';

import '../../../domain/project/delete_impact.dart';
import '../../../domain/project/entity_address.dart';
import '../../../domain/project/project_command.dart';
import '../../../domain/project/project_registry.dart';
import '../../../domain/project/registry_command.dart';
import '../../../domain/project/registry_group.dart';
import '../../../domain/project/registry_kinds.dart';
import '../../../domain/project/registry_node.dart';
import '../../../domain/project/undo_scope.dart';
import '../../../domain/tracks/edit/track_commands.dart';
import '../../../domain/tracks/track_payload.dart';
import '../../../domain/tracks/track_tree.dart';
import 'live_tracks.dart';
import 'track_buses.dart';
import 'track_strip.dart';

/// What the Tracks surface runs its edits through (issue #688, design
/// `docs/design/tracks.md` §7): each is one step in [undoScope]. The strips
/// themselves come from [live], which follows the project.
///
/// It notifies when the tracks or the time domains in the project change.
///
/// A fader or send drag is `begin…`, any number of `drag…`, then `end…`, which
/// saves it as one step, or `cancel…`. Only one drag runs at a time.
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

  /// The live value before the drag that is going on.
  double _beforeDrag = 0;

  TrackCommands get _commands => TrackCommands(_registry);

  /// The time domains of the project, in project order.
  List<EntityAddress> get domains => _domains;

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

  // Helpers -------------------------------------------------------------------

  void _run(RegistryCommand? command) {
    if (command != null) undoScope.run(command);
  }

  bool _exists(EntityAddress track) =>
      TrackTree(_registry).payloadAt(track) != null;

  void _onRegistryChanged() {
    if (_readProject()) notifyListeners();
  }

  /// Reads the tracks and domains again. Whether they changed.
  bool _readProject() {
    final tracks = TrackTree(_registry).all;
    final domains = [
      for (final node in _registry.childrenOfKind(RegistryKinds.domain))
        ..._entitiesIn(
          node,
          EntityAddress(kind: RegistryKinds.domain, segments: [node.name]),
        ),
    ];
    if (listEquals(tracks, _tracks) && listEquals(domains, _domains)) {
      return false;
    }
    _tracks = tracks;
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
