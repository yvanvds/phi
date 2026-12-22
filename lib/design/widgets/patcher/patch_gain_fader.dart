import 'package:flutter/widgets.dart';

import '../../tokens/phi_colors.dart';
import '../../tokens/phi_voices.dart';

/// The `~gain` object drawn as **only itself**: an upright mixer fader, its
/// throw filled in the voice colour up to a bordered thumb, with a tick on
/// either side of the track where the fader is at unity gain (issue #598).
///
/// The fader fills the node, so a resized `~gain` is a longer throw. Positions
/// are fractions of the throw, 0 at the bottom (silence) and 1 at the top.
///
/// Visual-only: the drag belongs to the caller, so the fader stays inert
/// chrome while the canvas is in edit mode (issue #378).
class PatchGainFader extends StatelessWidget {
  const PatchGainFader({
    required this.position,
    required this.voice,
    this.unity,
    super.key,
  });

  /// The thumb, as a 0–1 fraction of the throw.
  final double position;

  /// Where unity gain sits, as a 0–1 fraction of the throw — null for a taper
  /// that has no unity position.
  final double? unity;

  /// Voice index in `[1, 6]`; the fill and the thumb's glow take its colour.
  final int voice;

  /// The height of the thumb; the throw is the node's height less this, so
  /// the thumb's centre reaches both ends without leaving the node.
  static const double thumbHeight = 10;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: Size.infinite,
    painter: _GainFaderPainter(
      position: position.clamp(0.0, 1.0),
      unity: unity?.clamp(0.0, 1.0),
      color: PhiVoices.color(voice),
      glow: PhiVoices.glow(voice),
    ),
  );

  /// The y of [fraction] of the throw on a fader [height] tall: the centre of
  /// the thumb standing there. A drag maps back through [fractionAt].
  static double yOf(double fraction, double height) {
    final throw_ = height - thumbHeight;
    if (throw_ <= 0) return height / 2;
    return thumbHeight / 2 + (1 - fraction.clamp(0.0, 1.0)) * throw_;
  }

  /// The fraction of the throw at [y] on a fader [height] tall, held to 0–1.
  static double fractionAt(double y, double height) {
    final throw_ = height - thumbHeight;
    if (throw_ <= 0) return 0;
    return (1 - (y - thumbHeight / 2) / throw_).clamp(0.0, 1.0);
  }
}

class _GainFaderPainter extends CustomPainter {
  const _GainFaderPainter({
    required this.position,
    required this.unity,
    required this.color,
    required this.glow,
  });

  final double position;
  final double? unity;
  final Color color;
  final Color glow;

  /// Width of the track the fill rises in.
  static const double _trackWidth = 10;

  /// Width of the thumb, either side of the track.
  static const double _thumbWidth = 26;

  /// Length of a unity tick, beside the track.
  static const double _tick = 6;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final cx = size.width / 2;
    final track = Rect.fromCenter(
      center: Offset(cx, size.height / 2),
      width: _trackWidth,
      height: size.height,
    );
    const corner = Radius.circular(2);
    canvas
      ..drawRRect(
        RRect.fromRectAndRadius(track, corner),
        Paint()..color = PhiColors.bg1,
      )
      ..drawRRect(
        RRect.fromRectAndRadius(track.deflate(0.5), corner),
        Paint()
          ..color = PhiColors.line1
          ..style = PaintingStyle.stroke,
      );

    final y = PatchGainFader.yOf(position, size.height);
    if (position > 0) {
      canvas.drawRect(
        Rect.fromLTRB(track.left + 2, y, track.right - 2, size.height - 1),
        Paint()..color = color,
      );
    }

    if (unity case final u?) {
      final uy = PatchGainFader.yOf(u, size.height);
      final tick = Paint()
        ..color = PhiColors.fg2
        ..strokeWidth = 1;
      const half = _thumbWidth / 2;
      canvas
        ..drawLine(Offset(cx - half - _tick, uy), Offset(cx - half, uy), tick)
        ..drawLine(Offset(cx + half, uy), Offset(cx + half + _tick, uy), tick);
    }

    final thumb = RRect.fromRectAndRadius(
      Rect.fromCenter(
        center: Offset(cx, y),
        width: _thumbWidth,
        height: PatchGainFader.thumbHeight,
      ),
      corner,
    );
    canvas
      ..drawRRect(
        thumb.inflate(2),
        Paint()
          ..color = glow
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
      )
      ..drawRRect(thumb, Paint()..color = PhiColors.bg3)
      ..drawRRect(
        thumb.deflate(0.5),
        Paint()
          ..color = PhiColors.lineHot
          ..style = PaintingStyle.stroke,
      )
      ..drawLine(
        Offset(thumb.left + 4, y),
        Offset(thumb.right - 4, y),
        Paint()
          ..color = color
          ..strokeWidth = 1,
      );
  }

  @override
  bool shouldRebuildSemantics(_GainFaderPainter old) => false;

  @override
  bool shouldRepaint(_GainFaderPainter old) =>
      old.position != position ||
      old.unity != unity ||
      old.color != color ||
      old.glow != glow;
}
