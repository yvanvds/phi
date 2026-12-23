import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phi/design/tokens/phi_colors.dart';
import 'package:phi/design/widgets/patcher/patch_canvas_constants.dart';
import 'package:phi/design/widgets/patcher/patch_grid_painter.dart';

import '../../test_support/points_canvas.dart';

/// The dot grid behind a pan/zoom canvas: only the dots in view are drawn, and they
/// look like a circle per dot of the scene (issue #755).
void main() {
  const scene = PatchCanvasConstants.canvasSize;
  const cell = PatchCanvasConstants.gridCell;
  const major = PatchCanvasConstants.gridMajor;
  const viewport = Size(640, 400);

  Matrix4 view(double scale, [Offset pan = Offset.zero]) => Matrix4.identity()
    ..translateByDouble(pan.dx, pan.dy, 0, 1)
    ..scaleByDouble(scale, scale, 1, 1);

  PatchGridPainter painter(Matrix4 view) =>
      PatchGridPainter(transform: ValueNotifier(view), sceneSize: scene);

  PointsCanvas drawn(Matrix4 view, [Size size = viewport]) {
    final canvas = PointsCanvas();
    painter(view).paint(canvas, size);
    return canvas;
  }

  test('draws the dots in view, whatever the size of the scene', () {
    // 640 x 400 is 40 x 25 cells, and the last ones end on a dot.
    expect(drawn(view(1)).count, 41 * 26);
    expect(drawn(view(2)).count, 21 * 13);
    expect(drawn(view(1, const Offset(-1000, -700))).count, 40 * 25);
  });

  test('draws all of them when the whole scene is in view, and no more', () {
    final all = drawn(view(0.25), const Size(1800, 1200));
    expect(all.count, 250 * 250);
    expect(all.at(PhiColors.gridStrong), hasLength(63 * 63));
    expect(all.commands, 2);
  });

  test('draws none when the view is next to the scene', () {
    expect(drawn(view(1, const Offset(700, 0))).commands, 0);
    expect(drawn(view(1, const Offset(0, -4100))).commands, 0);
    expect(drawn(view(1), Size.zero).commands, 0);
  });

  test('the stronger dots are on the major lattice', () {
    final canvas = drawn(view(1, const Offset(-1000, -700)));
    bool onMajor(Offset at) => at.dx % major == 0 && at.dy % major == 0;
    expect(canvas.at(PhiColors.gridStrong), hasLength(10 * 7));
    expect(canvas.at(PhiColors.gridStrong).every(onMajor), isTrue);
    expect(canvas.at(PhiColors.grid).any(onMajor), isFalse);
  });

  /// The pixels that [paint] leaves on an empty viewport.
  Future<Uint8List> pixels(void Function(Canvas canvas) paint) async {
    final recorder = ui.PictureRecorder();
    paint(Canvas(recorder));
    final picture = recorder.endRecording();
    final image = await picture.toImage(
      viewport.width.toInt(),
      viewport.height.toInt(),
    );
    final data = await image.toByteData();
    image.dispose();
    picture.dispose();
    return data!.buffer.asUint8List();
  }

  void circles(Canvas canvas, Matrix4 view) {
    canvas.transform(view.storage);
    for (var y = 0.0; y < scene; y += cell) {
      for (var x = 0.0; x < scene; x += cell) {
        final strong = x % major == 0 && y % major == 0;
        canvas.drawCircle(
          Offset(x, y),
          1,
          Paint()..color = strong ? PhiColors.gridStrong : PhiColors.grid,
        );
      }
    }
  }

  for (final (name, at) in [
    ('at rest', view(1)),
    ('panned', view(1, const Offset(-1000.4, -700.7))),
    ('at the corner of the scene', view(1, const Offset(300, 200))),
    ('at the far corner', view(1, const Offset(-3700, -3800))),
    ('zoomed in', view(4, const Offset(-2000, -900))),
    ('at a scale of 1.6', view(1.6, const Offset(-101.3, -57.7))),
    ('zoomed out a bit', view(0.6, const Offset(-20, -30))),
    ('zoomed out', view(0.25, const Offset(-20, -30))),
  ]) {
    testWidgets('looks like a circle per dot, $name', (tester) async {
      await tester.runAsync(() async {
        final expected = await pixels((canvas) => circles(canvas, at));
        final actual = await pixels(
          (canvas) => painter(at).paint(canvas, viewport),
        );
        expect(expected.any((value) => value > 0), isTrue);
        var worst = 0;
        for (var i = 0; i < expected.length; i++) {
          worst = math.max(worst, (expected[i] - actual[i]).abs());
        }
        expect(worst, lessThanOrEqualTo(1), reason: 'of 255');
      });
    });
  }

  testWidgets('follows a pan by itself, without a build', (tester) async {
    final transform = TransformationController();
    addTearDown(transform.dispose);
    await tester.pumpWidget(
      CustomPaint(
        painter: PatchGridPainter(transform: transform, sceneSize: scene),
      ),
    );
    final grid = tester.renderObject(find.byType(CustomPaint));
    expect(grid.debugNeedsPaint, isFalse);
    transform.value = view(1, const Offset(-5, 0));
    expect(grid.debugNeedsPaint, isTrue);
    await tester.pump();
  });
}
