import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// The widgets that are built and the render objects that are painted while something
/// runs, as Flutter's debug hooks report them.
class FrameWork {
  FrameWork._();

  static Future<FrameWork> during(Future<void> Function() run) async {
    final work = FrameWork._();
    debugOnRebuildDirtyWidget = (element, _) => work.built.add(element.widget);
    debugOnProfilePaint = work._onPaint;
    try {
      await run();
    } finally {
      debugOnRebuildDirtyWidget = null;
      debugOnProfilePaint = null;
    }
    return work;
  }

  final List<Widget> built = [];

  /// The painter of each `CustomPaint` that is painted.
  final List<CustomPainter> painters = [];

  /// How many render objects are painted.
  int painted = 0;

  Iterable<Type> get builtTypes => built.map((widget) => widget.runtimeType);

  Iterable<Type> get painterTypes =>
      painters.map((painter) => painter.runtimeType);

  void _onPaint(RenderObject object) {
    painted++;
    if (object is! RenderCustomPaint) return;
    painters.addAll([?object.painter, ?object.foregroundPainter]);
  }
}
