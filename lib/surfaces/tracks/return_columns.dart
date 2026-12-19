import 'package:flutter/widgets.dart';

import '../../engine/state/tracks/track_strip.dart';
import '../../engine/state/tracks/tracks_controller.dart';
import 'track_column.dart';
import 'track_drop_spot.dart';

/// The columns of the returns, side by side.
class ReturnColumns extends StatelessWidget {
  const ReturnColumns({
    required this.controller,
    required this.returns,
    super.key,
  });

  final TracksController controller;
  final List<TrackStrip> returns;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, strip) in returns.indexed)
          TrackColumn(
            key: ObjectKey(strip),
            controller: controller,
            strip: strip,
            leading: TrackDropSpot(before: strip),
            trailing: TrackDropSpot(before: returns.elementAtOrNull(i + 1)),
          ),
      ],
    ),
  );
}
