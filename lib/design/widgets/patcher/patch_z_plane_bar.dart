import 'package:material_ui/material_ui.dart';

import '../../tokens/phi_colors.dart';
import '../../tokens/phi_spacing.dart';
import '../../tokens/phi_type.dart';

/// The strip under a `~zplane`'s plane (issue #485): how many sections it
/// shows, and a check that keeps moved poles inside the unit circle, where the
/// filter is stable (`pconstrain`).
///
/// Visual-only: the caller turns [onConstrain] into the object's message, so
/// the strip stays inert chrome while the canvas is in edit mode (issue #378).
class PatchZPlaneBar extends StatelessWidget {
  const PatchZPlaneBar({
    required this.sections,
    required this.constrainPoles,
    this.onConstrain,
    super.key,
  });

  /// The strip's height.
  static const double height = 24;

  /// Key of the constraint check, for tests.
  static const Key constrainKey = ValueKey('zPlaneBar.constrain');

  /// How many sections the plane shows.
  final int sections;

  /// Whether moved poles are kept inside the unit circle.
  final bool constrainPoles;

  /// Called with the constraint the check asks for.
  final ValueChanged<bool>? onConstrain;

  @override
  Widget build(BuildContext context) {
    final style = PhiType.monoS().copyWith(color: PhiColors.fg1);
    return SizedBox(
      height: height,
      child: Row(
        children: [
          const SizedBox(width: PhiSpacing.s1),
          Expanded(
            child: Text(
              sections == 1 ? '1 section' : '$sections sections',
              style: style,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          GestureDetector(
            key: constrainKey,
            behavior: HitTestBehavior.opaque,
            onTap: onConstrain == null
                ? null
                : () => onConstrain!(!constrainPoles),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  constrainPoles
                      ? Icons.check_box
                      : Icons.check_box_outline_blank,
                  size: 14,
                  color: constrainPoles ? PhiColors.fg0 : PhiColors.fg2,
                ),
                const SizedBox(width: PhiSpacing.s0),
                Text('stable', style: style),
                const SizedBox(width: PhiSpacing.s1),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
