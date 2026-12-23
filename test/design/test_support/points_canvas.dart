import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';

/// A [Canvas] that keeps the points drawn on it, and refuses any other drawing.
class PointsCanvas extends Fake implements Canvas {
  final Map<int, Set<Offset>> _points = {};

  /// How many drawing commands there were.
  int commands = 0;

  int get count => _points.values.fold(0, (sum, at) => sum + at.length);

  /// Where the points of [color] are.
  Set<Offset> at(Color color) => _points[color.toARGB32()] ?? const {};

  @override
  void save() {}

  @override
  void restore() {}

  @override
  void clipRect(
    Rect rect, {
    ClipOp clipOp = ClipOp.intersect,
    bool doAntiAlias = true,
  }) {}

  @override
  void transform(Float64List matrix4) {}

  @override
  void drawRawPoints(PointMode pointMode, Float32List points, Paint paint) {
    commands++;
    final at = _points.putIfAbsent(paint.color.toARGB32(), () => {});
    for (var i = 0; i < points.length; i += 2) {
      at.add(Offset(points[i], points[i + 1]));
    }
  }
}
