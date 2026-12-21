import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:phi/app.dart';
import 'package:phi/design/widgets/transport_button/transport_button.dart';
import 'package:phi/domain/project/app_settings/app_settings_controller.dart';
import 'package:phi/domain/project/lifecycle/project_controller.dart';
import 'package:phi/domain/project/registry_seed.dart';
import 'package:phi/domain/project/store/registry_codecs.dart';
import 'package:phi/domain/session/session_state.dart';
import 'package:phi/domain/tracks/edit/slot_location.dart';
import 'package:phi/domain/tracks/track_seed.dart';
import 'package:phi/engine/engine.dart';
import 'package:phi/shell/top_toolbar/top_toolbar.dart';

import '../test/domain/project/test_doubles/fake_app_settings_store.dart';
import '../test/domain/project/test_doubles/fake_journal_store.dart';
import '../test/domain/project/test_doubles/fake_project_directory_picker.dart';
import '../test/domain/project/test_doubles/fake_project_store.dart';
import '../test/engine/test_doubles/fake_midi_gateway.dart';
import '../test/engine/test_doubles/fake_patcher_gateway.dart';
import '../test/engine/test_doubles/fake_synth_gateway.dart';
import '../test/engine/test_doubles/fake_yse_gateway.dart';

/// A track that plays, in the real app (issue #687): the toolbar shows it, Stop
/// ends it, Play brings it back, and F12 silences it. Storage and audio are
/// in-memory fakes. The slot is launched through the engine; `tracks_slots_test`
/// does it on the Tracks surface.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('the toolbar and panic drive a playing track', (tester) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final yse = FakeYseGateway();
    final midi = FakeMidiGateway();
    final patcher = FakePatcherGateway();
    final engine = PhiEngine(
      yse,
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
          newLocationPath: '/projects/playback.phi',
        ),
        autoStartProject: true,
      ),
    );
    await tester.pumpAndSettle();

    final players = engine.tracks.players;
    final player = players.at(leadTrackAddress)!;
    final slot = player.track.slots.nonNulls.first;

    bool playIsLit() =>
        tester.widget<TransportButton>(find.byKey(TopToolbar.playKey)).isActive;

    /// Lets a beat go by on the published clock.
    Future<void> aBeatLater() async {
      patcher.clockNamed(player.track.domain.format())!.beatPosition += 1;
      await tester.pump(const Duration(milliseconds: 100));
    }

    Future<void> expectPlaying() async {
      await aBeatLater();
      expect(player.playing?.id, slot.id);
      expect(playIsLit(), isTrue);
    }

    Future<void> expectSilent() async {
      await tester.pumpAndSettle();
      expect(player.playing, isNull);
      expect(
        midi.transports.where((transport) => transport.isPlaying),
        isEmpty,
      );
      expect(playIsLit(), isFalse);
    }

    await expectSilent();
    expect(players.launch([SlotLocation(leadTrackAddress, slot.id)]), isEmpty);
    await expectPlaying();
    expect(session.isPlaying, isFalse);

    await tester.tap(find.byKey(TopToolbar.stopKey));
    await expectSilent();

    await tester.tap(find.byKey(TopToolbar.playKey));
    await expectPlaying();

    await tester.sendKeyEvent(LogicalKeyboardKey.f12);
    await expectSilent();

    await tester.tap(find.byKey(TopToolbar.playKey));
    await expectPlaying();

    await tester.tap(find.byKey(TopToolbar.stopKey));
    await expectSilent();

    await engine.dispose();
    await midi.dispose();
    await yse.dispose();
    project.dispose();
    settings.dispose();
    session.dispose();
  });
}
