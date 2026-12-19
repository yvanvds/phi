import 'package:material_ui/material_ui.dart';

import '../../tokens/phi_colors.dart';
import '../../tokens/phi_radii.dart';
import '../../tokens/phi_type.dart';

/// A small bordered button with a word or a glyph, for tight places such as a
/// mixer strip. [active] lights it in [activeColor].
class PhiMiniButton extends StatelessWidget {
  const PhiMiniButton({
    required this.label,
    required this.onPressed,
    this.tooltip,
    this.active = false,
    this.activeColor = PhiColors.voice3,
    this.width = 18,
    this.height = 18,
    super.key,
  });

  final String label;

  /// `null` disables the button.
  final VoidCallback? onPressed;

  final String? tooltip;
  final bool active;
  final Color activeColor;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    final button = MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onPressed,
        child: Container(
          width: width,
          height: height,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: active ? PhiColors.bg3 : PhiColors.bg0,
            border: Border.all(color: active ? activeColor : PhiColors.line1),
            borderRadius: PhiRadii.all1,
          ),
          child: Text(
            label,
            maxLines: 1,
            style: PhiType.monoS().copyWith(
              height: 1,
              color: active
                  ? activeColor
                  : enabled
                  ? PhiColors.fg2
                  : PhiColors.fg3,
            ),
          ),
        ),
      ),
    );
    final message = tooltip;
    return message == null ? button : Tooltip(message: message, child: button);
  }
}
