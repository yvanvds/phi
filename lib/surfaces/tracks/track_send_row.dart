import 'package:flutter/widgets.dart';

import '../../design/tokens/phi_spacing.dart';
import '../../design/tokens/phi_voices.dart';
import '../../design/widgets/button/phi_mini_button.dart';
import '../../design/widgets/fader/phi_level_bar.dart';
import '../../design/widgets/select/phi_select.dart';
import '../../design/widgets/select/phi_select_option.dart';
import '../../domain/project/entity_address.dart';
import '../../domain/tracks/track_send.dart';
import '../../engine/state/tracks/track_strip.dart';
import '../../engine/state/tracks/tracks_controller.dart';

/// One send: the return it goes to and a remove button, and below them the level
/// and whether it is taken before or after the fader.
class TrackSendRow extends StatelessWidget {
  const TrackSendRow({
    required this.controller,
    required this.strip,
    required this.slot,
    required this.send,
    super.key,
  });

  final TracksController controller;
  final TrackStrip strip;
  final int slot;
  final TrackSend send;

  static const double lineHeight = 20;

  static const Key levelKey = Key('TrackSendRow.level');
  static const Key removeKey = Key('TrackSendRow.remove');

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      SizedBox(
        height: lineHeight,
        child: Row(
          children: [
            Expanded(
              child: PhiSelect<EntityAddress>.flat(
                dense: true,
                value: send.to,
                placeholder: send.to.name,
                options: [
                  for (final target in controller.sendTargets(
                    strip.address,
                    slot: slot,
                  ))
                    PhiSelectOption(value: target, label: target.name),
                ],
                onChanged: (target) =>
                    controller.setSendTarget(strip.address, slot, target),
              ),
            ),
            const SizedBox(width: PhiSpacing.s0),
            PhiMiniButton(
              key: removeKey,
              label: '×',
              tooltip: 'Remove this send',
              height: lineHeight,
              onPressed: () => controller.removeSend(strip.address, slot),
            ),
          ],
        ),
      ),
      const SizedBox(height: PhiSpacing.s0),
      Row(
        children: [
          Expanded(
            child: PhiLevelBar(
              key: levelKey,
              label: '${strip.name} send to ${send.to.name}',
              level: send.level,
              color: PhiVoices.colorForToken(strip.payload.color),
              onChanged: (level) =>
                  controller.dragSendLevel(strip, slot, level),
              onChangeEnd: () => controller.endSendLevelDrag(strip, slot),
            ),
          ),
          const SizedBox(width: PhiSpacing.s0),
          PhiMiniButton(
            label: send.preFader ? 'PRE' : 'POST',
            tooltip: send.preFader
                ? 'Taken before the fader'
                : 'Taken after the fader',
            width: 36,
            active: send.preFader,
            onPressed: () => controller.setSendPreFader(
              strip.address,
              slot,
              preFader: !send.preFader,
            ),
          ),
        ],
      ),
    ],
  );
}
