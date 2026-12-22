import 'package:flutter/widgets.dart';

import '../../../domain/tracks/edit/slot_cell.dart';
import '../../../domain/tracks/edit/slot_location.dart';
import 'linked_scroll_controllers.dart';

/// What the slots of all columns share.
class SlotGridScope extends InheritedWidget {
  const SlotGridScope({
    required this.scroll,
    required this.focus,
    required this.hovered,
    required this.fileOver,
    required this.renaming,
    required super.child,
    super.key,
  });

  /// The scroll positions of the columns: a row is at the same height in all.
  final LinkedScrollControllers scroll;

  /// Has the focus while the keys work on the slots.
  final FocusNode focus;

  /// The row under the pointer.
  final ValueNotifier<SlotCell?> hovered;

  /// The row that a MIDI file from the desktop is dragged over.
  final ValueNotifier<SlotCell?> fileOver;

  /// The slot whose clip name is being edited.
  final ValueNotifier<SlotLocation?> renaming;

  static SlotGridScope of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SlotGridScope>()!;

  @override
  bool updateShouldNotify(SlotGridScope oldWidget) => false;
}
