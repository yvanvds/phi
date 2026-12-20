import '../../../domain/project/entity_address.dart';
import '../../../domain/tracks/devices/device_section.dart';

/// The device being dragged by its handle: the one called [name] on [track].
class DeviceDrag {
  const DeviceDrag({
    required this.track,
    required this.name,
    required this.section,
  });

  final EntityAddress track;
  final String name;
  final DeviceSection section;
}
