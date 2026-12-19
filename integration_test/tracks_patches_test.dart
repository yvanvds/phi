import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phi/app.dart';
import 'package:phi/domain/patcher/patch_payload.dart';
import 'package:phi/domain/project/app_settings/app_settings_controller.dart';
import 'package:phi/domain/project/entity_address.dart';
import 'package:phi/domain/project/lifecycle/project_controller.dart';
import 'package:phi/domain/project/registry_seed.dart';
import 'package:phi/domain/project/store/registry_codecs.dart';
import 'package:phi/domain/session/session_state.dart';
import 'package:phi/domain/tracks/devices/device_section.dart';
import 'package:phi/domain/tracks/return_track.dart';
import 'package:phi/domain/tracks/track_tree.dart';
import 'package:phi/engine/engine.dart';
import 'package:phi/shell/project/project_menu.dart';
import 'package:phi/surfaces/patcher/patcher_surface.dart';
import 'package:phi/surfaces/patcher/placement/patch_placement_bar.dart';
import 'package:phi/surfaces/tracks/devices/device_add_button.dart';
import 'package:phi/surfaces/tracks/devices/device_card.dart';
import 'package:phi/surfaces/tracks/devices/patch_effect_parameters.dart';
import 'package:phi/surfaces/tracks/track_column.dart';
import 'package:phi/surfaces/tracks/track_column_header.dart';
import 'package:phi/surfaces/tracks/tracks_surface.dart';

import '../test/domain/project/test_doubles/fake_app_settings_store.dart';
import '../test/domain/project/test_doubles/fake_journal_store.dart';
import '../test/domain/project/test_doubles/fake_project_directory_picker.dart';
import '../test/domain/project/test_doubles/fake_project_store.dart';
import '../test/engine/test_doubles/fake_fx_gateway.dart';
import '../test/engine/test_doubles/fake_midi_gateway.dart';
import '../test/engine/test_doubles/fake_patcher_gateway.dart';
import '../test/engine/test_doubles/fake_synth_gateway.dart';
import '../test/engine/test_doubles/fake_yse_gateway.dart';

/// Patches on tracks in the real app (issue #694): `swirl` becomes an effect on
/// a return, moves to the starter track after the warning and opens in the
/// Patcher. There `drone` is put on the same track as a source and started. A
/// second launch finds both. Storage and audio are in-memory fakes.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  final lead = EntityAddress.parse('track.lead');
  final verb = EntityAddress.parse('track.verb');
  final swirl = EntityAddress.parse('patch.swirl');
  final drone = EntityAddress.parse('patch.drone');

  testWidgets('a patch effect and a patch source survive a save and a reopen', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final store = FakeProjectStore(codecs: defaultEntityCodecs());
    final journal = FakeJournalStore();
    final settings = FakeAppSettingsStore();

    Future<
      ({
        PhiEngine engine,
        FakePatcherGateway patchers,
        FakeFxGateway effects,
        ProjectController project,
        Future<void> Function() close,
      })
    >
    launch(String key) async {
      final gateway = FakeYseGateway();
      final midi = FakeMidiGateway();
      final patchers = FakePatcherGateway();
      final effects = FakeFxGateway();
      final engine = PhiEngine(
        gateway,
        patcherGateway: patchers,
        midiGateway: midi,
        synthGateway: FakeSynthGateway(),
        fxGateway: effects,
        telemetryInterval: const Duration(milliseconds: 20),
      );
      final session = SessionState();
      final appSettings = AppSettingsController(settings);
      final project = ProjectController(
        session: session,
        settings: appSettings,
        storeFactory: (_) => store,
        journalStoreFactory: (_) => journal,
        seedRegistry: (registry) {
          seedDefaultProject(registry);
          registry
            ..createEntity(verb, payload: ReturnTrack())
            ..createEntity(swirl, payload: PatchPayload.empty.toJson())
            ..createEntity(drone, payload: PatchPayload.empty.toJson());
        },
        autosaveIntervalOverride: const Duration(hours: 1),
      );
      await tester.pumpWidget(
        PhiApp(
          key: ValueKey(key),
          engine: engine,
          session: session,
          projectController: project,
          directoryPicker: FakeProjectDirectoryPicker(
            newLocationPath: '/projects/track_patches.phi',
          ),
          autoStartProject: true,
        ),
      );
      await tester.pumpAndSettle();
      return (
        engine: engine,
        patchers: patchers,
        effects: effects,
        project: project,
        close: () async {
          await engine.dispose();
          await gateway.dispose();
          await midi.dispose();
          project.dispose();
          appSettings.dispose();
          session.dispose();
        },
      );
    }

    Future<void> showTracks() async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.digit8);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(find.byType(TracksSurface), findsOneWidget);
    }

    Future<void> select(EntityAddress track) async {
      await tester.tap(
        find.descendant(
          of: find.byKey(TrackColumn.keyFor(track)),
          matching: find.byKey(TrackColumnHeader.backgroundKey),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> addEffect(String label) async {
      final button = find.byKey(DeviceAddButton.keyFor(DeviceSection.effects));
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pumpAndSettle();
      final item = find.widgetWithText(InkWell, label).last;
      await tester.ensureVisible(item);
      await tester.pumpAndSettle();
      await tester.tap(item);
      await tester.pumpAndSettle();
    }

    // --- Launch 1 ------------------------------------------------------------
    final first = await launch('launch-1');
    List<EntityAddress?> patchesOn(
      ProjectController project,
      EntityAddress track,
    ) => [
      for (final effect in TrackTree(
        project.registry,
      ).payloadAt(track)!.effects)
        effect.fx.patch,
    ];

    await showTracks();
    await select(verb);
    await addEffect('swirl');
    expect(patchesOn(first.project, verb), [swirl]);

    await select(lead);
    await addEffect('swirl · on verb');
    expect(find.textContaining('swirl is an effect on verb'), findsOneWidget);
    await tester.tap(find.text('move'));
    await tester.pumpAndSettle();
    expect(patchesOn(first.project, verb), isEmpty);
    expect(patchesOn(first.project, lead), [swirl]);

    final open = find.byKey(PatchEffectParameters.openKey);
    await tester.ensureVisible(open);
    await tester.pumpAndSettle();
    await tester.tap(open);
    await tester.pumpAndSettle();
    expect(find.byType(PatcherSurface), findsOneWidget);
    expect(first.engine.patchLibrary.openAddress, swirl);

    first.engine.patchLibrary.open(drone);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(PatchPlacementBar.placeSelectKey));
    await tester.pumpAndSettle();
    await tester.tap(find.text('lead').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(PatchPlacementBar.startStopKey));
    await tester.pumpAndSettle();
    expect(first.engine.patches.placementOf(drone), lead);
    expect(
      first
          .patchers
          .instances[first.engine.patches.instanceIdOf(drone)]!
          .mountedBus,
      first.engine.tracks.channelIdAt(lead),
    );

    await tester.tap(
      find.descendant(
        of: find.byType(ProjectMenu),
        matching: find.text('untitled'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(first.project.isDirty.value, isFalse);

    // --- Launch 2 ------------------------------------------------------------
    final second = await launch('launch-2');
    await first.close();
    expect(patchesOn(second.project, lead), [swirl]);
    expect(
      [
        for (final chain in second.effects.chains)
          if (chain.attached)
            for (final effect in chain.walkFromHead())
              (chain.busChannelId, effect.patchInstanceId),
      ],
      [
        (
          second.engine.tracks.channelIdAt(lead),
          second.engine.patches.instanceIdOf(swirl),
        ),
      ],
    );

    expect(second.engine.patches.placementOf(drone), lead);
    expect(second.engine.patches.isRunning(drone), isFalse);
    expect(second.engine.patchLibrary.start(drone), isTrue);
    expect(
      second
          .patchers
          .instances[second.engine.patches.instanceIdOf(drone)]!
          .mountedBus,
      second.engine.tracks.channelIdAt(lead),
    );

    await showTracks();
    await select(lead);
    expect(find.byKey(DeviceCard.keyFor('swirl')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await second.close();
  });
}
