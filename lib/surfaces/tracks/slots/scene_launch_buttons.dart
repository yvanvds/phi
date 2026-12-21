import 'package:flutter/widgets.dart';

import '../../../design/tokens/phi_spacing.dart';
import '../../../design/widgets/button/phi_mini_button.dart';
import '../../../engine/state/tracks/tracks_controller.dart';
import 'slot_rows.dart';

/// A button per row that launches its slots on all tracks.
class SceneLaunchButtons extends StatelessWidget {
  const SceneLaunchButtons({required this.controller, super.key});

  final TracksController controller;

  /// On the button of [row], from 0.
  static Key keyFor(int row) => Key('SceneLaunchButtons.$row');

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) => SlotRows(
      rowCount: controller.slotRows,
      scrollbar: true,
      rowBuilder: (context, row) => Padding(
        padding: const EdgeInsets.only(bottom: PhiSpacing.s0),
        child: PhiMiniButton(
          key: keyFor(row),
          label: '▶ ${row + 1}',
          onPressed: controller.hasSlotsIn(row)
              ? () => controller.launchRow(row)
              : null,
        ),
      ),
    ),
  );
}
