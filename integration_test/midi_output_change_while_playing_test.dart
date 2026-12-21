import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phi/app.dart';
import 'package:phi/design/widgets/select/phi_select.dart';
import 'package:phi/domain/project/app_settings/app_settings_controller.dart';
import 'package:phi/domain/project/lifecycle/project_controller.dart';
import 'package:phi/domain/project/registry_seed.dart';
import 'package:phi/domain/project/store/registry_codecs.dart';
import 'package:phi/domain/session/session_state.dart';
import 'package:phi/domain/tracks/devices/instrument_device.dart';
import 'package:phi/domain/tracks/edit/slot_location.dart';
import 'package:phi/domain/tracks/track_seed.dart';
import 'package:phi/engine/engine.dart';
import 'package:phi/shell/settings/settings_dialog.dart';

import '../test/domain/project/test_doubles/fake_app_settings_store.dart';
import '../test/domain/project/test_doubles/fake_journal_store.dart';
import '../test/domain/project/test_doubles/fake_project_directory_picker.dart';
import '../test/domain/project/test_doubles/fake_project_store.dart';
import '../test/engine/test_doubles/fake_midi_gateway.dart';
import '../test/engine/test_doubles/fake_patcher_gateway.dart';
import '../test/engine/test_doubles/fake_synth_gateway.dart';
import '../test/engine/test_doubles/fake_yse_gateway.dart';

/// Picking another MIDI output in Settings while a track plays on it, in the
/// real app (issue #715). Storage, audio and MIDI are in-memory fakes.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a playing track moves to the port picked in Settings', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final yse = FakeYseGateway();
    final midi = FakeMidiGateway()..deviceNames = const ['Port A', 'Port B'];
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
          newLocationPath: '/projects/output.phi',
        ),
        autoStartProject: true,
      ),
    );
    await tester.pumpAndSettle();

    final players = engine.tracks.players;
    final player = players.at(leadTrackAddress)!;
    project.registry.updateEntityPayload(
      leadTrackAddress,
      player.track.copyWith(instrument: InstrumentDevice.external(channel: 1)),
    );
    await tester.pumpAndSettle();
    final slot = player.track.slots.nonNulls.first;
    expect(players.launch([SlotLocation(leadTrackAddress, slot.id)]), isEmpty);
    patcher.clockNamed(player.track.domain.format())!.beatPosition += 1;
    await tester.pump(const Duration(milliseconds: 100));
    expect(player.playing?.id, slot.id);
    expect(midi.openPort, 0);

    await tester.tap(find.byIcon(Icons.expand_more));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Settings…'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(SettingsDialog),
        matching: find.text('MIDI'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byType(PhiSelect<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Port B').last);
    await tester.pumpAndSettle();

    expect(midi.openPort, 1);
    expect(player.playing?.id, slot.id);
    final transport = midi.transports.singleWhere((t) => t.isPlaying);
    expect(transport.midiOutConnected, isTrue);
    expect(
      transport.calls,
      containsAllInOrder(['disconnectMidiOut', 'connectMidiOut']),
    );

    await engine.dispose();
    await midi.dispose();
    await yse.dispose();
    project.dispose();
    settings.dispose();
    session.dispose();
  });
}
