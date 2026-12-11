import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/patcher/playlist_select_drag.dart';

/// A selection dragged across a `~playlist` clip (issue #637).
void main() {
  test('the press is one end and the pointer the other, either way', () {
    final d = PlaylistSelectDrag(clip: 2, at: 0.5)..update(0.75);
    expect((d.low, d.high), (0.5, 0.75));
    expect(d.message, 'selection 2 0.5000 0.7500');
    d.update(0.25);
    expect((d.low, d.high), (0.25, 0.5));
    expect(d.message, 'selection 2 0.2500 0.5000');
  });

  test('held to the file', () {
    final d = PlaylistSelectDrag(clip: 1, at: -0.2)..update(1.4);
    expect((d.low, d.high), (0.0, 1.0));
    d.update(double.nan);
    expect((d.low, d.high), (0.0, 0.0));
  });

  test('a drag that spans nothing selects nothing', () {
    final d = PlaylistSelectDrag(clip: 1, at: 0.3);
    expect(d.isEmpty, isTrue);
    d.update(0.3005);
    expect(d.isEmpty, isTrue);
    d.update(0.31);
    expect(d.isEmpty, isFalse);
  });
}
