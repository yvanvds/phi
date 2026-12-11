import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:phi/surfaces/patcher/subpatch/raster_barrier.dart';

/// [RasterBarrier] (issue #638): a native window is destroyed only once the
/// raster thread has presented the frames drawn into it.
void main() {
  testWidgets('a view the engine draws waits for a raster round trip', (
    tester,
  ) async {
    var done = false;
    await tester.runAsync(() async {
      // flutter_test's own view wraps the engine's: known by its id, so this
      // takes the raster round trip, which comes back.
      await RasterBarrier.untilDrawn(tester.view);
      done = true;
    });
    expect(done, isTrue);
  });

  testWidgets('a view the engine does not know completes at once', (
    tester,
  ) async {
    // A stand-in window's view: no frame of it is ever in flight, and inside
    // a fake-async test the raster answer could never arrive.
    var done = false;
    unawaited(
      RasterBarrier.untilDrawn(_UnknownView()).then((_) => done = true),
    );
    await tester.pump();
    expect(done, isTrue);
  });
}

class _UnknownView implements ui.FlutterView {
  @override
  int get viewId => 9999;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
