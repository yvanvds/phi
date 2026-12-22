import 'package:material_ui/material_ui.dart';

import '../../../design/tokens/phi_colors.dart';
import '../../../design/tokens/phi_radii.dart';
import 'slot_button.dart';
import 'slot_record_button.dart';
import 'slot_recording.dart';

/// A row of a track without a slot: a button that makes a clip there, and on the
/// armed track one that records it.
class EmptySlot extends StatelessWidget {
  const EmptySlot({
    required this.selected,
    required this.onCreate,
    this.onRecord,
    super.key,
  });

  final bool selected;
  final VoidCallback onCreate;

  /// `null` on a track that is not armed or cannot play.
  final VoidCallback? onRecord;

  static const Key createKey = Key('EmptySlot.create');
  static const Key recordKey = Key('EmptySlot.record');

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      border: Border.all(color: selected ? PhiColors.fg1 : PhiColors.line0),
      borderRadius: PhiRadii.all1,
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SlotButton(
          key: createKey,
          icon: Icons.add,
          tooltip: 'New clip',
          color: PhiColors.fg3,
          onPressed: onCreate,
        ),
        const Spacer(),
        if (onRecord != null)
          SlotRecordButton(
            key: recordKey,
            recording: SlotRecording.ready,
            onPressed: onRecord,
          ),
      ],
    ),
  );
}
