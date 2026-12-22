import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:phi/app.dart';
import 'package:phi/design/widgets/transport_button/transport_button.dart';
import 'package:phi/domain/project/app_settings/app_settings_controller.dart';
import 'package:phi/domain/project/entity_address.dart';
import 'package:phi/domain/project/lifecycle/project_controller.dart';
import 'package:phi/domain/project/registry_seed.dart';
import 'package:phi/domain/project/store/registry_codecs.dart';
import 'package:phi/domain/session/session_state.dart';
import 'package:phi/domain/tracks/track_seed.dart';
import 'package:phi/engine/bridge/real_yse_gateway.dart';
import 'package:phi/engine/engine.dart';
import 'package:phi/shell/top_toolbar/top_toolbar.dart';
import 'package:yse/yse.dart' as yse;

import '../test/domain/project/test_doubles/fake_app_settings_store.dart';
import '../test/domain/project/test_doubles/fake_journal_store.dart';
import '../test/domain/project/test_doubles/fake_project_directory_picker.dart';
import '../test/domain/project/test_doubles/fake_project_store.dart';
import '../test/engine/test_doubles/fake_midi_gateway.dart';
import '../test/engine/test_doubles/fake_patcher_gateway.dart';
import '../test/engine/test_doubles/fake_synth_gateway.dart';
import '../test/engine/test_support/midi_machine_lock.dart';

/// Live code plays a clip on a track, changes its volume and stops it, in the
/// real app over the real message bus (issue #696).
///
/// The bundled engine has no Python (#718). So this publishes what the `phi`
/// library sends; `python/tests/test_track.py` checks that it sends exactly
/// this. MIDI, synths and clocks are fakes, storage is in memory.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('code plays a clip that is in no slot, and stops it', (
    tester,
  ) async {
    // A RealYseGateway session opens every MIDI input the machine lists (#645).
    await MidiMachineLock.acquire();
    addTearDown(MidiMachineLock.release);
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final midi = FakeMidiGateway();
    final patcher = FakePatcherGateway();
    final engine = PhiEngine(
      RealYseGateway(),
      midiGateway: midi,
      synthGateway: FakeSynthGateway(),
      patcherGateway: patcher,
      telemetryInterval: const Duration(milliseconds: 20),
    );
    final session = SessionState();
    final settings = AppSettingsController(FakeAppSettingsStore());
    final project = ProjectController(
      session: session,
      settings: settings,
      storeFactory: (_) => FakeProjectStore(codecs: defaultEntityCodecs()),
      journalStoreFactory: (_) => FakeJournalStore(),
      seedRegistry: seedDefaultProject,
      autosaveIntervalOverride: const Duration(hours: 1),
    );
    await tester.pumpWidget(
      PhiApp(
        engine: engine,
        session: session,
        projectController: project,
        directoryPicker: FakeProjectDirectoryPicker(
          newLocationPath: '/projects/live_code.phi',
        ),
        autoStartProject: true,
      ),
    );
    await tester.pumpAndSettle();

    final registry = project.registry;
    final seeded = engine.tracks.players.at(leadTrackAddress)!.track;
    final solo = EntityAddress.parse('track.solo');
    final clip = seeded.slots.nonNulls.first.clip;
    registry.createEntity(solo, payload: seeded.copyWith(slots: []));
    await tester.pumpAndSettle();
    final player = engine.tracks.players.at(solo)!;

    bool playIsLit() =>
        tester.widget<TransportButton>(find.byKey(TopToolbar.playKey)).isActive;

    /// Lets [beats] go by on the published clock.
    Future<void> later(double beats) async {
      await tester.pump(const Duration(milliseconds: 100));
      patcher.clockNamed(player.track.domain.format())!.beatPosition += beats;
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(playIsLit(), isFalse);

    // track.solo.play(clip.<name>, transpose=7)
    yse.Bus.publish(
      'phi.ctl.track.solo.play',
      yse.BusString('$clip transpose=7'),
    );
    await later(1);
    expect(player.playing?.clip, clip);
    expect(player.playing?.transpose, 7);
    expect(player.isInSlot(player.playing!), isFalse);
    expect(playIsLit(), isTrue);

    // track.solo.volume = 0.4
    yse.Bus.publish('channel.track.solo.volume', const yse.BusFloat(0.4));
    await later(0);
    expect(engine.tracks.stripAt(solo)!.volume, closeTo(0.4, 1e-6));

    // track.solo.stop()
    yse.Bus.publish('phi.ctl.track.solo.stop', const yse.BusInt(1));
    await later(1);
    expect(player.playing?.clip, clip, reason: 'until the bar');
    await later(4);
    await tester.pumpAndSettle();
    expect(player.playing, isNull);
    expect(midi.transports.where((t) => t.isPlaying), isEmpty);
    expect(playIsLit(), isFalse);

    await engine.dispose();
    await midi.dispose();
    project.dispose();
    settings.dispose();
    session.dispose();
  });
}
