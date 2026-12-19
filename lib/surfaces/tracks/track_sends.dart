import 'package:flutter/widgets.dart';

import '../../design/tokens/phi_spacing.dart';
import '../../design/widgets/select/phi_select.dart';
import '../../design/widgets/select/phi_select_option.dart';
import '../../domain/project/entity_address.dart';
import '../../engine/state/tracks/track_strip.dart';
import '../../engine/state/tracks/tracks_controller.dart';
import 'track_send_row.dart';

/// The sends of a strip, and a picker that adds one. The picker is only there
/// while there is a return to send to.
class TrackSends extends StatelessWidget {
  const TrackSends({required this.controller, required this.strip, super.key});

  final TracksController controller;
  final TrackStrip strip;

  static const Key addKey = Key('TrackSends.add');

  @override
  Widget build(BuildContext context) {
    final targets = controller.sendTargets(strip.address);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (slot, send) in strip.sends.indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: PhiSpacing.s1),
            child: TrackSendRow(
              controller: controller,
              strip: strip,
              slot: slot,
              send: send,
            ),
          ),
        if (targets.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: PhiSpacing.s1),
            child: SizedBox(
              height: TrackSendRow.lineHeight,
              child: PhiSelect<EntityAddress>.flat(
                key: addKey,
                dense: true,
                value: null,
                placeholder: '+ send',
                options: [
                  for (final target in targets)
                    PhiSelectOption(value: target, label: target.name),
                ],
                onChanged: (target) =>
                    controller.addSend(strip.address, target),
              ),
            ),
          ),
      ],
    );
  }
}
