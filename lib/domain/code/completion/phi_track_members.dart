import '../../tracks/track_type.dart';

/// What the `track` namespace answers to besides the names in the project
/// (design `docs/design/tracks.md` §10), for the completion popup.
///
/// These are the tables of `python/phi/__init__.py`, as `phiMethodTable` is for
/// the other namespaces. `phi_track_members_drift_test.dart` compares them, and
/// checks that `DeviceNames.reserved` has every name.
abstract final class PhiTrackMembers {
  /// `track.`
  static const List<String> rootVerbs = ['stop'];

  /// `track.bass.`
  static const List<String> trackVerbs = [
    'play',
    'launch',
    'stop',
    'note',
    'off',
    'set',
    'fade',
  ];
  static const List<String> groupVerbs = ['stop', 'set', 'fade'];
  static const List<String> returnVerbs = ['set', 'fade'];

  /// Attributes of a track, a group and a return.
  static const List<String> properties = ['volume'];

  /// `track.bass.filter.`, after its parameters.
  static const List<String> deviceVerbs = ['set', 'fade'];

  static List<String> verbsOf(TrackType type) => switch (type) {
    TrackType.track => trackVerbs,
    TrackType.group => groupVerbs,
    TrackType.returnBus => returnVerbs,
  };
}
