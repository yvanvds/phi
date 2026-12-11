import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/patcher/playlist_append.dart';

void main() {
  group('PlaylistAppend (#654)', () {
    test('a row is the place before its clip; past the last, the end', () {
      expect(PlaylistAppend.placeAt(0, 3), 1);
      expect(PlaylistAppend.placeAt(2, 3), 3);
      expect(PlaylistAppend.placeAt(3, 3), isNull);
      expect(PlaylistAppend.placeAt(9, 3), isNull);
      expect(PlaylistAppend.placeAt(0, 0), isNull, reason: 'an empty list');
      expect(PlaylistAppend.placeAt(-1, 3), 1, reason: 'above the top row');
    });

    test('several files go in one after the other, in order', () {
      expect(PlaylistAppend.messages(['a.wav', 'b.wav'], 2), [
        'append a.wav 2',
        'append b.wav 3',
      ]);
      expect(PlaylistAppend.messages(['a.wav', 'b.wav'], null), [
        'append a.wav',
        'append b.wav',
      ]);
      expect(PlaylistAppend.messages([], 1), isEmpty);
    });
  });
}
