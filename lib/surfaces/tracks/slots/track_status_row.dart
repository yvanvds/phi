import 'package:material_ui/material_ui.dart';

import '../../../design/listenable/stepped_listenable.dart';
import '../../../design/listenable/visible_listenable_builder.dart';
import '../../../design/tokens/phi_colors.dart';
import '../../../design/tokens/phi_spacing.dart';
import '../../../design/tokens/phi_type.dart';
import '../../../design/tokens/phi_voices.dart';
import '../../../domain/tracks/edit/slot_location.dart';
import '../../../domain/tracks/track_slot.dart';
import '../../../engine/state/tracks/track_player.dart';
import '../../../engine/state/tracks/track_strip.dart';
import '../../../engine/state/tracks/tracks_controller.dart';
import 'queued_blink.dart';
import 'slot_button.dart';

/// What a track plays, where it is, and what comes next, with a stop button. The
/// name of what plays is red while it is recorded into. It
/// stays in view when the slots are scrolled, and names a clip that is in no
/// slot too.
class TrackStatusRow extends StatelessWidget {
  const TrackStatusRow({
    required this.controller,
    required this.strip,
    super.key,
  });

  final TracksController controller;
  final TrackStrip strip;

  static const double height = 34;

  static const Key stopKey = Key('TrackStatusRow.stop');
  static const Key positionKey = Key('TrackStatusRow.position');

  /// On the line that says what comes next.
  static const Key nextKey = Key('TrackStatusRow.next');

  @override
  Widget build(BuildContext context) {
    final player = controller.live.players.at(strip.address);
    if (player == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: Listenable.merge([player, controller.live.recorder]),
      builder: (context, _) => Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SlotButton(
            key: stopKey,
            icon: Icons.stop,
            tooltip: 'Stop ${strip.name}',
            color: PhiColors.fg1,
            onPressed: player.playing == null && player.queued == null
                ? null
                : () => controller.live.players.stop(strip.address),
          ),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [_now(player), _next(player)],
            ),
          ),
        ],
      ),
    );
  }

  Widget _now(TrackPlayer player) {
    final playing = player.playing;
    if (playing == null) return _text('—', PhiColors.fg3);
    final recorder = controller.live.recorder;
    final isRecording =
        recorder.isRecording &&
        recorder.slot == SlotLocation(strip.address, playing.id);
    return Row(
      children: [
        Expanded(
          child: _text(
            playing.clip.name,
            isRecording
                ? PhiColors.hot
                : PhiVoices.colorForToken(strip.payload.color),
          ),
        ),
        const SizedBox(width: PhiSpacing.s1),
        VisibleListenableBuilder(
          listenable: SteppedListenable(
            player.position,
            () => player.position.value.floor(),
          ),
          builder: (context) => Text(
            _positionOf(playing, player.position.value),
            key: positionKey,
            style: PhiType.monoS(),
          ),
        ),
      ],
    );
  }

  Widget _next(TrackPlayer player) {
    final queued = player.queued;
    return QueuedBlink(
      active: queued != null || player.isStopping,
      child: _text(
        queued != null
            ? '→ ${queued.clip.name}'
            : player.isStopping
            ? '→ stop'
            : '',
        PhiColors.fg1,
        key: nextKey,
      ),
    );
  }

  /// Bar and beat in the clip, from 1.
  String _positionOf(TrackSlot slot, double beats) {
    final beatsPerBar = controller.clipAt(slot.clip)?.beatsPerBar ?? 4;
    final beat = beats.floor();
    return '${beat ~/ beatsPerBar + 1}.${beat % beatsPerBar + 1}';
  }

  Widget _text(String text, Color color, {Key? key}) => Text(
    text,
    key: key,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: PhiType.monoS().copyWith(color: color),
  );
}
