import 'package:flutter/widgets.dart';

import '../../domain/project/entity_address.dart';
import '../../domain/tracks/track.dart';
import '../../engine/state/tracks/track_strip.dart';
import '../../engine/state/tracks/tracks_controller.dart';
import 'browser/new_device_drop.dart';
import 'browser/new_device_drop_target.dart';
import 'column_frame.dart';
import 'slots/track_slots.dart';
import 'slots/track_status_row.dart';
import 'track_column_header.dart';
import 'track_domain_picker.dart';
import 'track_drop_spot.dart';
import 'track_drop_target.dart';
import 'track_sends.dart';
import 'track_strip_controls.dart';

/// The column of a track, a group's own bus or a return. Only a track has slots.
/// A device from the browser can be dropped anywhere on it.
class TrackColumn extends StatelessWidget {
  const TrackColumn({
    required this.controller,
    required this.strip,
    required this.leading,
    required this.trailing,
    super.key,
  });

  final TracksController controller;
  final TrackStrip strip;

  /// Where a column dropped on the left half goes, and on the right half.
  final TrackDropSpot leading;
  final TrackDropSpot trailing;

  /// On the column of the track at [address].
  static Key keyFor(EntityAddress address) => Key('TrackColumn.$address');

  @override
  Widget build(BuildContext context) => TrackDropTarget(
    controller: controller,
    leading: leading,
    trailing: trailing,
    forReturns: strip.isReturn,
    child: NewDeviceDropTarget(
      canDrop: (drag) => NewDeviceDrop.canDropOnColumn(controller, drag, strip),
      onDrop: (context, drag, position) =>
          NewDeviceDrop.onColumn(context, controller, drag, strip, position),
      child: ListenableBuilder(
        listenable: Listenable.merge([strip, controller]),
        builder: (context, _) => ColumnFrame(
          key: keyFor(strip.address),
          header: TrackColumnHeader(controller: controller, strip: strip),
          slots: strip.payload is Track
              ? TrackSlots(controller: controller, strip: strip)
              : null,
          status: strip.payload is Track
              ? TrackStatusRow(controller: controller, strip: strip)
              : null,
          sends: TrackSends(controller: controller, strip: strip),
          strip: TrackStripControls(controller: controller, strip: strip),
          footer: switch (strip.payload) {
            final Track track => TrackDomainPicker(
              controller: controller,
              address: strip.address,
              domain: track.domain,
            ),
            _ => null,
          },
        ),
      ),
    ),
  );
}
