import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/patcher/playlist_clip.dart';
import 'package:phi/domain/patcher/playlist_state.dart';

/// Reading a `~playlist`'s GUI value (issue #637): the head, then four cells
/// per clip, in the engine's own number spelling (`1000.`).
void main() {
  test('reads the head and a row per clip', () {
    final s = PlaylistState.parse(
      '7 2 2 1 0.25 fade.wav 1000. 0. 1000. song.flac 2500. 500. 1500.',
    );
    expect(s.serial, 7);
    expect(s.count, 2);
    expect(s.playing, 2);
    expect(s.paused, isTrue);
    expect(s.where, 0.25);
    expect(s.clips, const [
      PlaylistClip(name: 'fade.wav', lengthMs: 1000, startMs: 0, endMs: 1000),
      PlaylistClip(
        name: 'song.flac',
        lengthMs: 2500,
        startMs: 500,
        endMs: 1500,
      ),
    ]);
    expect(s.clips[0].isWhole, isTrue);
    expect(s.clips[1].isWhole, isFalse);
    expect(s.clips[1].start, 0.2);
    expect(s.clips[1].end, 0.6);
  });

  test('an empty list, and values it cannot read, play nothing', () {
    expect(PlaylistState.parse('0 0 0 0 0.'), PlaylistState.empty);
    for (final raw in ['', 'on', '1 2 3', 'a b c d e', '1 x 0 0 0']) {
      final s = PlaylistState.parse(raw);
      expect(s.clips, isEmpty, reason: raw);
      expect(s.playing, 0, reason: raw);
    }
  });

  test('a value cut short keeps the clips it has in full', () {
    final s = PlaylistState.parse('3 3 3 0 0.5 a.wav 10 0 10 b.wav 20 0');
    expect(s.clips.map((c) => c.name), ['a.wav']);
    expect(s.playing, 1, reason: 'held to the clips read');
  });

  test('a name of several words runs on until its numbers', () {
    final s = PlaylistState.parse(
      '1 2 0 0 0 my song.wav 1000 0 1000 b.wav 10 0 10',
    );
    expect(s.clips.map((c) => c.name), ['my song.wav', 'b.wav']);
    // A name that is a number is still a name.
    expect(PlaylistState.parse('1 1 0 0 0 1 300 0 300').clips.single.name, '1');
  });

  test(
    'the playhead is held to the file, and a clip with no length is whole',
    () {
      expect(PlaylistState.parse('1 1 1 0 1.5 a 10 0 10').where, 1);
      expect(PlaylistState.parse('1 1 1 0 nan a 10 0 10').where, 0);
      const empty = PlaylistClip(name: 'x', lengthMs: 0, startMs: 0, endMs: 0);
      expect(empty.isWhole, isTrue);
      // Within a frame of either end is still the whole file.
      const near = PlaylistClip(
        name: 'x',
        lengthMs: 1000,
        startMs: 0.02,
        endMs: 999.98,
      );
      expect(near.isWhole, isTrue);
    },
  );
}
