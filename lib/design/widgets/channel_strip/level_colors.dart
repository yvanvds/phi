import 'dart:ui';

import '../../tokens/phi_colors.dart';

/// The colours of a peak meter: green, amber when it gets loud, red near clipping.
abstract final class LevelColors {
  /// The levels where amber and red start.
  static const double amber = 0.60;
  static const double red = 0.85;

  static Color of(double level) => level > red
      ? PhiColors.hot
      : level > amber
      ? PhiColors.voice3
      : PhiColors.voice4;

  static Color glowOf(double level) => of(level).withValues(
    alpha: level > red
        ? 0.5
        : level > amber
        ? 0.45
        : 0.35,
  );
}
