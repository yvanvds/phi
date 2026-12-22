import 'package:material_ui/material_ui.dart';

import '../../../design/tokens/phi_colors.dart';

/// The small button at the left of a slot, or of what a track plays.
class SlotButton extends StatelessWidget {
  const SlotButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.color = PhiColors.fg2,
    super.key,
  });

  final IconData icon;

  /// What it does, or why it is disabled.
  final String tooltip;

  /// `null` disables the button.
  final VoidCallback? onPressed;

  final Color color;

  static const double width = 18;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    enabled: onPressed != null,
    label: tooltip,
    child: MouseRegion(
      cursor: onPressed == null
          ? SystemMouseCursors.basic
          : SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onPressed,
        child: Tooltip(
          message: tooltip,
          waitDuration: const Duration(milliseconds: 600),
          excludeFromSemantics: true,
          child: SizedBox(
            width: width,
            child: Center(
              child: Icon(
                icon,
                size: 14,
                color: onPressed == null ? PhiColors.fg4 : color,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
