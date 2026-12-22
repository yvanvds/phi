import 'dart:math' as math;

import 'package:flutter/foundation.dart';

/// Zoom and scroll position of one axis of the piano roll: the beats, or the pitch
/// lanes. Immutable: a gesture gives a new one.
///
/// The methods take the `viewport`, the pixels there are, and the `extent`, how many
/// beats or lanes there are in all. They keep the content filling the viewport.
@immutable
class RollAxis {
  const RollAxis({required this.scale, this.scroll = 0});

  /// Pixels per beat, or per lane.
  final double scale;

  /// The beat or lane at the leading edge.
  final double scroll;

  /// The largest [scroll], which has the end of the content at the trailing edge. 0
  /// when all of it fits.
  double maxScroll({required double viewport, required num extent}) =>
      math.max(0, extent.toDouble() - viewport / scale);

  /// This axis in a viewport or on content of another size than it was made for.
  RollAxis within({required double viewport, required num extent}) => RollAxis(
    scale: math.max(scale, viewport / extent),
    scroll: scroll,
  ).scrolledTo(scroll, viewport: viewport, extent: extent);

  /// Puts [position] at the leading edge, as far as the content goes.
  RollAxis scrolledTo(
    double position, {
    required double viewport,
    required num extent,
  }) => RollAxis(
    scale: scale,
    scroll: position.clamp(0.0, maxScroll(viewport: viewport, extent: extent)),
  );

  /// Magnifies by [factor] around [anchor], a pixel position: what is there stays
  /// there. Not further out than all of the content, and not past [maxScale].
  RollAxis zoomed({
    required double factor,
    required double anchor,
    required double viewport,
    required num extent,
    required double maxScale,
  }) {
    final minScale = viewport / extent;
    final double limit = math.max(minScale, maxScale);
    final next = (scale * factor).clamp(minScale, limit);
    return RollAxis(scale: next, scroll: scroll).scrolledTo(
      scroll + anchor / scale - anchor / next,
      viewport: viewport,
      extent: extent,
    );
  }

  /// Scrolls no further than needed to have [from] to [to] in the viewport.
  RollAxis showing(
    double from,
    double to, {
    required double viewport,
    required num extent,
  }) {
    final shown = viewport / scale;
    if (from < scroll - _epsilon) {
      return scrolledTo(from, viewport: viewport, extent: extent);
    }
    if (to > scroll + shown + _epsilon) {
      return scrolledTo(to - shown, viewport: viewport, extent: extent);
    }
    return this;
  }

  static const double _epsilon = 1e-6;

  @override
  bool operator ==(Object other) =>
      other is RollAxis && other.scale == scale && other.scroll == scroll;

  @override
  int get hashCode => Object.hash(scale, scroll);

  @override
  String toString() => 'RollAxis(scale: $scale, scroll: $scroll)';
}
