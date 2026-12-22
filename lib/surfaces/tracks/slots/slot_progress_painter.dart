import 'package:flutter/widgets.dart';

/// Paints the line of a `SlotProgress`.
class SlotProgressPainter extends CustomPainter {
  SlotProgressPainter({
    required this.fraction,
    required this.color,
    super.repaint,
  });

  /// How much of the width the line fills now, `0..1`.
  final double Function() fraction;

  final Color color;

  static const double _height = 2;

  @override
  void paint(Canvas canvas, Size size) => canvas.drawRect(
    Rect.fromLTWH(0, size.height - _height, size.width * fraction(), _height),
    Paint()..color = color,
  );

  @override
  bool hitTest(Offset position) => false;

  // A slot is rarely built again, and the line can have moved since.
  @override
  bool shouldRepaint(SlotProgressPainter oldDelegate) => true;

  // It says nothing to a screen reader.
  @override
  bool shouldRebuildSemantics(SlotProgressPainter oldDelegate) => false;
}
