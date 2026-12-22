import '../../project/name_slug.dart';
import '../../project/name_validator.dart';
import 'device_name_problem.dart';
import 'track_device.dart';

/// The rules for device names (design `docs/design/tracks.md` §3).
///
/// `track.bass.filter` reads a device in live code, so a name follows the
/// registry name rule and may not hide something `phi` already offers on a
/// track. On a group it may not hide a child track either; only the registry
/// knows those, so `TrackTree` adds that check.
abstract final class DeviceNames {
  /// The names `phi` uses for the verbs and properties of a track, a group or
  /// `track` itself (§10). Tracks, groups and returns may not have them either:
  /// `TrackCommands` gives such a name a number.
  static const Set<String> reserved = {
    'play',
    'launch',
    'stop',
    'note',
    'off',
    'set',
    'fade',
    'volume',
    'mute',
    'muted',
    'solo',
    'soloed',
    'arm',
    'armed',
    'sends',
    'slots',
    'domain',
    'color',
    'name',
    'address',
  };

  /// What is wrong with [name], or `null`. [taken] holds the names of the
  /// track's other devices, [childTracks] those of a group's child tracks.
  static DeviceNameProblem? check(
    String name, {
    Iterable<String> taken = const [],
    Iterable<String> childTracks = const [],
  }) {
    if (!NameValidator.isValid(name)) return DeviceNameProblem.invalid;
    if (reserved.contains(name)) return DeviceNameProblem.reserved;
    if (taken.contains(name)) return DeviceNameProblem.taken;
    if (childTracks.contains(name)) return DeviceNameProblem.childTrack;
    return null;
  }

  /// A valid name made from [base]: itself when free, else `base_2`, `base_3`…
  /// For a group, include the child tracks' names in [taken].
  static String unique(String base, Iterable<String> taken) {
    final stem = NameSlug.of(base, fallback: 'device');
    final used = taken.toSet();
    if (check(stem, taken: used) == null) return stem;
    for (var n = 2; ; n++) {
      final suffix = '_$n';
      final room = NameValidator.maxLength - suffix.length;
      final name =
          '${stem.length > room ? stem.substring(0, room) : stem}$suffix';
      if (check(name, taken: used) == null) return name;
    }
  }

  /// The default name of a kind: its enum [kindName] in snake case.
  static String fromKind(String kindName) => kindName.replaceAllMapped(
    RegExp('[A-Z]'),
    (match) => '_${match[0]!.toLowerCase()}',
  );

  /// Throws an [ArgumentError] unless all [devices], nested ones included, have
  /// valid names that differ.
  static void validate(Iterable<TrackDevice> devices) {
    final seen = <String>{};
    for (final device in devices.expand((d) => d.selfAndNested)) {
      final problem = check(device.name, taken: seen);
      if (problem != null) {
        throw ArgumentError.value(device.name, 'device name', problem.message);
      }
      seen.add(device.name);
    }
  }
}
