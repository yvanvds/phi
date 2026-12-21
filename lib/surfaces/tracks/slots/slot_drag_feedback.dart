import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../design/tokens/phi_colors.dart';
import '../../../design/tokens/phi_radii.dart';
import '../../../design/tokens/phi_spacing.dart';
import '../../../design/tokens/phi_type.dart';
import 'slot_drag.dart';

/// What is under the pointer while a slot is dragged: the clip, and whether it
/// will be moved, copied or ghosted. That follows the keys held.
class SlotDragFeedback extends StatefulWidget {
  const SlotDragFeedback({required this.clip, super.key});

  /// The name of the clip.
  final String clip;

  @override
  State<SlotDragFeedback> createState() => _SlotDragFeedbackState();
}

class _SlotDragFeedbackState extends State<SlotDragFeedback> {
  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    super.dispose();
  }

  bool _onKey(KeyEvent event) {
    setState(() {});
    return false;
  }

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.transparent,
    child: Container(
      // Beside the pointer, not under it.
      margin: const EdgeInsets.only(left: PhiSpacing.s3, top: PhiSpacing.s2),
      padding: const EdgeInsets.symmetric(
        horizontal: PhiSpacing.s2,
        vertical: PhiSpacing.s1,
      ),
      decoration: BoxDecoration(
        color: PhiColors.bg3,
        border: Border.all(color: PhiColors.line2),
        borderRadius: PhiRadii.all1,
      ),
      child: Text(
        '${SlotDrag.gesture.name} ${widget.clip}',
        style: PhiType.monoS().copyWith(color: PhiColors.fg0),
      ),
    ),
  );
}
