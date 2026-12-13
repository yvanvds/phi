import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phi/surfaces/patcher/patcher_canvas.dart';
import 'package:phi/surfaces/patcher/patcher_node_view.dart';

/// Brings [finder]'s widget on screen the way a user would, before a tap or a
/// drag lands on it (#650).
///
/// `tester.ensureVisible` only drives `Scrollable`s, and the patcher canvas is
/// not one: it is a pan/zoom transform, so an object below or beside its
/// viewport stays there and a tap at its centre misses. Tutorial authors were
/// keeping every clickable above canvas y ≈ 880 to work around that.
///
/// So this helper first lets `ensureVisible` scroll whatever `Scrollable`s the
/// widget sits in (a list inside a node body, a pane that scrolls), then, when
/// the widget is on a [PatcherCanvas] and its box is not wholly inside the
/// canvas viewport, pans the canvas with **middle-drags**, the same gesture a
/// user pans with, until it is, with [margin] to spare. Every stroke starts on
/// empty canvas, never on a node, so no body takes the press and nothing
/// moves but the view. Middle-drags rather than the wheel: the wheel zooms the
/// canvas, and a scrolling body under the pointer gets the wheel first
/// (#637). A widget already in view costs no gesture at all.
///
/// Fails the test naming the widget when it still is not in view.
///
/// ```dart
/// import '../test/surfaces/patcher/test_support/bring_into_view.dart';
///
/// Future<void> tap(Finder f) async {
///   expect(f, findsOneWidget);
///   await bringIntoView(tester, f);
///   await tester.tap(f);
///   await tester.pumpAndSettle();
/// }
/// ```
Future<void> bringIntoView(
  WidgetTester tester,
  Finder finder, {
  double margin = 32,
}) async {
  await tester.ensureVisible(finder);
  final canvas = find.ancestor(
    of: finder,
    matching: find.byType(PatcherCanvas),
  );
  if (canvas.evaluate().isEmpty) return;
  final viewport = tester.getRect(canvas.first);
  for (var round = 0; round < 3; round++) {
    final target = tester.getRect(finder);
    if (_inside(target, viewport)) return;
    await _panCanvas(
      tester,
      canvas.first,
      viewport,
      _panToShow(target, viewport.deflate(margin)),
    );
  }
  final target = tester.getRect(finder);
  expect(
    _inside(target, viewport),
    isTrue,
    reason:
        'panning the patcher canvas brings $finder ($target) into its '
        'viewport ($viewport)',
  );
}

/// Whether [box] lies wholly inside [viewport], give or take rounding.
bool _inside(Rect box, Rect viewport) =>
    box.left >= viewport.left - 0.5 &&
    box.top >= viewport.top - 0.5 &&
    box.right <= viewport.right + 0.5 &&
    box.bottom <= viewport.bottom + 0.5;

/// The smallest pan that puts [box] inside [area]. A box bigger than the
/// area along an axis is lined up with the area's top or left edge.
Offset _panToShow(Rect box, Rect area) {
  double along(double lo, double hi, double areaLo, double areaHi) {
    if (hi - lo > areaHi - areaLo || lo < areaLo) return areaLo - lo;
    if (hi > areaHi) return areaHi - hi;
    return 0;
  }

  return Offset(
    along(box.left, box.right, area.left, area.right),
    along(box.top, box.bottom, area.top, area.bottom),
  );
}

/// Pans the canvas by [delta], in screen pixels, with as many middle-drag
/// strokes as it takes: each stroke presses on empty canvas and moves no
/// further than the viewport allows, as a user's hand would.
Future<void> _panCanvas(
  WidgetTester tester,
  Finder canvas,
  Rect viewport,
  Offset delta,
) async {
  // Presses stay clear of the viewport's edges and of every node, ports and
  // the hover ring around them included.
  final area = viewport.deflate(12);
  final nodes = [
    for (final e
        in find
            .descendant(of: canvas, matching: find.byType(PatcherNodeView))
            .evaluate())
      _screenRect(e.renderObject! as RenderBox).inflate(16),
  ];
  final empty = [
    for (var y = area.top; y <= area.bottom; y += 16)
      for (var x = area.left; x <= area.right; x += 16)
        if (!nodes.any((n) => n.contains(Offset(x, y)))) Offset(x, y),
  ];
  expect(
    empty,
    isNotEmpty,
    reason: 'the patcher canvas has empty space to pan from',
  );

  var remaining = delta;
  for (var stroke = 0; stroke < 50 && remaining.distance >= 0.5; stroke++) {
    // The empty point with the most room to travel towards [remaining].
    var start = empty.first;
    var reach = -1.0;
    for (final p in empty) {
      final t = _reach(p, remaining, area);
      if (t > reach) {
        reach = t;
        start = p;
      }
    }
    final move = remaining * reach;
    expect(
      move.distance,
      greaterThan(0),
      reason: 'room on empty canvas to pan by $remaining',
    );
    final pointer = await tester.startGesture(
      start,
      kind: PointerDeviceKind.mouse,
      buttons: kMiddleMouseButton,
    );
    await tester.pump();
    const steps = 4;
    for (var i = 0; i < steps; i++) {
      await pointer.moveBy(move / steps.toDouble());
      await tester.pump();
    }
    await pointer.up();
    await tester.pump();
    // Leave no mouse parked over the canvas: it would keep a hover the test
    // never asked for.
    await pointer.removePointer();
    await tester.pumpAndSettle();
    remaining -= move;
  }
}

/// Where [box] is drawn on screen, the canvas's zoom included.
Rect _screenRect(RenderBox box) =>
    MatrixUtils.transformRect(box.getTransformTo(null), Offset.zero & box.size);

/// The share of [delta], at most all of it, that a stroke from [p] can
/// travel before leaving [area].
double _reach(Offset p, Offset delta, Rect area) {
  double axis(double at, double d, double lo, double hi) {
    if (d > 0) return (hi - at) / d;
    if (d < 0) return (lo - at) / d;
    return double.infinity;
  }

  return math.min(
    1,
    math.min(
      axis(p.dx, delta.dx, area.left, area.right),
      axis(p.dy, delta.dy, area.top, area.bottom),
    ),
  );
}
