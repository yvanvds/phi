import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/patcher/sound_file_name.dart';

void main() {
  test('SoundFileName takes sound files by extension, case ignored (#654)', () {
    for (final name in [
      'a.wav',
      'b.AIFF',
      'c.aif',
      'd.flac',
      'e.ogg',
      'f.mp3',
      'g.opus',
      '/x/y/z.Wav',
    ]) {
      expect(SoundFileName.matches(name), isTrue, reason: name);
    }
    for (final name in ['notes.txt', 'wav', 'a.wav.txt', 'a.', 'song.mid']) {
      expect(SoundFileName.matches(name), isFalse, reason: name);
    }
  });
}
