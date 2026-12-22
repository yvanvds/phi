import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../gestures/phi_drag_devices.dart';
import '../../tokens/phi_colors.dart';
import '../../tokens/phi_radii.dart';
import '../../tokens/phi_spacing.dart';
import '../../tokens/phi_type.dart';
import 'fader_semantics.dart';

/// Vertical fader control. Voice-coloured fill rises from the bottom of the
/// track; the thumb is a bordered cap that glows in the same voice colour.
///
/// [value] is in `[0.0, 1.0]`. Drag the thumb or tap anywhere on the track to
/// reposition; both gestures emit through [onChanged].
class PhiFader extends StatelessWidget {
  const PhiFader({
    required this.value,
    required this.onChanged,
    this.onChangeEnd,
    this.readout,
    this.label,
    this.semanticLabel,
    this.height = 160,
    this.voiceColor = PhiColors.voice1,
    this.voiceGlow = PhiColors.voice1Soft,
    super.key,
  });

  /// Current value in `[0.0, 1.0]`.
  final double value;

  /// Emitted on tap and drag with the new value in `[0.0, 1.0]`.
  final ValueChanged<double> onChanged;

  /// Emitted when the gesture that was driving [onChanged] finishes — the
  /// release of a tap or a drag, and the cancellation of either.
  ///
  /// Optional, and purely a *hand off*: it carries no value, because everything
  /// it could report has already been reported through [onChanged]. It exists
  /// for owners whose value can also change from elsewhere and who therefore
  /// need to know when the thumb is theirs again — the patcher's slider body
  /// stops following the engine while the user has hold of it (issue #357).
  final VoidCallback? onChangeEnd;

  /// Optional readout shown above the track (e.g. `"-12.4"`, `"0.62"`).
  final String? readout;

  /// Optional caption shown below the track (e.g. `"master"`).
  final String? label;

  /// What a screen reader calls the fader. The [label] when there is none.
  final String? semanticLabel;

  /// Pixel height of the fader track.
  final double height;

  /// Voice colour used for the thumb border, fill, and readout glow.
  final Color voiceColor;

  /// Soft variant of [voiceColor] used for outer glows.
  final Color voiceGlow;

  static const double _trackWidth = 24;
  static const double _thumbHeight = 24;
  static const double _thumbOverhang = 5;

  double _toValue(double localY) {
    // A zero-height track has no travel to map a position onto (issue #460):
    // dividing by it would emit NaN, so a gesture there leaves the value be.
    if (height <= 0) return value.clamp(0.0, 1.0);
    final clamped = localY.clamp(0.0, height);
    return 1.0 - (clamped / height);
  }

  void _onStep(double value) {
    onChanged(value);
    onChangeEnd?.call();
  }

  @override
  Widget build(BuildContext context) {
    final clamped = value.clamp(0.0, 1.0);
    final fillFraction = clamped;
    final thumbCentreFromTop = (1.0 - clamped) * height;
    // A track shorter than the thumb (a patcher slider squeezed into a one-line
    // box, issue #460) has no travel: pin the thumb to the top rather than
    // passing `clamp` an inverted range, which throws on every build. The
    // track's own bounds clip the overhang.
    final maxThumbTop = math.max(0.0, height - _thumbHeight);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        if (readout != null)
          Padding(
            padding: const EdgeInsets.only(bottom: PhiSpacing.s2),
            child: Text(
              readout!,
              style: PhiType.readout().copyWith(
                color: voiceColor,
                shadows: [Shadow(color: voiceGlow, blurRadius: 8)],
              ),
            ),
          ),
        FaderSemantics(
          label: semanticLabel ?? label,
          value: value,
          onStep: _onStep,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            supportedDevices: PhiDragDevices.editing,
            onTapDown: (d) => onChanged(_toValue(d.localPosition.dy)),
            // A tap that turns into a drag cancels first, so both recognisers
            // report their own end and the owner is never left thinking a
            // finished gesture is still in flight.
            onTapUp: (_) => onChangeEnd?.call(),
            onTapCancel: () => onChangeEnd?.call(),
            onVerticalDragStart: (d) => onChanged(_toValue(d.localPosition.dy)),
            onVerticalDragUpdate: (d) =>
                onChanged(_toValue(d.localPosition.dy)),
            onVerticalDragEnd: (_) => onChangeEnd?.call(),
            onVerticalDragCancel: () => onChangeEnd?.call(),
            child: SizedBox(
              width: _trackWidth + _thumbOverhang * 2,
              height: height,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Container(
                    width: _trackWidth,
                    height: height,
                    decoration: BoxDecoration(
                      color: PhiColors.bg1,
                      border: Border.all(color: PhiColors.line1),
                      borderRadius: PhiRadii.all2,
                    ),
                  ),
                  Positioned(
                    left: (_trackWidth + _thumbOverhang * 2 - 1) / 2,
                    top: 0,
                    bottom: 0,
                    child: Container(width: 1, color: PhiColors.line1),
                  ),
                  Positioned(
                    left: _thumbOverhang,
                    right: _thumbOverhang,
                    bottom: 0,
                    height: height * fillFraction,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: voiceColor,
                        boxShadow: [
                          BoxShadow(color: voiceGlow, blurRadius: 10),
                        ],
                      ),
                    ),
                  ),
                  Positioned(
                    left: 0,
                    right: 0,
                    top: (thumbCentreFromTop - _thumbHeight / 2).clamp(
                      0.0,
                      maxThumbTop,
                    ),
                    height: _thumbHeight,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: PhiColors.bg3,
                        border: Border.all(color: PhiColors.lineHot),
                        borderRadius: PhiRadii.all2,
                        boxShadow: [
                          BoxShadow(color: voiceGlow, blurRadius: 12),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (label != null)
          Padding(
            padding: const EdgeInsets.only(top: PhiSpacing.s2),
            child: Text(label!, style: PhiType.caption()),
          ),
      ],
    );
  }
}
