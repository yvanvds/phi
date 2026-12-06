import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:phi/app.dart';
import 'package:phi/domain/project/app_settings/app_settings_controller.dart';
import 'package:phi/domain/project/entity_address.dart';
import 'package:phi/domain/project/lifecycle/project_controller.dart';
import 'package:phi/domain/project/registry_kinds.dart';
import 'package:phi/domain/project/registry_seed.dart';
import 'package:phi/domain/project/store/real_journal_store.dart';
import 'package:phi/domain/project/store/real_project_store.dart';
import 'package:phi/domain/project/store/registry_codecs.dart';
import 'package:phi/domain/session/session_state.dart';
import 'package:phi/domain/synth/sampler_synth.dart';
import 'package:phi/domain/voice/voice_definition.dart';
import 'package:phi/engine/bridge/real_materialised_synth.dart';
import 'package:phi/engine/bridge/real_synth_gateway.dart';
import 'package:phi/engine/engine.dart';
import 'package:phi/shell/project/project_menu.dart';
import 'package:yse/yse.dart';

import '../test/domain/project/test_doubles/fake_app_settings_store.dart';
import '../test/domain/project/test_doubles/fake_project_directory_picker.dart';
import '../test/engine/test_doubles/fake_fx_gateway.dart';
import '../test/engine/test_doubles/fake_midi_gateway.dart';
import '../test/engine/test_doubles/fake_yse_gateway.dart';
import '../test/engine/test_support/pin_engine_log_file.dart';
import '../test/engine/test_support/sine_wav.dart';

/// End-to-end proof that a voice's synth assets load from the project folder,
/// not the working directory (issue #576), through the real [PhiApp] with a
/// real `.phi` folder on disk and the real synth engine ([RealSynthGateway] on
/// an offline libyse session).
///
/// Launch 1 starts from one working directory and saves a new project through
/// the project menu; a sampler voice playing `assets/keys.sfz` (an SFZ over
/// `assets/tone.wav`, imported into the project) joins it and is saved too.
/// Launch 2 starts from another working directory and reopens the project from
/// the recents: the voice's instrument loads from `<project>.phi/assets/`.
///
/// A sampler that found its instrument clones its voices; one that did not
/// stays voiceless (silent), which is what an installed Phi did before #576.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a voice loads its SFZ from the project folder after a restart '
      'elsewhere', (tester) async {
    final temp = Directory.systemTemp.createTempSync('phi_576_it_');
    final oldDir = Directory.current;
    final dir = p.join(temp.path, 'keys.phi');
    final work1 = Directory(p.join(temp.path, 'work1'))..createSync();
    final work2 = Directory(p.join(temp.path, 'work2'))..createSync();
    addTearDown(() {
      Directory.current = oldDir;
      temp.deleteSync(recursive: true);
    });
    final settings = FakeAppSettingsStore();
    await tester.binding.setSurfaceSize(const Size(1600, 1100));

    final keysSynth = EntityAddress(
      kind: RegistryKinds.synth,
      segments: const ['keys'],
    );
    final keysVoice = EntityAddress(
      kind: RegistryKinds.voice,
      segments: const ['keys'],
    );
    const voiceCount = 2;

    // Waits, rendering the offline session, until [done] holds: the engine
    // clones a pool's voices off the test's thread once its sound starts.
    // [what] is built when the wait gives up, so it reports the final state.
    Future<void> waitFor(
      bool Function() done, {
      required String Function() what,
    }) async {
      for (var i = 0; i < 500 && !done(); i++) {
        System.instance
          ..renderOffline(2)
          ..update();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 2)),
        );
        await tester.pump();
      }
      expect(done(), isTrue, reason: what());
    }

    Future<({PhiEngine engine, ProjectController project})> launch(
      String key,
    ) async {
      final engine = PhiEngine(
        FakeYseGateway(),
        synthGateway: RealSynthGateway(),
        // The rack materialiser runs only with both rack gateways.
        fxGateway: FakeFxGateway(),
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
      return (engine: engine, project: project);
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

    /// The voice count of [voice]'s live engine synth, or -1 before the
    /// engine has materialised it.
    int voicesOf(PhiEngine engine, String voice) {
      final synth = engine.midi.synthForVoice(voice);
      return synth is RealMaterialisedSynth ? synth.synth.voiceCount : -1;
    }

    int keysVoices(PhiEngine engine) => voicesOf(engine, keysVoice.format());

    // The engine log of the current session, for a failure message.
    final logged = <String>[];

    /// What a failed keys-voice wait saw, at the moment it gave up.
    String keysState(PhiEngine engine, ProjectController project) {
      final payload = project.registry.entityAt(keysSynth)?.payload;
      final sfz = File(p.join(dir, 'assets', 'keys.sfz'));
      return 'keys voice: ${keysVoices(engine)} voices (-1: not '
          'materialised), default voice: '
          '${voicesOf(engine, 'voice.default')}, synth.keys: $payload, '
          '${sfz.path} exists: ${sfz.existsSync()}, '
          'working directory: ${Directory.current.path}, '
          'engine log: $logged';
    }

    // ── Launch 1, started from work1 ─────────────────────────────────────────
    // Before the first working-directory change: libYSE would otherwise open
    // its log file in work1 and hold it open past System.close() (#592).
    pinEngineLogFile();
    Directory.current = work1;
    System.instance
      ..requestedSampleRate = 48000
      ..initOffline();
    var logSub = Log.instance.messages.listen(logged.add);

    final one = await launch('launch-1');
    await tester.pumpAndSettle();
    await saveFromMenu(one.project);
    // A save to a new folder moves `location` first and writes the folder
    // after, so `location` alone does not mean the folder exists yet (#617).
    // Recording the folder in the recents is the save's last step.
    await waitFor(
      () =>
          one.project.location.value == dir &&
          one.project.recentProjects.value.contains(dir),
      what: () =>
          'saved to $dir (location: ${one.project.location.value}, '
          'recents: ${one.project.recentProjects.value})',
    );

    // The instrument the Racks sampler editor would import into assets/.
    final assets = Directory(p.join(dir, 'assets'))..createSync();
    File(p.join(assets.path, 'tone.wav'))
        .writeAsBytesSync(sineWav(seconds: 1, sampleRate: 48000));
    File(p.join(assets.path, 'keys.sfz'))
        .writeAsStringSync('<region> sample=tone.wav pitch_keycenter=60\n');

    final registry = one.project.registry;
    registry.createEntity(
      keysSynth,
      payload: const SamplerSynth(
        sfzAsset: 'assets/keys.sfz',
        voiceCount: voiceCount,
      ).toJson(),
    );
    registry.createEntity(
      keysVoice,
      payload: VoiceDefinition.internal(
        synth: keysSynth,
        output: EntityAddress(
          kind: RegistryKinds.mix,
          segments: const ['master'],
        ),
      ).toJson(),
    );
    await waitFor(
      () => keysVoices(one.engine) == voiceCount,
      what: () =>
          'the keys voice loads its instrument in launch 1: '
          '${keysState(one.engine, one.project)}',
    );
    one.project.markDirty();
    await saveFromMenu(one.project);
    await waitFor(() => !one.project.isDirty.value, what: () => 'saved again');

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
    await waitFor(
      () => keysVoices(two.engine) == voiceCount,
      what: () =>
          'the keys voice loads assets/keys.sfz from $dir, not from '
          '${work2.path}: ${keysState(two.engine, two.project)}',
    );
    expect(
      File(p.join(work2.path, 'assets', 'keys.sfz')).existsSync(),
      isFalse,
    );

    await tester.pumpWidget(const SizedBox());
    await two.engine.dispose();
  });
}
