import 'package:material_ui/material_ui.dart';

import '../../design/listenable/visible_listenable_builder.dart';
import '../../design/tokens/phi_colors.dart';
import '../../design/tokens/phi_spacing.dart';
import '../../design/tokens/phi_type.dart';
import '../../design/widgets/button/phi_mini_button.dart';
import '../../design/widgets/channel_strip/channel_strip.dart';
import '../../domain/session/session_state.dart';
import '../../engine/engine.dart';
import '../../engine/state/tracks/tracks_controller.dart';
import 'column_frame.dart';
import 'slots/scene_launch_buttons.dart';

/// The master column: a launch button per row of slots, *stop all*, a fader, and
/// a meter per output.
///
/// Master is not a track. Its level is part of the [session], which saves it
/// with the project, and like the tempo it is not undoable.
class MasterColumn extends StatelessWidget {
  const MasterColumn({
    required this.engine,
    required this.session,
    required this.controller,
    super.key,
  });

  final PhiEngine engine;
  final SessionState session;
  final TracksController controller;

  static const Key stopAllKey = Key('MasterColumn.stopAll');

  void _setVolume(double volume) {
    session.setMasterVolume(volume);
    // The shell passes the session's level on, but only when that changes.
    engine.setMasterVolume(volume);
  }

  @override
  Widget build(BuildContext context) {
    final master = engine.masterChannel;
    return ColumnFrame(
      header: Padding(
        padding: const EdgeInsets.symmetric(horizontal: PhiSpacing.s1),
        child: Align(
          alignment: Alignment.centerLeft,
          child: Text(
            'master',
            style: PhiType.monoS().copyWith(color: PhiColors.fg0),
          ),
        ),
      ),
      slots: SceneLaunchButtons(controller: controller),
      status: Center(
        child: PhiMiniButton(
          key: stopAllKey,
          label: '■ ALL',
          tooltip: 'Stop all tracks now',
          width: double.infinity,
          height: 22,
          onPressed: controller.live.players.stopAll,
        ),
      ),
      strip: VisibleListenableBuilder(
        listenable: master,
        builder: (context) => ChannelStrip(
          name: 'master',
          showHeader: false,
          isMaster: true,
          volume: master.volume,
          peak: master.peak,
          muted: master.muted,
          soloed: false,
          voiceColor: PhiColors.voice1,
          voiceGlow: PhiColors.voice1Soft,
          outputPeaks: master.outputPeaks,
          onVolumeChanged: _setVolume,
        ),
      ),
    );
  }
}
