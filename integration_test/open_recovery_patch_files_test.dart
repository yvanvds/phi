import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:phi/app.dart';
import 'package:phi/domain/project/app_settings/app_settings_controller.dart';
import 'package:phi/domain/project/entity_address.dart';
import 'package:phi/domain/project/lifecycle/project_controller.dart';
import 'package:phi/domain/project/project_registry.dart';
import 'package:phi/domain/project/registry_seed.dart';
import 'package:phi/domain/project/store/project_manifest.dart';
import 'package:phi/domain/project/store/project_snapshot.dart';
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
import '../test/domain/project/test_doubles/hooked_project_store.dart';
import '../test/domain/project/test_support/saved_to.dart';
import '../test/engine/test_doubles/fake_midi_gateway.dart';
import '../test/engine/test_doubles/fake_yse_gateway.dart';
import '../test/engine/test_support/pin_engine_log_file.dart';
import '../test/engine/test_support/wall_clock_wait.dart';
import '../test/surfaces/patcher/test_support/file_holds.dart';

/// End-to-end proof that a patch writes into its own project while another one
/// is opened with a crash recovery (issue #676), through the real [PhiApp]
/// with real `.phi` folders and the real patcher engine on an offline libyse
/// session.
///
/// The performer opens a project whose journal holds unsaved work and picks
/// `replay all`. While the recovered state is being saved, the old project's
/// patch is still open and running, and its `.coll` gets a `write`. The file
/// lands in the old project's `files/`, and the one of the same name in the
/// opened project keeps its contents.
///
/// The `write` goes through the gateway, as a clicked message box sends it,
/// from a hook on the recovery's save: that is the moment it has to come.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late Directory temp;
  late Directory oldDir;
  late Directory work;
  late String dir;
  late String crashedDir;

  /// Runs at the start of every save into [crashedDir].
  late Future<void> Function() onRecoverySave;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('phi_676_it_');
    oldDir = Directory.current;
    work = Directory(p.join(temp.path, 'work'))..createSync();
    dir = p.join(temp.path, 'cues.phi');
    crashedDir = p.join(temp.path, 'crashed.phi');
    onRecoverySave = () async {};
    // Before the working directory changes: libYSE would otherwise open its
    // log file in there and keep it open (#592).
    pinEngineLogFile();
    Directory.current = work;
    System.instance
      ..requestedSampleRate = 48000
      ..initOffline();
  });

  tearDown(() {
    System.instance.close();
    Directory.current = oldDir;
    temp.deleteSync(recursive: true);
  });

  RealProjectStore realStore(String d) => RealProjectStore(
    Directory(d),
    codecs: defaultEntityCodecs(),
    groupPayloadKinds: defaultGroupPayloadKinds(),
  );

  File cuesIn(String project) => File(p.join(project, 'files', 'cues.txt'));

  /// Writes the project to recover: a clean save, one journaled command after
  /// it, and a `cues.txt` of its own.
  Future<void> writeCrashedProject() async {
    final registry = ProjectRegistry();
    seedDefaultProject(registry);
    await realStore(crashedDir).save(
      ProjectSnapshot(
        manifest: const ProjectManifest(name: 'crashed'),
        registry: registry,
      ),
    );
    registry.dispose();
    await RealJournalStore(Directory(crashedDir)).append(
      jsonEncode(const {'type': 'create_entity', 'address': 'code.recovered'}),
    );
    cuesIn(crashedDir)
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('its own');
  }

  /// Starts the app on a new project, saves it as [dir] and puts a `.coll`
  /// with something in it in its patch.
  Future<
    ({
      PhiEngine engine,
      RealPatcherGateway gateway,
      ProjectController project,
      int inst,
      int coll,
    })
  >
  launch(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1600, 1100));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final gateway = RealPatcherGateway();
    final engine = PhiEngine(
      FakeYseGateway(),
      patcherGateway: gateway,
      midiGateway: FakeMidiGateway(),
      telemetryInterval: const Duration(milliseconds: 20),
    );
    final session = SessionState();
    final settings = AppSettingsController(FakeAppSettingsStore());
    final project = ProjectController(
      session: session,
      settings: settings,
      storeFactory: (d) => HookedProjectStore(
        realStore(d),
        onSave: () async {
          if (d == crashedDir) await onRecoverySave();
        },
      ),
      journalStoreFactory: (d) => RealJournalStore(Directory(d)),
      seedRegistry: seedDefaultProject,
      autosaveIntervalOverride: const Duration(hours: 1),
    );
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      await engine.dispose();
      project.dispose();
      settings.dispose();
      session.dispose();
    });
    await tester.pumpWidget(
      PhiApp(
        engine: engine,
        session: session,
        projectController: project,
        directoryPicker: FakeProjectDirectoryPicker(
          openPath: crashedDir,
          newLocationPath: dir,
        ),
        autoStartProject: true,
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.descendant(
        of: find.byType(ProjectMenu),
        matching: find.text(project.name.value),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    await waitUntilAsync(
      () => savedTo(project, dir),
      step: tester.pump,
      pause: const Duration(milliseconds: 2),
    );
    expect(savedTo(project, dir), isTrue, reason: saveState(project));

    final inst = engine.patchLibrary.openEditor!.instanceId;
    final coll = gateway.createObject(inst, '.coll');
    gateway.sendList(inst, coll, 0, '2 62 65 69');
    return (
      engine: engine,
      gateway: gateway,
      project: project,
      inst: inst,
      coll: coll,
    );
  }

  testWidgets('a write during the recovery of the next project lands in the '
      'old one', (tester) async {
    await writeCrashedProject();
    final app = await launch(tester);

    bool written(String project) =>
        fileHolds(cuesIn(project), (text) => text.contains('2, 62 65 69;'));
    var saving = false;
    onRecoverySave = () async {
      saving = true;
      app.gateway.sendMessage(app.inst, app.coll, 0, 'write cues.txt');
      await waitUntilAsync(() => written(dir) || written(crashedDir));
    };

    await tester.tap(
      find.descendant(
        of: find.byType(ProjectMenu),
        matching: find.text(app.project.name.value),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open…'));
    await tester.pumpAndSettle();
    await waitUntilAsync(
      () => find.text('replay all').evaluate().isNotEmpty,
      step: tester.pump,
      pause: const Duration(milliseconds: 2),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('replay all'));
    await waitUntilAsync(
      () => savedTo(app.project, crashedDir),
      step: tester.pump,
      pause: const Duration(milliseconds: 2),
    );
    expect(savedTo(app.project, crashedDir), isTrue);
    await tester.pumpAndSettle();

    expect(saving, isTrue, reason: 'the recovered state was saved');
    expect(written(dir), isTrue, reason: 'it was the old patch that wrote');
    expect(cuesIn(crashedDir).readAsStringSync(), 'its own');

    // The recovery itself went through.
    expect(
      app.project.registry.entityAt(EntityAddress.parse('code.recovered')),
      isNotNull,
    );
    expect(
      app.gateway.fileFolder,
      p.join(crashedDir, 'files'),
      reason: 'the patches of the opened project write there',
    );
    expect(app.gateway.patcherFor(app.inst), isNull, reason: 'it is closed');
    expect(await RealJournalStore(Directory(crashedDir)).hasJournal(), isFalse);
  });
}
