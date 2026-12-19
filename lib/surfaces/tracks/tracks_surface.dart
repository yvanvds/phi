import 'package:material_ui/material_ui.dart';

import '../../design/tokens/phi_colors.dart';
import '../../domain/session/session_state.dart';
import '../../engine/engine.dart';
import '../../engine/state/tracks/tracks_controller.dart';
import '../surface.dart';
import 'tracks_layout.dart';

/// The Tracks surface (design `docs/design/tracks.md` §7): one column per track
/// with its mixer strip, groups as frames around their tracks, and the returns
/// and master at the right.
///
/// [controller] is `null` only without a project, in tests of the bare shell.
class TracksSurface extends Surface {
  const TracksSurface({
    required this.engine,
    required this.session,
    required this.controller,
    super.key,
  });

  final PhiEngine engine;
  final SessionState session;
  final TracksController? controller;

  @override
  Widget build(BuildContext context) {
    final controller = this.controller;
    return ColoredBox(
      color: PhiColors.bg0,
      child: controller == null
          ? const Center(
              child: Text(
                'no project loaded',
                style: TextStyle(color: PhiColors.fg3),
              ),
            )
          : TracksLayout(
              engine: engine,
              session: session,
              controller: controller,
            ),
    );
  }
}
