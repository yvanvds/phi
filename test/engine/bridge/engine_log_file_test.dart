import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:phi/core/per_user_folders.dart';
import 'package:phi/engine/bridge/engine_log_file.dart';

/// [EngineLogFile] against a stand-in for libYSE's `Log.logfile` setter
/// (issue #594). The stand-in does what an engine before libYSE 3.3 does on
/// the first touch of its log: it creates the default `YSElog.txt` in the
/// working directory, with its start-of-log header, before it switches to the
/// new path. The bundled engine, which no longer does, is covered by
/// `integration_test/engine_log_file_test.dart`.
void main() {
  late Directory root;
  late String work;
  late String logs;
  late List<String> setPaths;

  void engineSetter(String path) {
    setPaths.add(path);
    final stray = File(p.join(work, EngineLogFile.defaultFileName));
    if (!stray.existsSync()) {
      stray.writeAsStringSync('=== start of YSE log ===\n');
    }
  }

  setUp(() {
    root = Directory.systemTemp.createTempSync('engine_log_file_');
    work = p.join(root.path, 'launch');
    Directory(work).createSync();
    logs = p.join(root.path, 'state', 'phi', 'logs');
    setPaths = [];
  });

  tearDown(() => root.deleteSync(recursive: true));

  EngineLogFile pinFor({String? directory}) => EngineLogFile(
    directory: directory ?? logs,
    workingDirectory: work,
    setLogfile: engineSetter,
  );

  test('points the engine log at an absolute file in the logs folder, '
      'creating the folder', () {
    final file = pinFor();
    file.pin();

    expect(setPaths, [p.join(logs, EngineLogFile.fileName)]);
    expect(p.isAbsolute(setPaths.single), isTrue);
    expect(file.path, setPaths.single);
    expect(Directory(logs).existsSync(), isTrue);
  });

  test('removes the YSElog.txt the switch leaves in the working directory', () {
    pinFor().pin();

    expect(Directory(work).listSync(), isEmpty);
  });

  test('keeps a YSElog.txt that was there before', () {
    final earlier = File(p.join(work, EngineLogFile.defaultFileName))
      ..writeAsStringSync('an older session\n');

    pinFor().pin();

    expect(earlier.readAsStringSync(), 'an older session\n');
  });

  test('still pins, without throwing, when the logs folder cannot be made', () {
    // A file where a parent folder should be: createSync(recursive) fails.
    final blocker = File(p.join(root.path, 'blocker'))..writeAsStringSync('');
    final unreachable = p.join(blocker.path, 'logs');

    pinFor(directory: unreachable).pin();

    expect(setPaths, [p.join(unreachable, EngineLogFile.fileName)]);
    expect(Directory(work).listSync(), isEmpty);
  });

  test('pinning twice is harmless', () {
    final file = pinFor();
    file.pin();
    file.pin();

    expect(setPaths, hasLength(2));
    expect(setPaths.toSet(), {file.path});
    expect(Directory(work).listSync(), isEmpty);
  });

  test('production() logs next to the session logs and cleans the current '
      'working directory', () {
    final file = EngineLogFile.production();

    expect(file.directory, PerUserFolders.host().logsDirectory());
    expect(file.workingDirectory, Directory.current.path);
  });
}
