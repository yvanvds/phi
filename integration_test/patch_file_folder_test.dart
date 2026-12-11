import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:phi/app.dart';
import 'package:phi/domain/project/app_settings/app_settings_controller.dart';
import 'package:phi/domain/project/lifecycle/project_controller.dart';
import 'package:phi/domain/project/registry_seed.dart';
import 'package:phi/domain/project/store/real_journal_store.dart';
import 'package:phi/domain/project/store/real_project_store.dart';
import 'package:phi/domain/project/store/registry_codecs.dart';
import 'package:phi/domain/session/session_state.dart';
import 'package:phi/engine/bridge/real_patcher_gateway.dart';
import 'package:phi/engine/engine.dart';
import 'package:phi/shell/project/project_menu.dart';
import 'package:yse/yse.dart';

import '../test/domain/project/test_doubles/fake_app_settings_store.dart';
import '../test/domain/project/test_doubles/fake_project_directory_picker.dart';
import '../test/domain/project/test_support/saved_to.dart';
import '../test/engine/test_doubles/fake_midi_gateway.dart';
import '../test/engine/test_doubles/fake_yse_gateway.dart';
import '../test/engine/test_support/pin_engine_log_file.dart';
import '../test/engine/test_support/wall_clock_wait.dart';
import '../test/surfaces/patcher/test_support/file_holds.dart';

/// End-to-end proof that a project patch's files live in the project (issue
/// #566), through the real [PhiApp] with a real `.phi` folder on disk and the
/// real patcher engine ([RealPatcherGateway] on an offline libyse session).
///
/// Launch 1 starts from one working directory, saves the new project through
/// the project menu, and a `.coll` in its patch writes `cues.txt`: the file
/// lands in `<project>.phi/files/`, an absolute or `..` name is refused with a
/// line in the engine log, and a later save leaves the file alone. Launch 2
/// starts from another working directory, reopens the project from the
/// recents, and `read cues.txt` finds the file again.
///
/// The patch's messages are sent through the gateway — exactly what a clicked
/// message box sends — since the canvas gestures are covered elsewhere.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a project patch writes its files into the project folder and '
      'reads them back after a restart elsewhere', (tester) async {
    final temp = Directory.systemTemp.createTempSync('phi_566_it_');
    final oldDir = Directory.current;
    final dir = p.join(temp.path, 'cues.phi');
    final filesDir = p.join(dir, 'files');
    final work1 = Directory(p.join(temp.path, 'work1'))..createSync();
    final work2 = Directory(p.join(temp.path, 'work2'))..createSync();
    addTearDown(() {
      Directory.current = oldDir;
      temp.deleteSync(recursive: true);
    });
    final settings = FakeAppSettingsStore();
    await tester.binding.setSurfaceSize(const Size(1600, 1100));

    // Waits, rendering the offline session, until [done] holds: the engine asks
    // the resolver on its file thread, and real file I/O completes outside the
    // test's fake clock.
    // [what] is built when the wait gives up, so it reports the final state.
    Future<void> waitFor(
      bool Function() done, {
      required String Function() what,
    }) async {
      await waitUntilAsync(
        done,
        step: () async {
          System.instance
            ..renderOffline(2)
            ..update();
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 2)),
          );
          await tester.pump();
        },
        pause: Duration.zero,
      );
      expect(done(), isTrue, reason: what());
    }

    Future<
      ({
        PhiEngine engine,
        RealPatcherGateway gateway,
        ProjectController project,
      })
    >
    launch(String key) async {
      final gateway = RealPatcherGateway();
      final engine = PhiEngine(
        FakeYseGateway(),
        patcherGateway: gateway,
        midiGateway: FakeMidiGateway(),
        telemetryInterval: const Duration(milliseconds: 20),
      );
      final session = SessionState();
      final appSettings = AppSettingsController(settings);
      final project = ProjectController(
        session: session,
        settings: appSettings,
        storeFactory: (d) => RealProjectStore(
          Directory(d),
          codecs: defaultEntityCodecs(),
          groupPayloadKinds: defaultGroupPayloadKinds(),
        ),
        journalStoreFactory: (d) => RealJournalStore(Directory(d)),
        seedRegistry: seedDefaultProject,
        autosaveIntervalOverride: const Duration(hours: 1),
      );
      addTearDown(() {
        project.dispose();
        appSettings.dispose();
        session.dispose();
      });
      await tester.pumpWidget(
        PhiApp(
          key: ValueKey(key),
          engine: engine,
          session: session,
          projectController: project,
          directoryPicker: FakeProjectDirectoryPicker(newLocationPath: dir),
          autoStartProject: true,
        ),
      );
      return (engine: engine, gateway: gateway, project: project);
    }

    /// A `.coll` in the open project patch, with its first outlet shown in a
    /// `.l` and its fourth (a read finished) counted into a `.i`.
    ({int inst, int coll, int shown, int reads}) collIn(
      PhiEngine engine,
      RealPatcherGateway gateway,
    ) {
      final library = engine.patchLibrary;
      final inst = library.openEditor!.instanceId;
      final coll = gateway.createObject(inst, '.coll');
      final shown = gateway.createObject(inst, '.l');
      final counter = gateway.createObject(inst, '.counter');
      final reads = gateway.createObject(inst, '.i');
      void wire(int a, int outlet, int b) => gateway.connect(
        inst,
        fromHandleId: a,
        outlet: outlet,
        toHandleId: b,
        inlet: 0,
      );
      wire(coll, 0, shown);
      wire(coll, 3, counter);
      wire(counter, 0, reads);
      // Mounted on master directly: the seeded patch has no placement, and a
      // read reports done only from a patch that renders.
      gateway.mountAsSource(inst);
      return (inst: inst, coll: coll, shown: shown, reads: reads);
    }

    Future<void> saveFromMenu(ProjectController project) async {
      await tester.tap(
        find.descendant(
          of: find.byType(ProjectMenu),
          matching: find.text(project.name.value),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
    }

    // ── Launch 1, started from work1 ─────────────────────────────────────────
    // Before the first working-directory change: libYSE would otherwise open
    // its log file in work1 and hold it open past System.close() (#592).
    pinEngineLogFile();
    Directory.current = work1;
    System.instance
      ..requestedSampleRate = 48000
      ..initOffline();
    final logged = <String>[];
    var logSub = Log.instance.messages.listen(logged.add);

    final one = await launch('launch-1');
    await tester.pumpAndSettle();
    expect(one.project.location.value, isNull, reason: 'a fresh project');

    // Save puts the new project on disk; its patches now keep their files there.
    await saveFromMenu(one.project);
    await waitFor(
      () => savedTo(one.project, dir),
      what: () => 'saved to $dir (${saveState(one.project)})',
    );
    expect(one.gateway.fileFolder, filesDir);

    final c1 = collIn(one.engine, one.gateway);
    final g1 = one.gateway;
    await waitFor(
      () => g1.isSourceReady(c1.inst),
      what: () => 'the patch runs',
    );
    g1.sendList(c1.inst, c1.coll, 0, '2 62 65 69');
    g1.sendMessage(c1.inst, c1.coll, 0, 'write cues.txt');
    final cues = File(p.join(filesDir, 'cues.txt'));
    // The write job creates the file before it writes the bytes (#610).
    await waitFor(
      () => fileHolds(cues, (text) => text.contains('2, 62 65 69;')),
      what: () => 'cues.txt written in the project files/',
    );
    expect(File(p.join(work1.path, 'cues.txt')).existsSync(), isFalse);

    // A name that leaves the folder is refused, and the log says so.
    // Rooted on every platform, and free of the spaces and drive colons a temp
    // path may carry into a message.
    const outside = '/phi-566-outside.txt';
    g1.sendMessage(c1.inst, c1.coll, 0, 'write $outside');
    g1.sendMessage(c1.inst, c1.coll, 0, 'write ../escape.txt');
    bool refused(String name) =>
        logged.any((l) => l.contains('.coll may not write "$name"'));
    await waitFor(
      () => refused(outside) && refused('../escape.txt'),
      what: () => 'both refusals logged: $logged',
    );
    expect(File(outside).existsSync(), isFalse);
    expect(File(p.join(dir, 'escape.txt')).existsSync(), isFalse);

    // A save prunes stale entity files; the patch's own files are not one.
    one.project.markDirty();
    await saveFromMenu(one.project);
    await waitFor(() => !one.project.isDirty.value, what: () => 'saved again');
    expect(cues.existsSync(), isTrue);

    // ── Launch 2, started from work2 ─────────────────────────────────────────
    await tester.pumpWidget(const SizedBox());
    await one.engine.dispose();
    await logSub.cancel();
    System.instance.close();
    Directory.current = work2;
    System.instance
      ..requestedSampleRate = 48000
      ..initOffline();
    addTearDown(System.instance.close);
    logged.clear();
    logSub = Log.instance.messages.listen(logged.add);
    addTearDown(logSub.cancel);

    final two = await launch('launch-2');
    await tester.pumpAndSettle();
    await waitFor(
      () => two.project.location.value == dir,
      what: () => 'reopened from the recents',
    );
    expect(two.gateway.fileFolder, filesDir);

    final c2 = collIn(two.engine, two.gateway);
    final g2 = two.gateway;
    await waitFor(
      () => g2.isSourceReady(c2.inst),
      what: () => 'the patch runs',
    );
    g2.sendMessage(c2.inst, c2.coll, 0, 'read cues.txt');
    await waitFor(
      () => g2.guiValue(c2.inst, c2.reads) == '1',
      what: () => 'read cues.txt finished: $logged',
    );
    g2.sendInt(c2.inst, c2.coll, 0, 2);
    expect(g2.guiValue(c2.inst, c2.shown), '62 65 69');
    expect(File(p.join(work2.path, 'cues.txt')).existsSync(), isFalse);

    await tester.pumpWidget(const SizedBox());
    await two.engine.dispose();
  });
}
