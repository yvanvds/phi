import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/patcher/playlist_move_drag.dart';

/// A `~playlist` clip dragged by its grip (issue #637).
void main() {
  test('starts where the clip is and moves nothing there', () {
    final d = PlaylistMoveDrag(clip: 2, count: 3);
    expect(d.place, 2);
    expect(d.moves, isFalse);
  });

  test('drops the clip at the place under the pointer', () {
    final d = PlaylistMoveDrag(clip: 3, count: 3)..update(1);
    expect(d.moves, isTrue);
    expect(d.message, 'move 3 1');
  });

  test('a place past either end is held to the list', () {
    final d = PlaylistMoveDrag(clip: 1, count: 3)..update(9);
    expect(d.place, 3);
    d.update(-2);
    expect(d.place, 1);
    expect(d.moves, isFalse);
  });
}
