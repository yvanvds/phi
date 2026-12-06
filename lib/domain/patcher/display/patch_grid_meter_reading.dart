import 'dart:typed_data';

import 'patch_display_state.dart';

/// What a grid of level meters (`~gridmeter`) shows: a brightness and a mute
/// state per cell, one cell per signal inlet (issue #571).
class PatchGridMeterReading extends PatchDisplayState {
  PatchGridMeterReading({required this.levels, required this.muted})
    : assert(levels.length == muted.length);

  /// Each cell's brightness: 0 at the bottom of the meter's range, 1 at 0 dB,
  /// above 1 when the signal is louder than 0 dB.
  final Float32List levels;

  /// Each cell's mute state, `true` for muted.
  final List<bool> muted;

  /// How many cells the grid has.
  int get cells => levels.length;

  @override
  bool showsSameAs(PatchDisplayState other) {
    if (other is! PatchGridMeterReading || other.cells != cells) return false;
    for (var i = 0; i < cells; i++) {
      if (other.levels[i] != levels[i] || other.muted[i] != muted[i]) {
        return false;
      }
    }
    return true;
  }

  @override
  String toString() => 'PatchGridMeterReading(levels: $levels, muted: $muted)';
}
