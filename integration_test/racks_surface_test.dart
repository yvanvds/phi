import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phi/app.dart';
import 'package:phi/design/widgets/select/phi_select.dart';
import 'package:phi/domain/fx/fx_definition.dart';
import 'package:phi/domain/fx/fx_kind.dart';
import 'package:phi/domain/mix/mix_strip.dart';
import 'package:phi/domain/project/app_settings/app_settings_controller.dart';
import 'package:phi/domain/project/entity_address.dart';
import 'package:phi/domain/project/lifecycle/project_controller.dart';
import 'package:phi/domain/project/project_registry.dart';
import 'package:phi/domain/project/registry_seed.dart';
import 'package:phi/domain/project/store/registry_codecs.dart';
import 'package:phi/domain/session/session_state.dart';
import 'package:phi/domain/voice/voice_definition.dart';
import 'package:phi/engine/engine.dart';
import 'package:phi/shell/left_rail/rail_button.dart';
import 'package:phi/shell/left_rail/surface_id.dart';
import 'package:phi/shell/project/project_menu.dart';
import 'package:phi/surfaces/mix/mix_surface.dart';
import 'package:phi/surfaces/racks/definition_editor_pane.dart';
import 'package:phi/surfaces/racks/definitions_panel.dart';
import 'package:phi/surfaces/racks/voices_pane.dart';

import '../test/domain/project/test_doubles/fake_app_settings_store.dart';
import '../test/domain/project/test_doubles/fake_journal_store.dart';
import '../test/domain/project/test_doubles/fake_project_directory_picker.dart';
import '../test/domain/project/test_doubles/fake_project_store.dart';
import '../test/engine/test_doubles/fake_fx_gateway.dart';
import '../test/engine/test_doubles/fake_midi_gateway.dart';
import '../test/engine/test_doubles/fake_synth_gateway.dart';
import '../test/engine/test_doubles/fake_yse_gateway.dart';

/// End-to-end proof of the **Racks surface shell** (issue #209) driven through
/// the real [PhiApp]: a fresh project seeds `synth.sine` and `voice.default` (→
/// `synth.sine` → `mix.master`), so opening the Racks rail entry shows the
/// definitions tree, the voices pane, and — on selection / add — the center
/// editor pane routing. Renaming what a strip or a voice uses keeps it in use, live
/// and after a reload (issue #743). Real navigation, real fonts, real three-pane layout,
/// against in-memory fakes.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Finder railFor(SurfaceId id) =>
      find.byWidgetPredicate((w) => w is RailButton && w.label == id.label);

  final synthSine = EntityAddress.parse('synth.sine');
  final voiceDefault = EntityAddress.parse('voice.default');

  testWidgets('racks surface: rail, three panes, definitions tree, routing', (
    tester,
  ) async {
    final engine = PhiEngine(
      FakeYseGateway(),
      midiGateway: FakeMidiGateway(),
      telemetryInterval: const Duration(milliseconds: 20),
    );
    final session = SessionState();
    final appSettings = AppSettingsController(FakeAppSettingsStore());
    final controller = ProjectController(
      session: session,
      settings: appSettings,
      storeFactory: (_) => FakeProjectStore(codecs: defaultEntityCodecs()),
      journalStoreFactory: (_) => FakeJournalStore(),
      seedRegistry: seedDefaultProject,
      autosaveIntervalOverride: const Duration(hours: 1),
    );

    await tester.pumpWidget(
      PhiApp(
        engine: engine,
        session: session,
        projectController: controller,
        directoryPicker: FakeProjectDirectoryPicker(),
        autoStartProject: true,
      ),
    );
    await tester.pumpAndSettle();

    // The rail carries a Racks entry; open it.
    expect(railFor(SurfaceId.racks), findsOneWidget);
    await tester.tap(railFor(SurfaceId.racks));
    await tester.pumpAndSettle();

    // Left pane: the seeded synth definition renders in the SYNTHS tree.
    expect(find.text('SYNTHS'), findsOneWidget);
    expect(find.text('EFFECTS'), findsOneWidget);
    expect(find.byKey(DefinitionsPanel.rowKey(synthSine)), findsOneWidget);

    // Right pane: the seeded voice renders as an editable card binding
    // sine → master through its synth + bus pickers (issue #211).
    expect(find.text('VOICES'), findsOneWidget);
    expect(find.byKey(VoicesPane.rowKey(voiceDefault)), findsOneWidget);
    expect(find.byKey(VoicesPane.synthKey(voiceDefault)), findsOneWidget);
    expect(find.byKey(VoicesPane.busKey(voiceDefault)), findsOneWidget);

    // Center pane starts empty until a definition is selected.
    expect(find.byKey(DefinitionEditorPane.emptyKey), findsOneWidget);

    // Selecting the seeded synth routes the editor pane.
    await tester.tap(find.byKey(DefinitionsPanel.rowKey(synthSine)));
    await tester.pumpAndSettle();
    expect(find.byKey(DefinitionEditorPane.titleKey), findsOneWidget);
    expect(find.text('synth · sine'), findsOneWidget);

    // Adding a VA synth through the header + menu lands it in the registry and
    // routes the editor to it.
    await tester.tap(find.byKey(DefinitionsPanel.synthAddKey));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(DefinitionsPanel.addItemKey('synth', 'va')));
    await tester.pumpAndSettle();
    final synthVa = EntityAddress.parse('synth.va');
    expect(controller.registry.contains(synthVa), isTrue);
    expect(find.text('synth · va'), findsOneWidget);

    await engine.dispose();
    controller.dispose();
    appSettings.dispose();
    session.dispose();
  });

  testWidgets('a renamed effect, synth or bus stays in use, also after a '
      'reload (#743)', (tester) async {
    tester.view.physicalSize = const Size(1600, 1100);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final crush = EntityAddress.parse('fx.crush');
    final squash = EntityAddress.parse('fx.squash');
    final synthPure = EntityAddress.parse('synth.pure');
    final perc = EntityAddress.parse('mix.perc');
    final store = FakeProjectStore(codecs: defaultEntityCodecs());
    final journal = FakeJournalStore();
    final settings = FakeAppSettingsStore();

    /// The default project, with an effect on a strip that the voice plays into.
    void seed(ProjectRegistry registry) {
      seedDefaultProject(registry);
      final drums = EntityAddress.parse('mix.drums');
      registry
        ..createEntity(crush, payload: const FxDefinition(kind: FxKind.phaser))
        ..createEntity(drums, payload: MixStrip(voice: 1, inserts: [crush]))
        ..updateEntityPayload(
          voiceDefault,
          VoiceDefinition.internal(synth: synthSine, output: drums),
        );
    }

    Future<
      ({
        PhiEngine engine,
        FakeFxGateway fxs,
        ProjectController controller,
        Future<void> Function() close,
      })
    >
    launch(String name) async {
      final yse = FakeYseGateway();
      final midi = FakeMidiGateway();
      final fxs = FakeFxGateway();
      final engine = PhiEngine(
        yse,
        midiGateway: midi,
        synthGateway: FakeSynthGateway(),
        fxGateway: fxs,
        telemetryInterval: const Duration(milliseconds: 20),
      );
      final session = SessionState();
      final appSettings = AppSettingsController(settings);
      final controller = ProjectController(
        session: session,
        settings: appSettings,
        storeFactory: (_) => store,
        journalStoreFactory: (_) => journal,
        seedRegistry: seed,
        autosaveIntervalOverride: const Duration(hours: 1),
      );
      await tester.pumpWidget(
        PhiApp(
          key: ValueKey(name),
          engine: engine,
          session: session,
          projectController: controller,
          directoryPicker: FakeProjectDirectoryPicker(
            newLocationPath: '/projects/renames.phi',
          ),
          autoStartProject: true,
        ),
      );
      await tester.pumpAndSettle();
      return (
        engine: engine,
        fxs: fxs,
        controller: controller,
        close: () async {
          await engine.dispose();
          await midi.dispose();
          await yse.dispose();
          controller.dispose();
          appSettings.dispose();
          session.dispose();
        },
      );
    }

    Future<void> show(SurfaceId surface) async {
      await tester.tap(railFor(surface));
      await tester.pumpAndSettle();
    }

    Future<void> renameInRacks(EntityAddress address, String name) async {
      await tester.tap(find.byKey(DefinitionsPanel.menuKey(address)));
      await tester.pumpAndSettle();
      await tester.tap(find.text('rename…'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, name);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
    }

    /// Expects the strip and the voice to use everything under its new name.
    Future<void> expectInUse(PhiEngine engine, FakeFxGateway fxs) async {
      final strip = engine.channels.value.single;
      expect(engine.channelInserts(strip), [squash]);
      final chain = fxs.chains.lastWhere((chain) => !chain.isDisposed);
      expect(chain.busChannelId, strip.id);
      expect(chain.walkFromHead().single.kind, FxKind.phaser);
      expect(engine.midi.synthForVoice(null)?.boundBus, strip.id);

      await show(SurfaceId.mix);
      expect(find.byKey(MixSurface.insertRowKey('perc', 'squash')), findsOne);
      await show(SurfaceId.racks);
      for (final (key, value) in [
        (VoicesPane.synthKey(voiceDefault), synthPure),
        (VoicesPane.busKey(voiceDefault), perc),
      ]) {
        final picker = tester.widget<PhiSelect<EntityAddress>>(find.byKey(key));
        expect(picker.value, value);
      }
    }

    final first = await launch('launch-1');
    await show(SurfaceId.racks);
    final synth = first.engine.midi.synthForVoice(null);
    expect(synth, isNotNull);
    await renameInRacks(crush, 'squash');
    await renameInRacks(synthSine, 'pure');
    expect(first.engine.midi.synthForVoice(null), same(synth));
    expect(first.fxs.handles, hasLength(1));

    await show(SurfaceId.mix);
    await tester.tap(find.text('drums'));
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'perc');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    await expectInUse(first.engine, first.fxs);

    await tester.tap(
      find.descendant(
        of: find.byType(ProjectMenu),
        matching: find.text('untitled'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(first.controller.isDirty.value, isFalse);

    final second = await launch('launch-2');
    await first.close();
    await expectInUse(second.engine, second.fxs);
    await second.close();
  });
}
