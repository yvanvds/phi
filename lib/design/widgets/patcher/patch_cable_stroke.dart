import 'package:flutter/painting.dart';

import '../../../domain/patcher/patch_port_kind.dart';
import '../../tokens/phi_colors.dart';

/// The line a cable is drawn with, by what it carries: solid for audio, dashed
/// for messages, double for a delay-line link (issue #666).
///
/// One place, so the cable under the pointer looks like the one it becomes
/// when it is dropped.
abstract final class PatchCableStroke {
  /// The colour of a link, whatever its ends: it carries no data of its own,
  /// so it wears no data colour.
  static const Color linkColor = PhiColors.fg1;

  /// The soft glow under a cable of [color]: the same hue at low alpha.
  static Color glowOf(Color color) => color.withValues(alpha: 0.3);

  /// Clear space between the two lines of a link.
  static const double _linkGap = 1.8;

  /// How far apart the points of a link's lines are sampled.
  static const double _linkStep = 4;

  /// Draws [path] on [canvas] in [kind]'s line style with [paint].
  static void draw(Canvas canvas, Path path, PatchPortKind kind, Paint paint) {
    switch (kind) {
      case PatchPortKind.audio:
        canvas.drawPath(path, paint);
      case PatchPortKind.control:
        canvas.drawPath(_dashed(path, dash: 4, gap: 3), paint);
      case PatchPortKind.link:
        final offset = (_linkGap + paint.strokeWidth) / 2;
        canvas
          ..drawPath(_beside(path, offset), paint)
          ..drawPath(_beside(path, -offset), paint);
    }
  }

  static Path _dashed(
    Path source, {
    required double dash,
    required double gap,
  }) {
    final out = Path();
    for (final metric in source.computeMetrics()) {
      var distance = 0.0;
      var draw = true;
      while (distance < metric.length) {
        final next = distance + (draw ? dash : gap);
        if (draw) {
          out.addPath(
            metric.extractPath(distance, next.clamp(0.0, metric.length)),
            Offset.zero,
          );
        }
        distance = next;
        draw = !draw;
      }
    }
    return out;
  }

  /// [source] moved [offset] pixels to its side, all along its length.
  static Path _beside(Path source, double offset) {
    final out = Path();
    for (final metric in source.computeMetrics()) {
      final steps = (metric.length / _linkStep).ceil();
      for (var i = 0; i <= steps; i++) {
        final tangent = metric.getTangentForOffset(metric.length * i / steps);
        if (tangent == null) continue;
        final normal = Offset(-tangent.vector.dy, tangent.vector.dx);
        final at = tangent.position + normal * offset;
        i == 0 ? out.moveTo(at.dx, at.dy) : out.lineTo(at.dx, at.dy);
      }
    }
    return out;
  }
}
