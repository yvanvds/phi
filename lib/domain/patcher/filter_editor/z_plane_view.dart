import 'dart:math' as math;

import '../function_view.dart';
import 'z_plane_root.dart';
import 'z_plane_state.dart';

/// How a `~zplane`'s z plane maps onto the pixels of its box (issue #485).
///
/// The plane is the square from -[extent] to +[extent] on both axes, real
/// part to the right and imaginary part **up**, drawn as the largest square
/// that fits the box less [inset] on every side, centred in it. Pixel
/// positions are in the box's own coordinates, origin top left.
///
/// Values read off a pixel snap to [step], a power of ten no finer than one
/// pixel's worth, so a drag lands on a number a person would type.
class ZPlaneView {
  /// The plane out to [extent] fitted into a [width] by [height] box.
  factory ZPlaneView({
    required double width,
    required double height,
    double extent = minExtent,
  }) {
    final side = math.max(0.0, math.min(width, height) - 2 * inset);
    return ZPlaneView._(
      side,
      width / 2,
      height / 2,
      extent > 0 ? extent : minExtent,
    );
  }

  const ZPlaneView._(this.side, this.centreX, this.centreY, this.extent);

  /// The gap between the box's edge and the plane, in pixels.
  static const double inset = 6;

  /// The least the plane shows: the unit circle with room around it.
  static const double minExtent = 1.25;

  /// The most the plane shows, however far a root has gone.
  static const double maxExtent = 10;

  /// How close to a marker's centre, in pixels, a press takes it.
  static const double hitRadius = 8;

  /// How close to the real axis, in pixels, a dragged root lands on it.
  static const double axisSnap = 4;

  /// The plane a [state] needs: [minExtent], or further when a root lies
  /// beyond it, with a margin, up to [maxExtent].
  static double extentFor(ZPlaneState? state) {
    final reach = (state?.reach ?? 0) * 1.15;
    return reach.clamp(minExtent, maxExtent);
  }

  /// The plane's side, in pixels.
  final double side;

  /// The pixel position of the origin.
  final double centreX;
  final double centreY;

  /// How far the plane reaches from the origin on each axis.
  final double extent;

  /// Pixels per unit.
  double get scale => side / (2 * extent);

  /// The value step one pixel is worth, rounded down to a power of ten.
  double get step {
    if (!(scale > 0)) return 0;
    final exponent = (math.log(1 / scale) / math.ln10).floor();
    return math.pow(10, exponent).toDouble();
  }

  /// The pixel position of [real] + i·[imaginary].
  (double, double) toPixel(double real, double imaginary) =>
      (centreX + real * scale, centreY - imaginary * scale);

  /// The point under pixel ([px], [py]), neither snapped nor clamped.
  (double, double) planeAt(double px, double py) {
    if (!(scale > 0)) return (0, 0);
    return ((px - centreX) / scale, (centreY - py) / scale);
  }

  /// The point under pixel ([px], [py]), kept on the plane and snapped, and
  /// put on the real axis when it is within [axisSnap] pixels of it.
  (double, double) snappedAt(double px, double py) {
    final (re, im) = planeAt(px, py);
    final real = FunctionView.snap(re.clamp(-extent, extent), step);
    final onAxis = (py - centreY).abs() <= axisSnap;
    final imaginary = onAxis
        ? 0.0
        : FunctionView.snap(im.clamp(-extent, extent), step);
    return (real == 0 ? 0.0 : real, imaginary == 0 ? 0.0 : imaginary);
  }

  /// The root a press at ([px], [py]) takes, or null: the nearest within
  /// [hitRadius], the later one in [roots] on a tie (poles are drawn over
  /// zeroes).
  ZPlaneRoot? hit(List<ZPlaneRoot> roots, double px, double py) {
    ZPlaneRoot? best;
    var bestDistance = hitRadius;
    for (final r in roots) {
      final (x, y) = toPixel(r.real, r.imaginary);
      final d = math.sqrt(math.pow(px - x, 2) + math.pow(py - y, 2));
      if (d <= bestDistance) {
        best = r;
        bestDistance = d;
      }
    }
    return best;
  }
}
