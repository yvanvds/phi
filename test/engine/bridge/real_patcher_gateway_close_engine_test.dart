import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:phi/engine/bridge/patch_file_scope.dart';
import 'package:phi/engine/bridge/real_patcher_gateway.dart';
import 'package:yse/yse.dart';

import '../../surfaces/patcher/test_support/file_holds.dart';
import '../test_support/pin_engine_log_file.dart';
import '../test_support/wall_clock_wait.dart';

/// A file a patch was just told to write still reaches the disk when the patch
/// closes in the same turn (issue #611), against the real engine on an offline
/// session.
///
/// Every file name goes through the path resolver, which answers on this
/// isolate's event loop: a `write` and a dispose in one turn leave the request
/// unasked, and `Patcher.dispose` refuses it.
void main() {
  late Directory temp;
  late Directory oldDir;
  late String project;
  late String scratch;
  late List<String> logged;
  late RealPatcherGateway gateway;

  void openSession() => System.instance
    ..requestedSampleRate = 48000
    ..initOffline();

  setUpAll(openSession);

  tearDownAll(() => System.instance.close());

  setUp(() {
    temp = Directory.systemTemp.createTempSync('phi_611_');
    // Away from the repo, so a file written by the engine's own rules (into
    // the working directory) shows up in none of the folders below.
    oldDir = Directory.current;
    pinEngineLogFile();
    Directory.current = Directory(p.join(temp.path, 'work'))..createSync();
    project = p.join(temp.path, 'gig.phi', 'files');
    scratch = p.join(temp.path, 'scratch');
    logged = [];
    gateway = RealPatcherGateway(scratchFileFolder: scratch, log: logged.add)
      ..fileFolder = project;
  });

  tearDown(() {
    gateway.disposeAll();
    Directory.current = oldDir;
    temp.deleteSync(recursive: true);
  });

  /// A `.coll` named [args] holding [entry], in a patch of its own.
  ({int inst, int coll}) collPatch({
    String name = '',
    String args = '',
    String entry = '2 62 65 69',
    PatchFileScope files = PatchFileScope.project,
  }) {
    final inst = gateway.createInstance(
      mainOutputs: 1,
      name: name,
      files: files,
    );
    final coll = gateway.createObject(inst, '.coll', args: args);
    gateway.sendList(inst, coll, 0, entry);
    return (inst: inst, coll: coll);
  }

  Future<void> mount(int inst) async {
    gateway.mountAsSource(inst);
    await waitUntilAsync(
      () => gateway.isSourceReady(inst),
      step: () => System.instance
        ..renderOffline(1)
        ..update(),
    );
    expect(gateway.isSourceReady(inst), isTrue, reason: 'mounted');
  }

  bool written(String folder, String name, {String text = '2, 62 65 69;'}) =>
      fileHolds(File(p.join(folder, name)), (held) => held.contains(text));

  /// Waits without rendering: a closing patch is in no mix.
  Future<void> closed() async {
    await waitUntilAsync(() => gateway.fileRequestsInFlight == 0);
    expect(gateway.fileRequestsInFlight, 0);
  }

  test('a write sent in the turn the patch closes lands in files/', () async {
    final c = collPatch();
    gateway.sendMessage(c.inst, c.coll, 0, 'write cues.txt');
    gateway.disposeInstance(c.inst);

    expect(gateway.patcherFor(c.inst), isNull, reason: 'gone at once');
    expect(gateway.fileRequestsInFlight, 1);
    await closed();
    expect(written(project, 'cues.txt'), isTrue);
    expect(logged, isEmpty);
  });

  test('so does one from a patch that is sounding', () async {
    final c = collPatch();
    await mount(c.inst);
    gateway.sendMessage(c.inst, c.coll, 0, 'write cues.txt');
    gateway.disposeInstance(c.inst);
    await closed();
    expect(written(project, 'cues.txt'), isTrue);
  });

  test('a tutorial that closes writes into the scratch folder', () async {
    final c = collPatch(files: PatchFileScope.scratch);
    gateway.sendMessage(c.inst, c.coll, 0, 'write cues.txt');
    gateway.disposeInstance(c.inst);
    await closed();
    expect(written(scratch, 'cues.txt'), isTrue);
  });

  test('closeAll waits for every patch, closed earlier or now, before the '
      'session goes', () async {
    final early = collPatch();
    gateway.sendMessage(early.inst, early.coll, 0, 'write early.txt');
    gateway.disposeInstance(early.inst);
    final late = collPatch();
    gateway.sendMessage(late.inst, late.coll, 0, 'write late.txt');
    final idle = collPatch();

    final closing = gateway.closeAll();
    expect(gateway.patcherFor(late.inst), isNull);
    expect(gateway.patcherFor(idle.inst), isNull);
    await closing!;
    System.instance.close();
    expect(written(project, 'early.txt'), isTrue);
    expect(written(project, 'late.txt'), isTrue);
    openSession();
  });

  test('closeAll with nothing in flight is done when it returns', () {
    collPatch();
    expect(gateway.closeAll(), isNull);
    expect(gateway.closeAll(), isNull, reason: 'and again');
  });

  test('disposeAll does not wait, and logs what it lost', () async {
    final open = collPatch();
    gateway.sendMessage(open.inst, open.coll, 0, 'write open.txt');
    final closing = collPatch();
    gateway.sendMessage(closing.inst, closing.coll, 0, 'write closing.txt');
    gateway.disposeInstance(closing.inst);

    gateway.disposeAll();
    expect(gateway.fileRequestsInFlight, 0);
    expect(logged.single, contains('2 unfinished file request(s)'));
    await pumpEventQueue();
    expect(Directory(project).existsSync(), isFalse);
  });

  group('a project switch, which moves the folder and then closes the old '
      'patches', () {
    for (final (to, next) in [
      ('another project', 'next.phi'),
      ('a new, unsaved one', null),
    ]) {
      test('to $to, leaves the write in the old project', () async {
        final nextFiles = next == null
            ? null
            : p.join(temp.path, next, 'files');
        final c = collPatch();
        gateway.sendMessage(c.inst, c.coll, 0, 'write cues.txt');
        gateway.fileFolder = nextFiles;
        gateway.disposeInstance(c.inst);
        await closed();
        expect(written(project, 'cues.txt'), isTrue);
        if (nextFiles != null) {
          expect(Directory(nextFiles).existsSync(), isFalse);
        }
        expect(Directory.current.listSync(), isEmpty);
      });
    }

    test('a patch that stays open (Save As) follows the folder from the next '
        'turn on', () async {
      final copy = p.join(temp.path, 'copy.phi', 'files');
      final c = collPatch();
      gateway.sendMessage(c.inst, c.coll, 0, 'write before.txt');
      gateway.fileFolder = copy;
      await closed();
      gateway.sendMessage(c.inst, c.coll, 0, 'write after.txt');
      await closed();
      expect(written(copy, 'after.txt'), isTrue);
      expect(
        written(project, 'before.txt') || written(copy, 'before.txt'),
        isTrue,
      );
    });
  });

  test('a patch opened under the name of one still closing keeps its own '
      'named .coll', () async {
    final old = collPatch(name: 'main', args: 'cues');
    gateway.sendMessage(old.inst, old.coll, 0, 'write cues.txt');
    final saved = () {
      final other = collPatch(name: 'other', args: 'cues', entry: '7 70 71');
      final dump = gateway.dumpJson(other.inst);
      gateway.disposeInstance(other.inst);
      return dump;
    }();
    gateway.disposeInstance(old.inst);

    final next = gateway.createInstance(mainOutputs: 1, name: 'main');
    gateway.parseJson(next, saved);
    final coll = gateway.enumerate(next).objects.single.handleId;
    expect('${gateway.objectState(next, coll)}', contains('70 71'));
    expect('${gateway.objectState(next, coll)}', isNot(contains('62 65 69')));

    await closed();
    expect(written(project, 'cues.txt'), isTrue, reason: 'the old contents');
  });
}
