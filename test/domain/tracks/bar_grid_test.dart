import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/tracks/bar_grid.dart';
import 'package:phi/domain/tracks/launch_quantisation.dart';

void main() {
  const grid = BarGrid(origin: 2.5, beatsPerBar: 3);

  test('a bar or beat boundary counts from the origin', () {
    expect(grid.next(LaunchQuantisation.bar, 2.6), 5.5);
    expect(grid.next(LaunchQuantisation.bar, 5.6), 8.5);
    expect(grid.next(LaunchQuantisation.beat, 2.6), 3.5);
    expect(grid.next(LaunchQuantisation.none, 2.6), 2.6);
  });

  test('a beat on the grid is its own boundary, despite rounding', () {
    expect(grid.next(LaunchQuantisation.bar, 5.5), 5.5);
    expect(grid.next(LaunchQuantisation.bar, 5.5 + 1e-12), 5.5);
    expect(grid.next(LaunchQuantisation.beat, 3.5), 3.5);
  });

  test('nothing comes before the first bar', () {
    for (final quantisation in LaunchQuantisation.values) {
      expect(grid.next(quantisation, 1), 2.5);
    }
  });
}
