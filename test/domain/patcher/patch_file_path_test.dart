import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:phi/domain/patcher/patch_file_path.dart';

/// The name rules for the files a patch reads and writes (issue #566).
void main() {
  final folder = p.join(p.separator, 'sets', 'gig.phi', 'files');
  String? resolve(String name) => PatchFilePath.resolve(folder, name);

  test('the files folder is files/ inside the project folder', () {
    final project = p.join(p.separator, 'sets', 'gig.phi');
    expect(PatchFilePath.folderIn(project), p.join(project, 'files'));
  });

  group('a relative name lands inside the folder', () {
    test('a plain file name', () {
      expect(resolve('cues.txt'), p.join(folder, 'cues.txt'));
    });

    test('a subfolder, with / or \\ on every platform', () {
      final expected = p.join(folder, 'takes', 'one.wav');
      expect(resolve('takes/one.wav'), expected);
      expect(resolve(r'takes\one.wav'), expected);
    });

    test('. segments and doubled separators are dropped', () {
      expect(resolve('./takes//one.wav'), p.join(folder, 'takes', 'one.wav'));
    });

    test('a name with dots that is not .. is an ordinary name', () {
      expect(resolve('...txt'), p.join(folder, '...txt'));
      expect(resolve('a..b'), p.join(folder, 'a..b'));
    });
  });

  group('a name that would leave the folder is refused', () {
    for (final name in [
      '',
      '.',
      '/etc/passwd',
      r'\Windows\win.ini',
      r'C:\Windows\win.ini',
      'C:/x.txt',
      'c:x.txt',
      r'\\server\share\x.txt',
      '..',
      '../escape.txt',
      r'..\escape.txt',
      'takes/../../escape.txt',
      'takes/..',
    ]) {
      test('"$name"', () => expect(resolve(name), isNull));
    }
  });
}
