import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../tokens/phi_colors.dart';
import '../../tokens/phi_voices.dart';

/// `~ezdac` and `~ezadc` drawn as **only themselves**: the patch's audio switch
/// as a button with a speaker on it (`~ezdac`) or a microphone (`~ezadc`)
/// (issue #624).
///
/// Max draws `ezdac~` as a speaker you click; libYSE leaves colours and style
/// to the host. On, the button is bordered in the voice colour and glows, and
/// the speaker sends out two sound waves; off, border and glyph go dim and the
/// speaker is silent.
///
/// Visual-only: the click belongs to the caller, so the button stays inert
/// chrome while the canvas is in edit mode (issue #378).
class PatchAudioSwitch extends StatelessWidget {
  const PatchAudioSwitch({
    required this.on,
    required this.voice,
    this.input = false,
    super.key,
  });

  /// Whether the patch's audio is on.
  final bool on;

  /// Voice index in `[1, 6]`; the lit button takes its colour.
  final int voice;

  /// True for `~ezadc`, the audio input: a microphone instead of a speaker.
  final bool input;

  @override
  Widget build(BuildContext context) {
    final color = PhiVoices.color(voice);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: PhiColors.bg1,
        border: Border.all(color: on ? color : PhiColors.line2),
        boxShadow: on
            ? [BoxShadow(color: PhiVoices.glow(voice), blurRadius: 10)]
            : null,
      ),
      child: CustomPaint(
        size: Size.infinite,
        painter: _AudioGlyphPainter(
          color: on ? color : PhiColors.fg3,
          on: on,
          input: input,
        ),
      ),
    );
  }
}

/// The speaker or the microphone, centred in a square the height of the
/// button less a margin.
class _AudioGlyphPainter extends CustomPainter {
  const _AudioGlyphPainter({
    required this.color,
    required this.on,
    required this.input,
  });

  final Color color;
  final bool on;
  final bool input;

  /// The glyph's square as a fraction of the button's shorter side.
  static const double _fraction = 0.64;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final side = math.min(size.width, size.height) * _fraction;
    final box = Rect.fromCenter(
      center: size.center(Offset.zero),
      width: side,
      height: side,
    );
    if (input) {
      _microphone(canvas, box);
    } else {
      _speaker(canvas, box);
    }
  }

  void _speaker(Canvas canvas, Rect b) {
    final s = b.width;
    final fill = Paint()..color = color;
    // The magnet and the cone, facing right.
    final cone = Path()
      ..moveTo(b.left, b.top + s * 0.36)
      ..lineTo(b.left + s * 0.2, b.top + s * 0.36)
      ..lineTo(b.left + s * 0.46, b.top + s * 0.12)
      ..lineTo(b.left + s * 0.46, b.top + s * 0.88)
      ..lineTo(b.left + s * 0.2, b.top + s * 0.64)
      ..lineTo(b.left, b.top + s * 0.64)
      ..close();
    canvas.drawPath(cone, fill);
    if (!on) return;
    final wave = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(1, s * 0.08)
      ..strokeCap = StrokeCap.round;
    final centre = Offset(b.left + s * 0.46, b.center.dy);
    for (final r in [s * 0.24, s * 0.46]) {
      canvas.drawArc(
        Rect.fromCircle(center: centre, radius: r),
        -math.pi / 4,
        math.pi / 2,
        false,
        wave,
      );
    }
  }

  void _microphone(Canvas canvas, Rect b) {
    final s = b.width;
    final cx = b.center.dx;
    // The capsule.
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(cx - s * 0.16, b.top, s * 0.32, s * 0.56),
        Radius.circular(s * 0.16),
      ),
      Paint()..color = color,
    );
    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(1, s * 0.08)
      ..strokeCap = StrokeCap.round;
    // The holder under it, the stem and the foot.
    canvas
      ..drawArc(
        Rect.fromCenter(
          center: Offset(cx, b.top + s * 0.4),
          width: s * 0.56,
          height: s * 0.5,
        ),
        0,
        math.pi,
        false,
        line,
      )
      ..drawLine(
        Offset(cx, b.top + s * 0.65),
        Offset(cx, b.top + s * 0.92),
        line,
      )
      ..drawLine(
        Offset(cx - s * 0.18, b.top + s * 0.92),
        Offset(cx + s * 0.18, b.top + s * 0.92),
        line,
      );
  }

  @override
  bool shouldRepaint(_AudioGlyphPainter old) =>
      old.color != color || old.on != on || old.input != input;
}
