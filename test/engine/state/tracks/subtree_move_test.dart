import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/project/entity_address.dart';
import 'package:phi/engine/state/tracks/subtree_move.dart';

void main() {
  Map<String, String> match(List<String> gone, List<String> appeared) => {
    for (final entry in SubtreeMove.match(
      gone.map(EntityAddress.parse).toSet(),
      appeared.map(EntityAddress.parse).toSet(),
    ).entries)
      '${entry.key}': '${entry.value}',
  };

  test('follows a group and everything in it', () {
    expect(match(['track.a', 'track.a.x'], ['track.b', 'track.b.x']), {
      'track.a': 'track.b',
      'track.a.x': 'track.b.x',
    });
  });

  test('skips the groups made on the way', () {
    expect(match(['track.a'], ['track.g', 'track.g.h', 'track.g.h.b']), {
      'track.a': 'track.g.h.b',
    });
  });

  test(
    'is empty for a removal, an addition, or anything that does not fit',
    () {
      expect(match(['track.a'], []), isEmpty);
      expect(match([], ['track.a']), isEmpty);
      expect(match(['track.a', 'track.b'], ['track.c', 'track.d']), isEmpty);
      expect(
        match(['track.a', 'track.a.x'], ['track.b', 'track.b.y']),
        isEmpty,
      );
    },
  );
}
