import 'dart:math' as math;
import 'dart:ui' show PointMode;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../tokens/phi_colors.dart';
import 'patch_canvas_constants.dart';

/// Backdrop dot grid for a pan/zoom canvas — matches the design system's
/// 16px scope backdrop (see `design system/preview/spacing-grid.html`).
///
/// Paints small dots on a `gridCell` lattice and stronger dots on the
/// `gridMajor` lattice for visual anchoring during pan/zoom.
///
/// It paints in the **viewport**, behind the scene, and follows [transform] by
/// itself. So it draws only the dots in view, and only when the view moves
/// (issue #755). All dots of one colour are a single drawing command: the
/// raster thread gets the picture again in every frame, whatever moved.
class PatchGridPainter extends CustomPainter {
  const PatchGridPainter({required this.transform, required this.sceneSize})
    : super(repaint: transform);

  /// The pan and zoom of the scene: a scale and a translation.
  final ValueListenable<Matrix4> transform;

  /// The side of the square scene. There are no dots outside it.
  final double sceneSize;

  static const double _cell = PatchCanvasConstants.gridCell;
  static const int _majorEvery = PatchCanvasConstants.gridMajor ~/ _cell;
  static const double _radius = 1;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final viewport = Offset.zero & size;
    final view = transform.value;
    final seen = MatrixUtils.inverseTransformRect(
      view,
      viewport,
    ).inflate(_radius);
    final (left, right) = _dotsBetween(seen.left, seen.right);
    final (top, bottom) = _dotsBetween(seen.top, seen.bottom);
    if (left >= right || top >= bottom) return;

    final minor = <double>[];
    final major = <double>[];
    for (var row = top; row < bottom; row++) {
      for (var column = left; column < right; column++) {
        (row % _majorEvery == 0 && column % _majorEvery == 0 ? major : minor)
          ..add(column * _cell)
          ..add(row * _cell);
      }
    }

    canvas
      ..save()
      ..clipRect(viewport, doAntiAlias: false)
      ..transform(view.storage);
    _dots(canvas, minor, PhiColors.grid);
    _dots(canvas, major, PhiColors.gridStrong);
    canvas.restore();
  }

  /// The first dot from [low] and the one after the last up to [high], along
  /// one axis of the scene.
  (int, int) _dotsBetween(double low, double high) => (
    math.max(0, (low / _cell).ceil()),
    math.min((sceneSize / _cell).ceil(), (high / _cell).floor() + 1),
  );

  void _dots(Canvas canvas, List<double> at, Color color) {
    if (at.isEmpty) return;
    canvas.drawRawPoints(
      PointMode.points,
      Float32List.fromList(at),
      Paint()
        ..color = color
        ..strokeCap = StrokeCap.round
        ..strokeWidth = _radius * 2,
    );
  }

  @override
  bool shouldRepaint(covariant PatchGridPainter oldDelegate) =>
      oldDelegate.transform != transform || oldDelegate.sceneSize != sceneSize;

  @override
  bool shouldRebuildSemantics(covariant PatchGridPainter oldDelegate) => false;
}
