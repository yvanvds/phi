import 'track_device.dart';

/// One number of a device that live code reads and sets by [name]:
/// `track.bass.filter.cutoff = 800` (design `docs/design/tracks.md` §10).
///
/// `DeviceParams.of` lists those of a device.
class DeviceParam {
  const DeviceParam({
    required this.name,
    required this.value,
    required this._apply,
    this.min,
    this.max,
  });

  /// In snake case, like every name in live code.
  final String name;

  final double value;

  /// The lowest and highest value, or `null` when there is no limit.
  final double? min;
  final double? max;

  final TrackDevice Function(double value) _apply;

  /// The device with [value], put into range, for this parameter.
  TrackDevice withValue(double value) {
    var inRange = value;
    if (min case final min? when inRange < min) inRange = min;
    if (max case final max? when inRange > max) inRange = max;
    return _apply(inRange);
  }
}
