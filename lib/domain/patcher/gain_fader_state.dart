import 'gain_fader_args.dart';

/// Where a `~gain` fader stands (issue #598): the object's GUI value, two
/// cells `<position> <size>`, as the engine reports it.
///
/// [position] runs from 0 (silence) to `size - 1`, and the fader draws it as
/// a [fraction] of its throw. A drag goes the other way: [positionAt] turns a
/// point on the throw into the whole position the object takes.
class GainFaderState {
  const GainFaderState({required this.position, required this.size});

  /// Read the object's GUI value. A missing or malformed size is [fallbackSize]
  /// (the size the object was built with), and a missing or malformed position
  /// is 0, where a fader starts; both are held where the engine holds them.
  factory GainFaderState.parse(String gui, {required int fallbackSize}) {
    final cells = gui.trim().split(RegExp(r'\s+'));
    num? at(int i) => i < cells.length ? num.tryParse(cells[i]) : null;
    final asked = at(1);
    final size = asked == null
        ? GainFaderArgs.sizeOf(fallbackSize)
        : GainFaderArgs.sizeOf(asked);
    return GainFaderState(position: holdTo(at(0) ?? 0, size), size: size);
  }

  /// The slider position, 0 to `size - 1`.
  final int position;

  /// The number of positions.
  final int size;

  /// The highest position.
  int get top => size - 1;

  /// [position] as a fraction of the throw, 0 at the bottom and 1 at the top.
  double get fraction => top <= 0 ? 0 : position / top;

  /// The position nearest [fraction] of the throw (0 at the bottom).
  int positionAt(double fraction) =>
      fraction.isNaN ? position : holdTo(fraction.clamp(0.0, 1.0) * top, size);

  /// The fraction of the throw [position] sits at on a fader of [size].
  static double fractionOf(int position, int size) =>
      size <= 1 ? 0 : position.clamp(0, size - 1) / (size - 1);

  /// [value] as a whole position on a fader of [size]: rounded to the nearest
  /// step and held to `0 .. size - 1`.
  static int holdTo(num value, int size) {
    if (value.isNaN) return 0;
    if (value.isInfinite) return value > 0 ? size - 1 : 0;
    return value.round().clamp(0, size - 1);
  }

  @override
  bool operator ==(Object other) =>
      other is GainFaderState &&
      other.position == position &&
      other.size == size;

  @override
  int get hashCode => Object.hash(position, size);

  @override
  String toString() => 'GainFaderState($position of $size)';
}
