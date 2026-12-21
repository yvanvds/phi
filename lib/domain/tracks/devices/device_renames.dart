import '../track_payload.dart';
import 'device_params.dart';
import 'track_device.dart';

/// Finds the devices that only got another name between two versions of a track,
/// so that what refers to them by name can follow: live code, and the values it
/// set.
///
/// A device has nothing but its name to know it by. One that is gone and one that
/// is new count as the same device when their kind and parameters are equal.
abstract final class DeviceRenames {
  /// Old → new name.
  static Map<String, String> between(TrackPayload before, TrackPayload after) {
    final oldNames = before.deviceNames;
    final newNames = after.deviceNames;
    final added = [
      for (final device in after.allDevices)
        if (!oldNames.contains(device.name)) device,
    ];
    final renamed = <String, String>{};
    for (final device in before.allDevices) {
      if (newNames.contains(device.name)) continue;
      final index = added.indexWhere((other) => _areAlike(device, other));
      if (index >= 0) renamed[device.name] = added.removeAt(index).name;
    }
    return renamed;
  }

  static bool _areAlike(TrackDevice a, TrackDevice b) {
    if (a.section != b.section || a.kindName != b.kindName) return false;
    final values = DeviceParams.valuesOf(a);
    return DeviceParams.valuesOf(b).entries
        .every((param) => values[param.key] == param.value);
  }
}
