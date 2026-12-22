import 'package:flutter/widgets.dart';

import '../../../domain/project/entity_address.dart';

/// Tells the surface that a device was saved as the preset at [preset], so that the
/// browser can show it.
class PresetSaved extends Notification {
  const PresetSaved(this.preset);

  final EntityAddress preset;
}
