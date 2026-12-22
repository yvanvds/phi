import 'package:flutter/services.dart';

import '../../../domain/tracks/edit/slot_gesture.dart';
import '../../../domain/tracks/edit/slot_location.dart';

/// A slot that is being dragged.
class SlotDrag {
  const SlotDrag(this.slot);

  final SlotLocation slot;

  /// What letting go now would do: `Alt` ghosts, `Ctrl` copies.
  static SlotGesture get gesture {
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isAltPressed) return SlotGesture.ghost;
    return keyboard.isControlPressed ? SlotGesture.copy : SlotGesture.move;
  }
}
