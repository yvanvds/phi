import 'package:flutter/widgets.dart';

import '../../../domain/patcher/patch_cable.dart';
import '../../../domain/patcher/patch_port_id.dart';
import '../../tokens/phi_colors.dart';
import 'patch_cable_stroke.dart';
import 'patch_canvas_constants.dart';

/// Painter for one or more cables on the patcher canvas.
///
/// Walks the supplied cables, looks each endpoint up in [portPositions],
/// and draws a cubic bezier between them in its source's colour, with a
/// blurred glow underneath and in the line style of what it carries
/// ([PatchCableStroke]).
class PatchCablePainter extends CustomPainter {
  PatchCablePainter({
    required this.cables,
    required this.portPositions,
    required this.sourceColors,
    required this.version,
    this.selected,
  });

  /// Cables to draw, in order (last wins on overlap).
  final List<PatchCable> cables;

  /// Canvas-local centre position of every port currently rendered. The
  /// painter silently skips any cable referencing a missing endpoint.
  final Map<PatchPortId, Offset> portPositions;

  /// The colour of the data each cable's source sends — the one the cable had
  /// while it was dragged from there (issue #674).
  final Map<PatchPortId, Color> sourceColors;

  /// The currently-selected cable, drawn with a bright highlight, or null.
  final PatchCable? selected;

  /// Bumped whenever the graph changes — used by [shouldRepaint] as a
  /// cheap int comparison instead of deep-equals.
  final int version;

  @override
  void paint(Canvas canvas, Size size) {
    for (final cable in cables) {
      final a = portPositions[cable.source];
      final b = portPositions[cable.target];
      if (a == null || b == null) continue;
      _drawCable(canvas, a, b, cable);
    }
  }

  void _drawCable(Canvas canvas, Offset a, Offset b, PatchCable cable) {
    final isSelected = cable == selected;
    final color = sourceColors[cable.source] ?? PhiColors.fg3;
    // Vertical control points: out of the outlet on the bottom edge heading
    // down, into the inlet on the top edge from above (#377).
    const cy = PatchCanvasConstants.cableControlOffset;

    final path = Path()
      ..moveTo(a.dx, a.dy)
      ..cubicTo(a.dx, a.dy + cy, b.dx, b.dy - cy, b.dx, b.dy);

    // A selected cable wears a wide bright halo under the wire so it reads as
    // picked regardless of its own colour.
    if (isSelected) {
      canvas.drawPath(
        path,
        Paint()
          ..color = PhiColors.fg0
          ..style = PaintingStyle.stroke
          ..strokeWidth = 5
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
      );
    }

    final glowPaint = Paint()
      ..color = PatchCableStroke.glowOf(color)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2);
    final corePaint = Paint()
      ..color = isSelected ? PhiColors.fg0 : color
      ..style = PaintingStyle.stroke
      ..strokeWidth = isSelected ? 2 : 1.2;

    canvas.drawPath(path, glowPaint);
    PatchCableStroke.draw(canvas, path, cable.kind, corePaint);
  }

  // The canvas makes a new painter for each reading of a display.
  @override
  bool shouldRebuildSemantics(covariant PatchCablePainter oldDelegate) => false;

  @override
  bool shouldRepaint(covariant PatchCablePainter old) =>
      old.version != version || old.selected != selected;
}
