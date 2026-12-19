import 'dart:io';
import 'dart:ui' show AppExitResponse;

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

/// End-to-end proof that a file a patch was just told to write is not lost
/// when the patch closes straight after (issue #611), through the real
/// [PhiApp] with a real `.phi` folder and the real patcher engine on an
/// offline libyse session.
///
/// The saved project's `.coll` gets a `write`, and in the same turn the
/// performer starts a new project, or closes the app. Both dispose the patch
/// before the engine has asked where the file goes. The file still lands in
/// the project the patch belonged to, and the exit is answered only once it
/// is there, as the process ends right after the answer.
///
/// The `write` goes through the gateway, as a clicked message box sends it.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late Directory temp;
  late Directory oldDir;
  late Directory work;
  late String dir;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('phi_611_it_');
    oldDir = Directory.current;
    work = Directory(p.join(temp.path, 'work'))..createSync();
    dir = p.join(temp.path, 'cues.phi');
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
      storeFactory: (d) => RealProjectStore(
        Directory(d),
        codecs: defaultEntityCodecs(),
        groupPayloadKinds: defaultGroupPayloadKinds(),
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
        directoryPicker: FakeProjectDirectoryPicker(newLocationPath: dir),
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

  bool cuesWritten() => fileHolds(
    File(p.join(dir, 'files', 'cues.txt')),
    (text) => text.contains('2, 62 65 69;'),
  );

  testWidgets('a write sent just before a new project lands in the old one', (
    tester,
  ) async {
    final app = await launch(tester);

    app.gateway.sendMessage(app.inst, app.coll, 0, 'write cues.txt');
    app.project.newProject();
    expect(app.gateway.fileFolder, isNull, reason: 'the new one is unsaved');
    expect(app.gateway.patcherFor(app.inst), isNull, reason: 'it is closed');

    await waitUntilAsync(
      cuesWritten,
      step: tester.pump,
      pause: const Duration(milliseconds: 2),
    );
    expect(cuesWritten(), isTrue);
    expect(File(p.join(work.path, 'cues.txt')).existsSync(), isFalse);
  });

  testWidgets('a write sent just before the app closes is on disk when the '
      'exit is answered', (tester) async {
    final app = await launch(tester);

    app.gateway.sendMessage(app.inst, app.coll, 0, 'write cues.txt');
    final response = await tester.binding.handleRequestAppExit();

    expect(response, AppExitResponse.exit);
    expect(cuesWritten(), isTrue);
    expect(app.engine.isStarted, isFalse);
  });
}
