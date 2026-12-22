import 'package:flutter_test/flutter_test.dart';
import 'package:phi/surfaces/midi/roll_axis.dart';

/// 16 beats in 400 pixels: 25 px each when they fit.
const _viewport = 400.0;
const _extent = 16;
const _fit = RollAxis(scale: 25);

double _at(RollAxis axis, double pixel) => axis.scroll + pixel / axis.scale;

void main() {
  RollAxis zoom(RollAxis axis, double factor, double anchor) => axis.zoomed(
    factor: factor,
    anchor: anchor,
    viewport: _viewport,
    extent: _extent,
    maxScale: 600,
  );
  RollAxis scroll(RollAxis axis, double to) =>
      axis.scrolledTo(to, viewport: _viewport, extent: _extent);

  group('zoomed', () {
    test('what is under the anchor stays there, in and out', () {
      final nearer = zoom(_fit, 3, 250);
      expect(nearer.scale, 75);
      expect(_at(nearer, 250), closeTo(_at(_fit, 250), 1e-9));

      final further = zoom(nearer, 1 / 1.5, 120);
      expect(further.scale, closeTo(50, 1e-9));
      expect(_at(further, 120), closeTo(_at(nearer, 120), 1e-9));
    });

    test('goes no further out than all of the content', () {
      expect(zoom(zoom(_fit, 2, 300), 0.1, 200), _fit);
    });

    test('keeps the end of the content at the edge', () {
      expect(_at(zoom(_fit, 4, _viewport), _viewport), closeTo(16, 1e-9));
    });

    test('has a ceiling, unless the content is smaller than that', () {
      var axis = _fit;
      for (var i = 0; i < 200; i++) {
        axis = zoom(axis, 2, 200);
      }
      expect(axis.scale, 600);

      final one = const RollAxis(
        scale: 900,
      ).zoomed(factor: 2, anchor: 0, viewport: 900, extent: 1, maxScale: 600);
      expect(one, const RollAxis(scale: 900));
    });
  });

  test('scrolledTo stays within the content', () {
    const axis = RollAxis(scale: 100);
    expect(axis.maxScroll(viewport: _viewport, extent: _extent), 12);
    expect(scroll(axis, 6).scroll, 6);
    expect(scroll(axis, -5).scroll, 0);
    expect(scroll(axis, 99).scroll, 12);
    expect(scroll(_fit, 5).scroll, 0, reason: 'all of it is in view');
  });

  test('showing scrolls no further than needed', () {
    const axis = RollAxis(scale: 100, scroll: 5); // 5 to 9 in view
    RollAxis show(double from, double to) =>
        axis.showing(from, to, viewport: _viewport, extent: _extent);
    expect(show(5, 6), axis);
    expect(show(8, 9), axis);
    expect(show(3, 4).scroll, 3);
    expect(show(10, 11).scroll, 7);
  });

  test('within fits an axis to another viewport and content', () {
    const axis = RollAxis(scale: 100, scroll: 12);
    expect(axis.within(viewport: 400, extent: 16), axis);
    expect(axis.within(viewport: 400, extent: 8).scroll, 4);
    expect(axis.within(viewport: 400, extent: 2), const RollAxis(scale: 200));
  });
}
