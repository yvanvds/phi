import 'package:material_ui/material_ui.dart';

import '../../design/tokens/phi_spacing.dart';
import '../../design/tokens/phi_type.dart';
import '../../domain/session/session_state.dart';
import '../../engine/engine.dart';
import '../../engine/state/tracks/track_strip.dart';
import '../../engine/state/tracks/track_strip_node.dart';
import '../../engine/state/tracks/tracks_controller.dart';
import 'browser/new_device_drop.dart';
import 'browser/new_device_drop_target.dart';
import 'clip/clip_files.dart';
import 'master_column.dart';
import 'min_size_viewport.dart';
import 'return_columns.dart';
import 'slots/slot_grid.dart';
import 'track_drop_spot.dart';
import 'track_drop_target.dart';
import 'track_node_columns.dart';

/// All columns: the tracks and groups, which scroll sideways, and the returns
/// and master, which stay at the right. The slots in them are one [SlotGrid].
///
/// An instrument or a patch from the browser, dropped next to the tracks, becomes a
/// new track.
class TrackColumns extends StatelessWidget {
  const TrackColumns({
    required this.engine,
    required this.session,
    required this.controller,
    required this.files,
    super.key,
  });

  final PhiEngine engine;
  final SessionState session;
  final TracksController controller;
  final ClipFiles files;

  @override
  Widget build(BuildContext context) => MinSizeViewport(
    minSize: const Size(280, 340),
    child: SlotGrid(
      controller: controller,
      files: files,
      child: Padding(
        padding: const EdgeInsets.all(PhiSpacing.s1),
        child: LayoutBuilder(
          builder: (context, constraints) => Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: TrackDropTarget(
                  controller: controller,
                  leading: const TrackDropSpot(),
                  child: NewDeviceDropTarget(
                    canDrop: NewDeviceDrop.canMakeTrack,
                    onDrop: (context, drag, _) =>
                        NewDeviceDrop.makeTrack(controller, drag),
                    child: ValueListenableBuilder<List<TrackStripNode>>(
                      valueListenable: controller.live.tree,
                      builder: (context, tree, _) => tree.isEmpty
                          ? Center(
                              child: Text(
                                'no tracks yet: add one with +',
                                textAlign: TextAlign.center,
                                style: PhiType.caption(),
                              ),
                            )
                          : SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: TrackNodeColumns(
                                controller: controller,
                                nodes: tree,
                              ),
                            ),
                    ),
                  ),
                ),
              ),
              ValueListenableBuilder<List<TrackStrip>>(
                valueListenable: controller.live.returns,
                builder: (context, returns, _) => ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: constraints.maxWidth / 3,
                  ),
                  child: ReturnColumns(
                    controller: controller,
                    returns: returns,
                  ),
                ),
              ),
              const SizedBox(width: PhiSpacing.s1),
              MasterColumn(
                engine: engine,
                session: session,
                controller: controller,
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
