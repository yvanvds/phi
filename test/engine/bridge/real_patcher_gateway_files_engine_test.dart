import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:phi/domain/patcher/file_patch_file_importer.dart';
import 'package:phi/domain/patcher/playlist_state.dart';
import 'package:phi/engine/bridge/patch_file_scope.dart';
import 'package:phi/engine/bridge/real_patcher_gateway.dart';
import 'package:yse/yse.dart';

import '../../surfaces/patcher/test_support/file_holds.dart';
import '../test_support/pin_engine_log_file.dart';
import '../test_support/sine_wav.dart';
import '../test_support/wall_clock_wait.dart';

/// [RealPatcherGateway]'s patch-file folder against the real engine (issue
/// #566): the `Patcher.pathResolver` it installs maps every file a patch reads
/// or writes into [RealPatcherGateway.fileFolder] (a project's `files/`) or,
/// for a tutorial, its scratch folder, and refuses a name that would leave it.
///
/// Headless, on an offline session. The working directory is switched to a
/// separate temp folder so a file that went by the engine's own rules (into
/// the working directory) can never pass for one in the folder.
void main() {
  late Directory temp;
  late Directory workDir;
  late Directory oldDir;
  late String project;
  late String scratch;
  late List<String> logged;
  late RealPatcherGateway gateway;

  setUpAll(() {
    System.instance
      ..requestedSampleRate = 48000
      ..initOffline();
  });

  tearDownAll(() => System.instance.close());

  setUp(() {
    temp = Directory.systemTemp.createTempSync('phi_566_');
    workDir = Directory(p.join(temp.path, 'work'))..createSync();
    oldDir = Directory.current;
    pinEngineLogFile();
    Directory.current = workDir;
    project = p.join(temp.path, 'gig.phi', 'files');
    scratch = p.join(temp.path, 'scratch');
    logged = [];
    gateway = RealPatcherGateway(scratchFileFolder: scratch, log: logged.add);
  });

  tearDown(() {
    gateway.disposeAll();
    Directory.current = oldDir;
    temp.deleteSync(recursive: true);
  });

  void render(int blocks) {
    for (var i = 0; i < blocks; i++) {
      System.instance
        ..renderOffline(1)
        ..update();
    }
  }

  // The engine asks the resolver on its file thread and the answer comes back
  // through this isolate's event loop, so yield between blocks.
  Future<void> renderUntil(bool Function() done, {String? reason}) async {
    await waitUntilAsync(
      done,
      step: () => render(1),
      pause: const Duration(milliseconds: 2),
    );
    expect(done(), isTrue, reason: reason);
  }

  Future<void> mount(int inst) async {
    gateway.mountAsSource(inst);
    await renderUntil(() => gateway.isSourceReady(inst), reason: 'mounted');
  }

  /// A mounted instance holding one `.coll` with entry 2 = `62 65 69`, its
  /// first outlet shown in a `.l` and its fourth (read done) counted.
  Future<({int inst, int coll, int shown, int reads})> collPatch({
    PatchFileScope files = PatchFileScope.project,
  }) async {
    final inst = gateway.createInstance(mainOutputs: 1, files: files);
    final coll = gateway.createObject(inst, '.coll');
    final shown = gateway.createObject(inst, '.l');
    final reads = gateway.createObject(inst, '.counter');
    final readsShown = gateway.createObject(inst, '.i');
    void wire(int a, int outlet, int b) => gateway.connect(
      inst,
      fromHandleId: a,
      outlet: outlet,
      toHandleId: b,
      inlet: 0,
    );
    wire(coll, 0, shown);
    wire(coll, 3, reads);
    wire(reads, 0, readsShown);
    gateway.sendList(inst, coll, 0, '2 62 65 69');
    await mount(inst);
    return (inst: inst, coll: coll, shown: shown, reads: readsShown);
  }

  File fileAt(String folder, String name) => File(p.join(folder, name));

  // The collection [collPatch] stores, written out: the write job creates the
  // file before it writes the bytes, so wait on the contents (#610).
  bool writtenOut(File file) =>
      fileHolds(file, (text) => text.contains('2, 62 65 69;'));

  test('a project patch writes into the files folder, which it creates, '
      'and reads back from it', () async {
    gateway.fileFolder = project;
    final c = await collPatch();
    expect(Directory(project).existsSync(), isFalse);

    gateway.sendMessage(c.inst, c.coll, 0, 'write cues.txt');
    final written = fileAt(project, 'cues.txt');
    await renderUntil(() => writtenOut(written), reason: 'cues.txt in files/');
    expect(fileAt(workDir.path, 'cues.txt').existsSync(), isFalse);

    gateway.sendMessage(c.inst, c.coll, 0, 'clear');
    gateway.sendMessage(c.inst, c.coll, 0, 'read cues.txt');
    await renderUntil(
      () => gateway.guiValue(c.inst, c.reads) == '1',
      reason: 'the read finished',
    );
    gateway.sendInt(c.inst, c.coll, 0, 2);
    expect(gateway.guiValue(c.inst, c.shown), '62 65 69');
    expect(logged, isEmpty);
  });

  test('a subfolder in the name is created on write', () async {
    gateway.fileFolder = project;
    final c = await collPatch();
    gateway.sendMessage(c.inst, c.coll, 0, 'write takes/cues.txt');
    final written = File(p.join(project, 'takes', 'cues.txt'));
    await renderUntil(
      () => writtenOut(written),
      reason: 'files/takes/cues.txt',
    );
  });

  test('an absolute or .. name is refused, with a log line', () async {
    gateway.fileFolder = project;
    final c = await collPatch();
    final outside = p.join(temp.path, 'outside.txt');
    gateway.sendMessage(c.inst, c.coll, 0, 'write $outside');
    gateway.sendMessage(c.inst, c.coll, 0, 'write ../escape.txt');
    await renderUntil(() => logged.length == 2, reason: 'both refusals logged');
    render(50);

    expect(File(outside).existsSync(), isFalse);
    expect(fileAt(p.dirname(project), 'escape.txt').existsSync(), isFalse);
    expect(fileAt(temp.path, 'escape.txt').existsSync(), isFalse);
    expect(logged[0], contains('.coll may not write "$outside"'));
    expect(logged[1], contains('.coll may not write "../escape.txt"'));
    expect(logged[1], contains(project));
  });

  test('with no project folder the engine keeps its own rules', () async {
    final c = await collPatch();
    expect(gateway.patcherFor(c.inst)!.pathResolver, isNull);
    gateway.sendMessage(c.inst, c.coll, 0, 'write cues.txt');
    final written = fileAt(workDir.path, 'cues.txt');
    await renderUntil(
      () => writtenOut(written),
      reason: 'the working directory',
    );
  });

  test('setting the folder reaches a patch that is already open, and '
      'clearing it removes the resolver', () async {
    final c = await collPatch();
    gateway.fileFolder = project;
    expect(gateway.patcherFor(c.inst)!.pathResolver, isNotNull);
    gateway.sendMessage(c.inst, c.coll, 0, 'write cues.txt');
    await renderUntil(() => writtenOut(fileAt(project, 'cues.txt')));

    gateway.fileFolder = null;
    expect(gateway.patcherFor(c.inst)!.pathResolver, isNull);
  });

  test('a tutorial writes into the scratch folder, not the project', () async {
    gateway.fileFolder = project;
    final c = await collPatch(files: PatchFileScope.scratch);
    gateway.sendMessage(c.inst, c.coll, 0, 'write cues.txt');
    await renderUntil(() => writtenOut(fileAt(scratch, 'cues.txt')));
    expect(fileAt(project, 'cues.txt').existsSync(), isFalse);

    // A project folder change leaves a tutorial alone.
    gateway.fileFolder = null;
    expect(gateway.patcherFor(c.inst)!.pathResolver, isNotNull);
  });

  test('fileFolderOf names the folder of each instance\'s scope', () {
    final mine = gateway.createInstance(mainOutputs: 1);
    final tutorial = gateway.createInstance(
      mainOutputs: 1,
      files: PatchFileScope.scratch,
    );
    expect(gateway.fileFolderOf(mine), isNull, reason: 'never saved');
    expect(gateway.fileFolderOf(tutorial), scratch);
    gateway.fileFolder = project;
    expect(gateway.fileFolderOf(mine), project);
    expect(gateway.fileFolderOf(tutorial), scratch);
    expect(gateway.fileFolderOf(999), isNull, reason: 'no such instance');
  });

  test('a sound file from elsewhere, imported into the folder, appends to a '
      '~playlist by the name the importer gives it (#654)', () async {
    gateway.fileFolder = project;
    final elsewhere = p.join(temp.path, 'desktop', 'my take.wav');
    File(elsewhere)
      ..parent.createSync(recursive: true)
      ..writeAsBytesSync(sineWav(seconds: 0.5, sampleRate: 48000));
    final name = await FilePatchFileImporter(project).import(elsewhere);
    expect(name, 'my_take.wav');

    final inst = gateway.createInstance(mainOutputs: 1);
    final list = gateway.createObject(inst, '~playlist');
    await mount(inst);
    gateway.sendMessage(inst, list, 0, 'append $name');
    PlaylistState shown() => PlaylistState.parse(gateway.guiValue(inst, list));
    await renderUntil(() => shown().count == 1, reason: 'appended');
    expect(shown().clips.single.name, 'my_take.wav');
    expect(shown().clips.single.lengthMs, closeTo(500, 1));
    expect(logged, isEmpty);
  });

  // Issue #668: yse 0.3.0 saved the path the resolver had answered, 0.4.0
  // saves the name and asks the resolver about every saved clip.
  test('a saved ~playlist finds its clips again, by name or by the full path '
      'yse 0.3.0 saved, and no file outside the folder', () async {
    gateway.fileFolder = project;
    Directory(project).createSync(recursive: true);
    final wav = sineWav(seconds: 0.5, sampleRate: 48000);
    fileAt(project, 'take.wav').writeAsBytesSync(wav);
    final outside = p.join(temp.path, 'outside.wav');
    File(outside).writeAsBytesSync(wav);

    final source = gateway.createInstance(mainOutputs: 1);
    final list = gateway.createObject(source, '~playlist');
    await mount(source);
    gateway.sendMessage(source, list, 0, 'append take.wav');
    PlaylistState shown(int inst) => PlaylistState.parse(
      gateway.guiValue(inst, gateway.enumerate(inst).objects.single.handleId),
    );
    await renderUntil(() => shown(source).count == 1, reason: 'appended');
    final saved = gateway.dumpJson(source);
    expect(saved, isNot(contains(temp.path)), reason: 'saved by name');

    Future<int> reopen(String file) async {
      final dump = jsonDecode(saved) as Map<String, Object?>;
      final record = dump.values.whereType<Map<String, Object?>>().singleWhere(
        (r) => r['type'] == '~playlist',
      );
      final clips = (record['state']! as Map)['clips'] as List;
      (clips.single as Map)['file'] = file;
      final inst = gateway.createInstance(mainOutputs: 1);
      gateway.parseJson(inst, jsonEncode(dump));
      await mount(inst);
      return inst;
    }

    final byName = await reopen('take.wav');
    await renderUntil(() => shown(byName).count == 1, reason: 'by name');
    final byPath = await reopen(p.join(project, 'take.wav'));
    await renderUntil(() => shown(byPath).count == 1, reason: 'by path');
    expect(shown(byPath).clips.single.name, 'take.wav');
    expect(logged, isEmpty);

    final escaping = await reopen(outside);
    await renderUntil(() => logged.length == 1, reason: 'refused');
    render(50);
    expect(shown(escaping).count, 0);
    expect(logged.single, contains('~playlist may not read "$outside"'));
  });

  test('a patch rebuilt after an engine restart resolves into the folder '
      'again', () async {
    gateway.fileFolder = project;
    final first = await collPatch();
    gateway.sendMessage(first.inst, first.coll, 0, 'write cues.txt');
    await renderUntil(() => writtenOut(fileAt(project, 'cues.txt')));

    // The engine's audio-session restart: patches go, the session closes
    // (which removes every resolver), and the patches are created again.
    gateway.disposeAll();
    System.instance
      ..close()
      ..requestedSampleRate = 48000
      ..initOffline();

    final again = await collPatch();
    gateway.sendMessage(again.inst, again.coll, 0, 'clear');
    gateway.sendMessage(again.inst, again.coll, 0, 'read cues.txt');
    await renderUntil(
      () => gateway.guiValue(again.inst, again.reads) == '1',
      reason: 'read back from files/ after the restart',
    );
    gateway.sendInt(again.inst, again.coll, 0, 2);
    expect(gateway.guiValue(again.inst, again.shown), '62 65 69');
  });
}
