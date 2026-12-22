import 'package:material_ui/material_ui.dart';

import '../../design/tokens/phi_colors.dart';
import '../../design/tokens/phi_radii.dart';
import '../../design/tokens/phi_spacing.dart';
import '../../design/tokens/phi_type.dart';

/// The label beside the pointer while something is dragged.
class DragLabel extends StatelessWidget {
  const DragLabel(this.text, {super.key});

  final String text;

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
      child: Text(text, style: PhiType.monoS().copyWith(color: PhiColors.fg0)),
    ),
  );
}
