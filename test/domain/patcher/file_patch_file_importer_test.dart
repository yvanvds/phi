import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:phi/domain/patcher/file_patch_file_importer.dart';
import 'package:phi/domain/patcher/patch_file_path.dart';

/// Putting a dropped file where a patch finds it by name (issue #654).
void main() {
  late Directory temp;
  late String folder;
  late String outside;
  late FilePatchFileImporter importer;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('phi-654-import-');
    folder = p.join(temp.path, 'files');
    outside = p.join(temp.path, 'desktop');
    Directory(outside).createSync();
    importer = FilePatchFileImporter(folder);
  });

  tearDown(() => temp.deleteSync(recursive: true));

  String write(String dir, String name, List<int> bytes) {
    final file = File(p.join(dir, name));
    file.parent.createSync(recursive: true);
    file.writeAsBytesSync(bytes);
    return file.path;
  }

  List<String> inFolder() => [
    for (final e in Directory(folder).listSync(recursive: true))
      if (e is File) p.relative(e.path, from: folder).replaceAll(r'\', '/'),
  ]..sort();

  test(
    'a file already in the folder is named by its path from there',
    () async {
      final one = write(folder, p.join('takes', 'one.wav'), [1]);
      final kick = write(folder, 'kick.wav', [2]);
      expect(await importer.import(one), 'takes/one.wav');
      expect(await importer.import(kick), 'kick.wav');
      expect(inFolder(), ['kick.wav', 'takes/one.wav'], reason: 'no copies');
      expect(PatchFilePath.resolve(folder, 'takes/one.wav'), p.normalize(one));
    },
  );

  test('a file from elsewhere is copied in, making the folder', () async {
    final a = write(outside, 'a.wav', [1, 2, 3]);
    expect(await importer.import(a), 'a.wav');
    expect(File(p.join(folder, 'a.wav')).readAsBytesSync(), [1, 2, 3]);
    expect(File(a).existsSync(), isTrue, reason: 'copied, not moved');
  });

  test('the same file dropped again is not copied twice; a different one '
      'with its name gets the next free name', () async {
    final a = write(outside, 'a.wav', [1, 2, 3]);
    expect(await importer.import(a), 'a.wav');
    expect(await importer.import(a), 'a.wav');
    final other = write(p.join(outside, 'x'), 'a.wav', [1, 2, 4]);
    expect(await importer.import(other), 'a-1.wav');
    final third = write(p.join(outside, 'y'), 'a.wav', [9]);
    expect(await importer.import(third), 'a-2.wav');
    expect(await importer.import(other), 'a-1.wav');
    expect(inFolder(), ['a-1.wav', 'a-2.wav', 'a.wav']);
  });

  test(
    'white space in a name becomes _, since a message splits on it',
    () async {
      final take = write(outside, 'my  first\ttake.wav', [5]);
      expect(await importer.import(take), 'my_first_take.wav');
      // One in the folder already is copied beside it under the new name.
      final inside = write(folder, p.join('takes', 'last take.wav'), [6]);
      expect(await importer.import(inside), 'last_take.wav');
      expect(inFolder(), [
        'last_take.wav',
        'my_first_take.wav',
        'takes/last take.wav',
      ]);
    },
  );

  test('a file that is not there throws', () async {
    await expectLater(
      importer.import(p.join(outside, 'gone.wav')),
      throwsA(isA<FileSystemException>()),
    );
  });
}
