import 'package:material_ui/material_ui.dart';

import '../../../design/tokens/phi_colors.dart';
import 'queued_blink.dart';
import 'slot_button.dart';
import 'slot_recording.dart';

/// Records into a slot of the armed track, or ends that.
class SlotRecordButton extends StatelessWidget {
  const SlotRecordButton({
    required this.recording,
    required this.onPressed,
    super.key,
  });

  final SlotRecording recording;

  /// `null` disables the button.
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => QueuedBlink(
    active: recording == SlotRecording.waiting,
    child: SlotButton(
      icon: Icons.fiber_manual_record,
      tooltip: recording == SlotRecording.ready ? 'Record' : 'End recording',
      color: recording == SlotRecording.ready ? PhiColors.fg3 : PhiColors.hot,
      onPressed: onPressed,
    ),
  );
}
