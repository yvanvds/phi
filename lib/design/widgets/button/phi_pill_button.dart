import 'package:material_ui/material_ui.dart';

import '../../tokens/phi_colors.dart';
import '../../tokens/phi_radii.dart';
import '../../tokens/phi_type.dart';

/// Small mono-labelled pill button that matches the look of a `Capsule`.
class PhiPillButton extends StatelessWidget {
  const PhiPillButton({required this.label, required this.onTap, super.key});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: label,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Container(
          height: 22,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: PhiColors.bg2,
            borderRadius: PhiRadii.allPill,
            border: Border.all(color: PhiColors.fg3.withValues(alpha: 0.4)),
          ),
          alignment: Alignment.center,
          child: Text(
            label.toUpperCase(),
            style: PhiType.mono().copyWith(
              color: PhiColors.fg2,
              fontSize: 10,
              fontWeight: FontWeight.w500,
              letterSpacing: 0.08 * 10,
            ),
          ),
        ),
      ),
    );
  }
}
