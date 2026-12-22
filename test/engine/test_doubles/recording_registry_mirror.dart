import 'package:phi/domain/project/entity_address.dart';
import 'package:phi/domain/tracks/track_outline.dart';
import 'package:phi/engine/bridge/registry_mirror.dart';

/// A [RegistryMirror] test double that records every notification it receives,
/// so tests can assert which registry lifecycle events reached the mirror.
class RecordingRegistryMirror implements RegistryMirror {
  final List<EntityAddress> creates = [];
  final List<EntityAddress> deletes = [];
  final List<(EntityAddress, EntityAddress)> renames = [];
  final List<(EntityAddress, EntityAddress)> regroups = [];

  /// Every [onTrack]: the track, what is on it, and its renamed devices.
  final List<(EntityAddress, TrackOutline, Map<String, String>)> tracks = [];

  /// Every [onTrackVolume].
  final List<(EntityAddress, double)> volumes = [];

  /// One entry per [syncAll] (full sync) call — the snapshot of addresses each
  /// received, so a test can assert the boot / re-init re-sync fired and with
  /// what tree.
  final List<List<EntityAddress>> fullSyncs = [];

  @override
  void onCreate(EntityAddress address) => creates.add(address);

  @override
  void onDelete(EntityAddress address) => deletes.add(address);

  @override
  void onRename(EntityAddress from, EntityAddress to) =>
      renames.add((from, to));

  @override
  void onRegroup(EntityAddress from, EntityAddress to) =>
      regroups.add((from, to));

  @override
  void onTrack(
    EntityAddress address,
    TrackOutline outline, {
    Map<String, String> renamed = const {},
  }) => tracks.add((address, outline, renamed));

  @override
  void onTrackVolume(EntityAddress address, double volume) =>
      volumes.add((address, volume));

  @override
  void syncAll(Iterable<EntityAddress> addresses) =>
      fullSyncs.add(addresses.toList());
}
