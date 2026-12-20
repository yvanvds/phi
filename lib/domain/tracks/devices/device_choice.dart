import 'track_device.dart';

/// One device a user can add, as a menu or browser offers it.
class DeviceChoice {
  const DeviceChoice({required this.label, required this.create, this.group});

  final String label;

  /// The heading it goes under, or `null` for none.
  final String? group;

  /// Makes a fresh device with default settings.
  final TrackDevice Function() create;
}
