import '../../../domain/project/entity_address.dart';
import '../../../domain/tracks/devices/device_section.dart';
import '../../../domain/tracks/devices/track_device.dart';

/// A device that is being dragged from the browser: one with its default settings,
/// a preset, or a patch as an audio effect.
class NewDeviceDrag {
  const NewDeviceDrag({
    required this.section,
    required this.create,
    this.preset,
    this.patch,
  });

  /// Where in a device line it goes.
  final DeviceSection section;

  /// Makes the device.
  final TrackDevice Function() create;

  /// The preset it is a copy of, or `null`.
  final EntityAddress? preset;

  /// The patch from the patches of the browser, or `null`. A patch can also make
  /// its sound on a track, instead of being an effect there.
  final EntityAddress? patch;
}
