import 'package:material_ui/material_ui.dart';

import '../../../design/gestures/field_in_use.dart';
import '../../../design/tokens/phi_colors.dart';
import '../../../design/tokens/phi_spacing.dart';
import '../../../design/tokens/phi_type.dart';
import '../../../design/widgets/button/phi_pill_button.dart';
import '../../../domain/tracks/edit/slot_location.dart';
import '../../../domain/tracks/launch_quantisation.dart';
import '../../../domain/tracks/track_slot.dart';
import '../../../engine/state/tracks/tracks_controller.dart';
import '../../racks/editors/editor_choice_row.dart';
import '../../racks/editors/editor_number_row.dart';
import '../../racks/editors/editor_toggle_row.dart';

/// The settings of one slot, which do not touch its clip, and whether other slots
/// share that clip. Give it a key per [location].
class SlotSettings extends StatelessWidget {
  const SlotSettings({
    required this.controller,
    required this.location,
    required this.slot,
    required this.clipBeats,
    super.key,
  });

  final TracksController controller;
  final SlotLocation location;
  final TrackSlot slot;

  /// The length of the clip, in beats.
  final double clipBeats;

  static const Key transposeKey = Key('SlotSettings.transpose');
  static const Key offsetKey = Key('SlotSettings.offset');
  static const Key loopKey = Key('SlotSettings.loop');
  static const Key launchKey = Key('SlotSettings.launch');
  static const Key makeUniqueKey = Key('SlotSettings.makeUnique');

  static const int _maxTranspose = 127;

  @override
  Widget build(BuildContext context) {
    final uses = controller.slotCountOf(slot.clip);
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (uses > 1) ...[
            Row(
              children: [
                Expanded(
                  child: Tooltip(
                    message: 'A change to the notes changes all of them',
                    child: Text(
                      'used in $uses slots',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: PhiType.monoS().copyWith(color: PhiColors.fg0),
                    ),
                  ),
                ),
                PhiPillButton(
                  key: makeUniqueKey,
                  label: 'make unique',
                  onTap: () => controller.makeUnique(location),
                ),
              ],
            ),
            const SizedBox(height: PhiSpacing.s1),
          ],
          EditorNumberRow<int>(
            key: transposeKey,
            label: 'transpose',
            value: slot.transpose,
            min: -_maxTranspose,
            max: _maxTranspose,
            onCommit: (semitones) => controller.changeSlot(
              location,
              transpose: semitones,
              gesture: FieldInUse.current,
            ),
          ),
          EditorNumberRow<double>(
            key: offsetKey,
            label: 'start at beat',
            value: slot.offset,
            min: 0,
            max: clipBeats,
            onCommit: (beats) => controller.changeSlot(
              location,
              offset: beats,
              gesture: FieldInUse.current,
            ),
          ),
          EditorToggleRow(
            key: loopKey,
            label: 'loop',
            value: slot.loop,
            onChanged: (loop) => controller.changeSlot(location, loop: loop),
          ),
          EditorChoiceRow<LaunchQuantisation>(
            key: launchKey,
            label: 'launch',
            value: slot.launch,
            options: const [
              (LaunchQuantisation.bar, 'on the bar'),
              (LaunchQuantisation.beat, 'on the beat'),
              (LaunchQuantisation.none, 'at once'),
            ],
            onChanged: (launch) =>
                controller.changeSlot(location, launch: launch),
          ),
        ],
      ),
    );
  }
}
