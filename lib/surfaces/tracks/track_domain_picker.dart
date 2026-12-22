import 'package:flutter/widgets.dart';

import '../../design/widgets/select/phi_select.dart';
import '../../design/widgets/select/phi_select_option.dart';
import '../../domain/project/entity_address.dart';
import '../../engine/state/tracks/tracks_controller.dart';

/// Chooses the time domain a track runs in, and shows when that is gone.
class TrackDomainPicker extends StatelessWidget {
  const TrackDomainPicker({
    required this.controller,
    required this.address,
    required this.domain,
    super.key,
  });

  final TracksController controller;

  /// The track.
  final EntityAddress address;

  /// Its time domain now.
  final EntityAddress domain;

  @override
  Widget build(BuildContext context) => PhiSelect<EntityAddress>.flat(
    dense: true,
    value: domain,
    placeholder: '${_label(domain)} is gone',
    isPlaceholderWarning: true,
    options: [
      for (final domain in controller.domains)
        PhiSelectOption(value: domain, label: _label(domain)),
    ],
    onChanged: (domain) => controller.setDomain(address, domain),
  );

  static String _label(EntityAddress domain) => domain.segments.join('.');
}
