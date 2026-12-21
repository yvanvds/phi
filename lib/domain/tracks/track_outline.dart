import 'package:flutter/foundation.dart';

import 'devices/device_params.dart';
import 'track.dart';
import 'track_payload.dart';
import 'track_type.dart';

/// What live code knows of a track, group or return besides its address (design
/// `docs/design/tracks.md` §10).
@immutable
class TrackOutline {
  const TrackOutline({
    required this.type,
    required this.volume,
    this.slots = const [],
    this.devices = const {},
  });

  factory TrackOutline.of(TrackPayload payload) => TrackOutline(
    type: payload.type,
    volume: payload.volume,
    slots: payload is Track
        ? [for (final slot in payload.slots) slot != null]
        : const [],
    devices: {
      for (final device in payload.allDevices)
        device.name: DeviceParams.valuesOf(device),
    },
  );

  final TrackType type;

  /// The saved fader.
  final double volume;

  /// Per row, whether it holds a clip.
  final List<bool> slots;

  /// The saved parameters of each device, those inside racks included.
  final Map<String, Map<String, double>> devices;

  @override
  bool operator ==(Object other) =>
      other is TrackOutline &&
      other.type == type &&
      other.volume == volume &&
      listEquals(other.slots, slots) &&
      listEquals([...other.devices.keys], [...devices.keys]) &&
      devices.keys.every(
        (name) => mapEquals(other.devices[name], devices[name]),
      );

  @override
  int get hashCode => Object.hash(
    type,
    volume,
    Object.hashAll(slots),
    Object.hashAll(devices.keys),
  );
}
