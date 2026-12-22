import 'dart:async';

import '../../domain/project/entity_address.dart';
import '../../domain/project/project_registry.dart';
import '../../domain/project/registry_event.dart';
import '../../domain/project/registry_group.dart';
import '../../domain/project/registry_kinds.dart';
import '../../domain/project/registry_node.dart';
import '../../domain/tracks/devices/device_renames.dart';
import '../../domain/tracks/track_outline.dart';
import '../../domain/tracks/track_payload.dart';
import '../../domain/tracks/track_tree.dart';
import 'registry_mirror.dart';

/// What the mirror knows of a track: what is stored, and where the fader is.
typedef _KnownTrack = ({TrackPayload payload, double volume});

/// Pumps a [ProjectRegistry]'s lifecycle events into a [RegistryMirror],
/// classifying each move into a rename or a regroup (design
/// `docs/design/project-registry.md` §8).
///
/// This is the one place that adapts the domain's neutral [RegistryEvent]
/// stream onto the mirror's create / rename / delete / regroup vocabulary, so
/// the mirror implementation stays free of registry details. [bind] follows the
/// active registry — call it again after a New/Open swaps the tree and the
/// previous subscription is dropped first, so exactly one registry is mirrored
/// at a time; [dispose] detaches for good.
///
/// For a track the mirror also needs what is on it ([RegistryMirror.onTrack]). An
/// edit of that is no lifecycle event, so the binder listens to the registry too
/// and compares. A fader can also move without an edit: [syncVolume].
class RegistryMirrorBinder {
  /// Wraps [_mirror]; nothing is observed until the first [bind].
  RegistryMirrorBinder(this._mirror);

  final RegistryMirror _mirror;
  StreamSubscription<RegistryEvent>? _subscription;
  ProjectRegistry? _boundRegistry;

  /// The tracks the mirror has heard of, with what it knows of each: `null` when
  /// only the address.
  Map<EntityAddress, _KnownTrack?> _tracks = {};
  bool _isPushScheduled = false;

  /// The registry currently observed, or `null` before the first [bind] and
  /// after [dispose].
  ProjectRegistry? get boundRegistry => _boundRegistry;

  /// Observe [registry], forwarding its events to the mirror. Idempotent when
  /// [registry] is already bound; otherwise the previous subscription is
  /// cancelled first.
  void bind(ProjectRegistry registry) {
    if (identical(registry, _boundRegistry)) return;
    _detach();
    _boundRegistry = registry..addListener(_scheduleTracks);
    _subscription = registry.events.listen(_forward);
  }

  /// Push a **full sync** of the bound registry to the mirror — every group and
  /// entity, parents before children — via [RegistryMirror.syncAll]. A no-op
  /// before the first [bind].
  ///
  /// This is the boot / re-init entry point (design `docs/design/live-coding.md`
  /// §3): the engine calls it once the interpreter is (re)ready — at start, and
  /// again after a `System` close/init blanks the embedded Python — so the fresh
  /// name table is repopulated from the current tree. Idempotent: the incremental
  /// [bind] stream keeps the mirror in step from there.
  void resync() {
    final registry = _boundRegistry;
    if (registry == null) return;
    _mirror.syncAll(_allAddresses(registry));
    _tracks = {
      for (final (address, _) in TrackTree(registry).all) address: null,
    };
    _pushTracks();
  }

  /// The fader of [track] stands at [volume]. Tells the mirror when that is news to
  /// it. A track it has not heard of yet has to be offered again later.
  void syncVolume(EntityAddress track, double volume) {
    final known = _tracks[track];
    if (known == null || known.volume == volume) return;
    _tracks[track] = (payload: known.payload, volume: volume);
    _mirror.onTrackVolume(track, volume);
  }

  /// Live code moved the fader of [track] to [volume]. The mirror already knows,
  /// and may be further on in a fade, so it is not told.
  void volumeFromCode(EntityAddress track, double volume) {
    final known = _tracks[track];
    if (known == null) return;
    _tracks[track] = (payload: known.payload, volume: volume);
  }

  /// Stop mirroring and release the subscription.
  void dispose() => _detach();

  void _detach() {
    _subscription?.cancel();
    _subscription = null;
    _boundRegistry?.removeListener(_scheduleTracks);
    _boundRegistry = null;
    _tracks = {};
  }

  /// A change comes before its event, and a drag makes many: look once, after
  /// this turn.
  void _scheduleTracks() {
    if (_isPushScheduled) return;
    _isPushScheduled = true;
    scheduleMicrotask(() {
      _isPushScheduled = false;
      _pushTracks();
    });
  }

  /// Pushes the tracks that changed since the last time. One that the mirror has
  /// not heard of waits for its event.
  void _pushTracks() {
    final registry = _boundRegistry;
    if (registry == null) return;
    for (final (address, payload) in TrackTree(registry).all) {
      if (!_tracks.containsKey(address)) continue;
      final known = _tracks[address];
      final before = known?.payload;
      if (before == payload) continue;
      _tracks[address] = (
        payload: payload,
        // As `_sync_track` does it: only a new saved volume moves the fader.
        volume: known == null || known.payload.volume != payload.volume
            ? payload.volume
            : known.volume,
      );
      final outline = TrackOutline.of(payload);
      if (before != null && TrackOutline.of(before) == outline) continue;
      _mirror.onTrack(
        address,
        outline,
        renamed: before == null
            ? const {}
            : DeviceRenames.between(before, payload),
      );
    }
  }

  /// Follows the addresses that [event] changes.
  void _followTracks(RegistryEvent event) {
    switch (event) {
      case RegistryEntityCreated(:final address):
        if (address.kind != RegistryKinds.track) return;
        _tracks[address] = null;
        _hearGroups(address);
      case RegistryEntityDeleted(:final address):
        if (address.kind != RegistryKinds.track) return;
        _tracks.removeWhere(
          (a, _) => a == address || a.isDescendantOf(address),
        );
      case RegistryEntityMoved(:final from, :final to):
        if (from.kind != RegistryKinds.track) return;
        _tracks = {
          for (final MapEntry(key: address, value: known) in _tracks.entries)
            if (address == from)
              to: known
            else if (address.isDescendantOf(from))
              EntityAddress(
                kind: to.kind,
                segments: [
                  ...to.segments,
                  ...address.segments.skip(from.segments.length),
                ],
              ): known
            else
              address: known,
        };
        _hearGroups(to);
    }
    _pushTracks();
  }

  /// The groups that were made on the way to [address] have no event of their own.
  void _hearGroups(EntityAddress address) {
    for (var group = address.parent; group != null; group = group.parent) {
      _tracks.putIfAbsent(group, () => null);
    }
  }

  /// Every node address in [registry] across all kinds, in pre-order (a group
  /// precedes its descendants) so a full sync rebuilds parents first.
  static List<EntityAddress> _allAddresses(ProjectRegistry registry) {
    final addresses = <EntityAddress>[];
    void visit(RegistryNode node, EntityAddress address) {
      addresses.add(address);
      if (node is RegistryGroup) {
        for (final child in node.children) {
          visit(child, address.child(child.name));
        }
      }
    }

    for (final kind in registry.kinds) {
      for (final child in registry.childrenOfKind(kind)) {
        visit(child, EntityAddress(kind: kind, segments: [child.name]));
      }
    }
    return addresses;
  }

  void _forward(RegistryEvent event) {
    switch (event) {
      case RegistryEntityCreated(:final address):
        _mirror.onCreate(address);
      case RegistryEntityDeleted(:final address):
        _mirror.onDelete(address);
      case RegistryEntityMoved(:final from, :final to):
        if (_sameParent(from, to)) {
          _mirror.onRename(from, to);
        } else {
          _mirror.onRegroup(from, to);
        }
    }
    _followTracks(event);
  }

  /// Whether [a] and [b] share a parent group — same kind, identical group path
  /// — the mark of a pure rename. Any group-path change is a regroup.
  static bool _sameParent(EntityAddress a, EntityAddress b) {
    if (a.kind != b.kind) return false;
    final ap = a.groupPath;
    final bp = b.groupPath;
    if (ap.length != bp.length) return false;
    for (var i = 0; i < ap.length; i++) {
      if (ap[i] != bp[i]) return false;
    }
    return true;
  }
}
