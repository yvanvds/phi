import 'package:flutter/widgets.dart';

import '../../tokens/phi_colors.dart';
import '../../tokens/phi_radii.dart';

/// The panel every patcher **display object** draws on (issue #571): the
/// canvas's raised surface, a hairline border, and a painter clipped to it,
/// so a trace that overshoots its range stays inside the box.
///
/// Visual-only; [painter] does the drawing.
class PatchDisplayFrame extends StatelessWidget {
  const PatchDisplayFrame({required this.painter, super.key});

  /// Draws the display inside the frame.
  final CustomPainter painter;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: PhiColors.bg1,
        border: Border.all(color: PhiColors.line1),
        borderRadius: PhiRadii.all2,
      ),
      child: ClipRRect(
        borderRadius: PhiRadii.all2,
        child: CustomPaint(size: Size.infinite, painter: painter),
      ),
    );
  }
}
