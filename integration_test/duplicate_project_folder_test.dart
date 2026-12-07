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
import '../test/engine/test_support/wall_clock_wait.dart';
import '../test/surfaces/patcher/test_support/file_holds.dart';

/// End-to-end proof that Duplicate makes a portable copy of a project (issue
/// #577), through the real [PhiApp] with real `.phi` folders on disk and the
/// real patcher engine ([RealPatcherGateway] on an offline libyse session).
///
/// The project is saved through the project menu, a `.coll` in its patch
/// writes `cues.txt` into `files/`, and an imported sample sits in `assets/`.
/// Duplicate (project menu) writes the copy to a new folder; the original is
/// then deleted, and a `.coll` in the copy still reads `cues.txt` back — from
/// the copy's own `files/`, next to its own copy of the sample.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Duplicate copies the project assets/ and files/ to the new '
      'folder', (tester) async {
    final temp = Directory.systemTemp.createTempSync('phi_577_it_');
    final original = p.join(temp.path, 'cues.phi');
    final copy = p.join(temp.path, 'cues_copy.phi');
    addTearDown(() => temp.deleteSync(recursive: true));
    await tester.binding.setSurfaceSize(const Size(1600, 1100));

    System.instance
      ..requestedSampleRate = 48000
      ..initOffline();
    addTearDown(System.instance.close);
    final logged = <String>[];
    final logSub = Log.instance.messages.listen(logged.add);
    addTearDown(logSub.cancel);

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

    final gateway = RealPatcherGateway();
    final engine = PhiEngine(
      FakeYseGateway(),
      patcherGateway: gateway,
      midiGateway: FakeMidiGateway(),
      telemetryInterval: const Duration(milliseconds: 20),
    );
    final session = SessionState();
    final appSettings = AppSettingsController(FakeAppSettingsStore());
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
    final picker = FakeProjectDirectoryPicker(newLocationPath: original);
    await tester.pumpWidget(
      PhiApp(
        engine: engine,
        session: session,
        projectController: project,
        directoryPicker: picker,
        autoStartProject: true,
      ),
    );
    await tester.pumpAndSettle();

    Future<void> fromMenu(String item) async {
      await tester.tap(
        find.descendant(
          of: find.byType(ProjectMenu),
          matching: find.text(project.name.value),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(item));
      await tester.pumpAndSettle();
    }

    /// A `.coll` in the open project patch, with its first outlet shown in a
    /// `.l` and its fourth (a read finished) counted into a `.i`. The first
    /// call also mounts the patch.
    var mounted = false;
    ({int inst, int coll, int shown, int reads}) collIn() {
      final inst = engine.patchLibrary.openEditor!.instanceId;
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
      if (!mounted) gateway.mountAsSource(inst);
      mounted = true;
      return (inst: inst, coll: coll, shown: shown, reads: reads);
    }

    // ── The original: saved, a patch file written, a sample imported ────────
    await fromMenu('Save');
    await waitFor(
      () => savedTo(project, original),
      what: () => 'saved to $original (${saveState(project)})',
    );
    final c1 = collIn();
    await waitFor(
      () => gateway.isSourceReady(c1.inst),
      what: () => 'patch runs',
    );
    gateway.sendList(c1.inst, c1.coll, 0, '2 62 65 69');
    gateway.sendMessage(c1.inst, c1.coll, 0, 'write cues.txt');
    final cues = File(p.join(original, 'files', 'cues.txt'));
    // The write job creates the file before it writes the bytes (#610).
    await waitFor(
      () => fileHolds(cues, (text) => text.contains('2, 62 65 69;')),
      what: () => 'cues.txt written in the original files/',
    );
    File(p.join(original, 'assets', 'samples', 'kick.wav'))
      ..createSync(recursive: true)
      ..writeAsStringSync('RIFF');

    // ── Duplicate into a new folder ─────────────────────────────────────────
    picker.newLocationPath = copy;
    await fromMenu('Duplicate…');
    await waitFor(
      () => savedTo(project, copy),
      what: () => 'duplicated to $copy (${saveState(project)})',
    );
    expect(find.text('cues_copy'), findsWidgets, reason: 'the copy is open');
    expect(gateway.fileFolder, p.join(copy, 'files'));
    expect(
      File(p.join(copy, 'files', 'cues.txt')).readAsStringSync(),
      contains('2, 62 65 69;'),
    );
    expect(
      File(p.join(copy, 'assets', 'samples', 'kick.wav')).readAsStringSync(),
      'RIFF',
    );

    // The copy stands alone: with the original gone, its patch still reads
    // the file back from the copy's own files/.
    await tester.runAsync(() => Directory(original).delete(recursive: true));
    final c2 = collIn();
    gateway.sendMessage(c2.inst, c2.coll, 0, 'read cues.txt');
    await waitFor(
      () => gateway.guiValue(c2.inst, c2.reads) == '1',
      what: () => 'read cues.txt finished: $logged',
    );
    gateway.sendInt(c2.inst, c2.coll, 0, 2);
    expect(gateway.guiValue(c2.inst, c2.shown), '62 65 69');

    await tester.pumpWidget(const SizedBox());
    await engine.dispose();
  });
}
