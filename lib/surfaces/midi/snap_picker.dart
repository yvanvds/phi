import 'package:material_ui/material_ui.dart';

import '../../design/widgets/select/phi_select.dart';
import 'snap_grid.dart';

/// The snap-grid picker above a piano roll (issue #189): a compact [PhiSelect] over the
/// [SnapGrid] options, feeding `NoteEditor.gridDivision`. The closed control
/// shows the current resolution (`1/16`, `1/8T`, `off`, …), so it reads as the
/// snap control without a separate label crowding the busy header.
class SnapPicker extends StatelessWidget {
  const SnapPicker({required this.value, required this.onChanged, super.key});

  final double value;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 92,
      child: PhiSelect<double>.flat(
        value: value,
        options: SnapGrid.options,
        onChanged: onChanged,
      ),
    );
  }
}
