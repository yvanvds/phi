import 'package:flutter/widgets.dart';

import '../../design/listenable/visible_listenable_builder.dart';
import '../../design/tokens/phi_voices.dart';
import '../../design/widgets/channel_strip/channel_strip.dart';
import '../../domain/tracks/track.dart';
import '../../engine/state/tracks/track_strip.dart';
import '../../engine/state/tracks/tracks_controller.dart';

/// The fader with its meter, mute, solo and, on a track, arm. Only this part is built again
/// when the meter moves.
class TrackStripControls extends StatelessWidget {
  const TrackStripControls({
    required this.controller,
    required this.strip,
    super.key,
  });

  final TracksController controller;
  final TrackStrip strip;

  @override
  Widget build(BuildContext context) => VisibleListenableBuilder(
    listenable: Listenable.merge([strip.peak, controller.live.input]),
    builder: (context) => ChannelStrip(
      name: strip.name,
      showHeader: false,
      volume: strip.volume,
      peak: strip.peak.value,
      muted: strip.muted,
      soloed: strip.soloed,
      soloable: !strip.isReturn,
      voiceColor: PhiVoices.colorForToken(strip.payload.color),
      voiceGlow: PhiVoices.glowForToken(strip.payload.color),
      onVolumeChangeStart: () => controller.beginVolumeDrag(strip),
      onVolumeChanged: (volume) => controller.dragVolume(strip, volume),
      onVolumeChangeEnd: () => controller.endVolumeDrag(strip),
      onVolumeChangeCancel: () => controller.cancelVolumeDrag(strip),
      onMuteToggle: () => controller.toggleMute(strip),
      onSoloToggle: () => controller.toggleSolo(strip),
      armed: controller.live.input.armed == strip.address,
      onArmToggle: strip.payload is Track
          ? () => controller.toggleArm(strip)
          : null,
    ),
  );
}
