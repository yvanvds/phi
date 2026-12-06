@TestOn('vm')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:phi/domain/project/app_settings/app_settings_controller.dart';
import 'package:phi/domain/project/lifecycle/project_controller.dart';
import 'package:phi/domain/project/store/real_journal_store.dart';
import 'package:phi/domain/project/store/real_project_store.dart';
import 'package:phi/domain/session/session_state.dart';

import '../test_doubles/fake_app_settings_store.dart';

/// Save As / Duplicate on real `.phi` folders (issue #577): the duplicate is a
/// portable copy, so the old folder's `assets/` and `files/` come along, while
/// a first save of a never-saved project copies nothing.
void main() {
  late Directory tempDir;
  late ProjectController controller;
  final copiedFrom = <String>[];

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('phi_save_as_test_');
    copiedFrom.clear();
    final session = SessionState();
    final settings = AppSettingsController(FakeAppSettingsStore());
    controller = ProjectController(
      session: session,
      settings: settings,
      storeFactory: (d) => _RecordingStore(Directory(d), copiedFrom),
      journalStoreFactory: (d) => RealJournalStore(Directory(d)),
      autosaveIntervalOverride: const Duration(hours: 1),
    );
    addTearDown(() {
      controller.dispose();
      settings.dispose();
      session.dispose();
    });
  });

  tearDown(() async {
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  String folder(String name) => p.join(tempDir.path, name);

  File fileIn(String project, String relative) =>
      File(p.joinAll([project, ...relative.split('/')]));

  Future<void> write(String project, String relative, String contents) async {
    final file = fileIn(project, relative);
    await file.create(recursive: true);
    await file.writeAsString(contents);
  }

  test('a first save of a never-saved project copies nothing', () async {
    final first = folder('first.phi');

    await controller.saveAs(first);

    expect(copiedFrom, isEmpty);
    expect(controller.location.value, first);
    expect(await fileIn(first, 'project.json').exists(), isTrue);
    expect(await Directory(p.join(first, 'assets')).exists(), isTrue);
    expect(await Directory(p.join(first, 'files')).exists(), isFalse);
  });

  test('Duplicate copies assets/ and files/ into the new folder', () async {
    final original = folder('original.phi');
    final copy = folder('copy.phi');
    await controller.saveAs(original);
    await write(original, 'assets/kick.wav', 'RIFF');
    await write(original, 'assets/banks/rom1a.syx', 'SYX');
    await write(original, 'files/cues.txt', '2, 62 65 69;');
    await write(original, '.recovery/marker', 'original only');

    await controller.saveAs(copy);

    expect(controller.location.value, copy);
    expect(controller.name.value, 'copy');
    expect(await fileIn(copy, 'project.json').exists(), isTrue);
    expect(await fileIn(copy, 'assets/kick.wav').readAsString(), 'RIFF');
    expect(await fileIn(copy, 'assets/banks/rom1a.syx').readAsString(), 'SYX');
    expect(await fileIn(copy, 'files/cues.txt').readAsString(), '2, 62 65 69;');
    // The original keeps its own copy, and its journal stays behind.
    expect(await fileIn(original, 'files/cues.txt').exists(), isTrue);
    expect(await fileIn(copy, '.recovery/marker').exists(), isFalse);

    // A later Save writes to the copy and leaves its files alone.
    await controller.save();
    expect(await fileIn(copy, 'files/cues.txt').readAsString(), '2, 62 65 69;');
  });
}

/// A [RealProjectStore] that also records each folder it copied from, so a
/// test can tell "copied nothing" from "copied an empty folder".
class _RecordingStore extends RealProjectStore {
  _RecordingStore(super.directory, this._copiedFrom);

  final List<String> _copiedFrom;

  @override
  Future<void> copyReservedFolders(String sourceDirectory) {
    _copiedFrom.add(sourceDirectory);
    return super.copyReservedFolders(sourceDirectory);
  }
}
