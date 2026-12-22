import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';

/// Moves two fingers on a touchpad by [pan] with the pointer at [at], and
/// spreads them to [scale]. The content moves along with [pan], as with a
/// finger on a touchscreen.
Future<void> touchpadScroll(
  WidgetTester tester,
  Offset at,
  Offset pan, {
  double scale = 1,
}) async {
  const steps = 5;
  final pad = await tester.createGesture(kind: PointerDeviceKind.trackpad);
  await pad.panZoomStart(at);
  for (var step = 1; step <= steps; step++) {
    await pad.panZoomUpdate(
      at,
      pan: pan * (step / steps),
      scale: 1 + (scale - 1) * step / steps,
    );
    await tester.pump(const Duration(milliseconds: 16));
  }
  await pad.panZoomEnd();
  await tester.pumpAndSettle();
}
