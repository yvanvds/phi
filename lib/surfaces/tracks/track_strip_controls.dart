import 'package:flutter/widgets.dart';

import '../../design/tokens/phi_voices.dart';
import '../../design/widgets/channel_strip/channel_strip.dart';
import '../../engine/state/tracks/track_strip.dart';
import '../../engine/state/tracks/tracks_controller.dart';

/// The fader with its meter, and mute and solo. Only this part is built again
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
  Widget build(BuildContext context) => ValueListenableBuilder<double>(
    valueListenable: strip.peak,
    builder: (context, peak, _) => ChannelStrip(
      name: strip.name,
      showHeader: false,
      volume: strip.volume,
      peak: peak,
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
    ),
  );
}
