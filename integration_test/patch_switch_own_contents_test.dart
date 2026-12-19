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
import 'package:yse/dsp.dart' show SampleBuffer;
import 'package:yse/yse.dart';

import '../test/domain/project/test_doubles/fake_app_settings_store.dart';
import '../test/domain/project/test_doubles/fake_project_directory_picker.dart';
import '../test/engine/test_doubles/fake_midi_gateway.dart';
import '../test/engine/test_doubles/fake_yse_gateway.dart';
import '../test/engine/test_support/background_renderer.dart';
import '../test/engine/test_support/pin_engine_log_file.dart';
import '../test/engine/test_support/wall_clock_wait.dart';

/// End-to-end proof that a project opened while the patch of the previous one
/// still sounds shows its own saved contents (issue #675), through the real
/// [PhiApp] with two real `.phi` folders and the real patcher engine, rendered
/// from an isolate of its own like a live device.
///
/// Both projects hold a `patch.main` with a `.coll cues` and a `~buffer
/// drums`. Saving the second one afterwards must not write the first one's
/// cues into it either.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late Directory temp;
  late Directory oldDir;
  late BackgroundRenderer renderer;

  setUp(() async {
    temp = Directory.systemTemp.createTempSync('phi_675_it_');
    oldDir = Directory.current;
    // Before the working directory changes: libYSE would otherwise open its
    // log file in there and keep it open (#592).
    pinEngineLogFile();
    Directory.current = Directory(p.join(temp.path, 'work'))..createSync();
    System.instance
      ..requestedSampleRate = 48000
      ..initOffline();
    renderer = await BackgroundRenderer.start();
  });

  tearDown(() async {
    await renderer.stop();
    System.instance.close();
    Directory.current = oldDir;
    temp.deleteSync(recursive: true);
  });

  testWidgets('a project opened while the last one sounds keeps its own cues', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1600, 1100));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final gateway = RealPatcherGateway(
      audioPeriod: () => BackgroundRenderer.period,
    );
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
        directoryPicker: FakeProjectDirectoryPicker(),
        autoStartProject: true,
      ),
    );
    await tester.pumpAndSettle();

    int openPatch() => engine.patchLibrary.openEditor!.instanceId;

    String cues() {
      final inst = openPatch();
      final coll = gateway
          .enumerate(inst)
          .objects
          .singleWhere((o) => o.type == Obj.gColl);
      return '${gateway.objectState(inst, coll.handleId)}';
    }

    /// Puts [entry] and an empty `~buffer drums` in the open patch and saves
    /// the project as [dir].
    Future<void> build(String dir, String entry) async {
      final inst = openPatch();
      final coll = gateway.createObject(inst, Obj.gColl, args: 'cues');
      gateway
        ..sendList(inst, coll, 0, entry)
        ..createObject(inst, Obj.dBuffer, args: 'drums');
      await project.saveAs(dir);
      await tester.pumpAndSettle();
    }

    final first = p.join(temp.path, 'first.phi');
    final second = p.join(temp.path, 'second.phi');
    await build(second, '7 70 71');
    project.newProject();
    await tester.pumpAndSettle();
    await build(first, '2 62 65 69');

    // The first project plays, and has recorded something.
    final playing = openPatch();
    SampleBuffer.find('drums')!
      ..resize(1000)
      ..dispose();
    gateway.mountAsSource(playing);
    await waitUntilAsync(
      () => gateway.isSourceReady(playing),
      step: () async {
        System.instance.update();
        await tester.pump();
      },
    );
    expect(gateway.isSourceReady(playing), isTrue, reason: 'it plays');

    await project.open(second);
    await tester.pumpAndSettle();

    expect(openPatch(), isNot(playing));
    expect(cues(), contains('70 71'));
    expect(cues(), isNot(contains('62 65 69')));
    final drums = SampleBuffer.find('drums')!;
    expect(drums.frames, 0, reason: 'the recording was the first project\'s');
    drums.dispose();

    // And a save writes back what was there.
    await project.save();
    await project.open(first);
    await tester.pumpAndSettle();
    expect(cues(), contains('62 65 69'));
    await project.open(second);
    await tester.pumpAndSettle();
    expect(cues(), contains('70 71'));
    expect(tester.takeException(), isNull);
  });
}
