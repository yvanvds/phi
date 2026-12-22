import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../drag_label.dart';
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
  Widget build(BuildContext context) =>
      DragLabel('${SlotDrag.gesture.name} ${widget.clip}');
}
