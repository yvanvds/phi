import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phi/design/widgets/patcher/patch_plot_graph.dart';

/// What a [PatchPlotGraph] found by [graph] really draws (issue #643): the
/// size of its canvas and each subplot's line, in subplot order, read off its
/// paint calls. A line's points are in the canvas's own coordinates, 0 at the
/// top; a point off the range sits up to a canvas height beyond the edge.
({Size size, List<Path> lines}) drawnPlotLines(Finder graph) {
  final canvas = find
      .descendant(of: graph, matching: find.byType(CustomPaint))
      .first;
  final box = canvas.evaluate().single.renderObject! as RenderBox;
  final lines = <Path>[];
  expect(
    canvas,
    paints..everything((method, arguments) {
      if (method == #drawPath) lines.add(arguments[0] as Path);
      return true;
    }),
  );
  return (size: box.size, lines: lines);
}

/// The first and last point of [line].
(Offset, Offset) plotLineEnds(Path line) {
  final contours = line.computeMetrics().toList();
  final last = contours.last;
  return (
    contours.first.getTangentForOffset(0)!.position,
    last.getTangentForOffset(last.length)!.position,
  );
}
