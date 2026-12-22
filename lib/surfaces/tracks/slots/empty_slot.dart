import 'package:material_ui/material_ui.dart';

import '../../../design/tokens/phi_colors.dart';
import '../../../design/tokens/phi_radii.dart';
import 'slot_button.dart';

/// A row of a track without a slot: a button that makes a clip there.
class EmptySlot extends StatelessWidget {
  const EmptySlot({required this.selected, required this.onCreate, super.key});

  final bool selected;
  final VoidCallback onCreate;

  static const Key createKey = Key('EmptySlot.create');

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      border: Border.all(color: selected ? PhiColors.fg1 : PhiColors.line0),
      borderRadius: PhiRadii.all1,
    ),
    child: Align(
      alignment: Alignment.centerLeft,
      child: SlotButton(
        key: createKey,
        icon: Icons.add,
        tooltip: 'New clip',
        color: PhiColors.fg3,
        onPressed: onCreate,
      ),
    ),
  );
}
