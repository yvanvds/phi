import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phi/app.dart';
import 'package:phi/domain/patcher/patch_payload.dart';
import 'package:phi/domain/project/app_settings/app_settings_controller.dart';
import 'package:phi/domain/project/entity_address.dart';
import 'package:phi/domain/project/lifecycle/project_controller.dart';
import 'package:phi/domain/project/project_registry.dart';
import 'package:phi/domain/project/registry_seed.dart';
import 'package:phi/domain/project/store/registry_codecs.dart';
import 'package:phi/domain/session/session_state.dart';
import 'package:phi/engine/bridge/real_patcher_gateway.dart';
import 'package:phi/engine/engine.dart';
import 'package:phi/shell/left_rail/rail_button.dart';
import 'package:phi/shell/left_rail/surface_id.dart';
import 'package:phi/shell/project/project_menu.dart';
import 'package:phi/surfaces/patcher/create/patch_inline_object_box.dart';
import 'package:phi/surfaces/patcher/library/patch_entity_strip.dart';
import 'package:phi/surfaces/patcher/patcher_canvas.dart';
import 'package:yse/yse.dart' show Obj, System;

import '../test/domain/project/test_doubles/fake_app_settings_store.dart';
import '../test/domain/project/test_doubles/fake_journal_store.dart';
import '../test/domain/project/test_doubles/fake_project_directory_picker.dart';
import '../test/domain/project/test_doubles/fake_project_store.dart';
import '../test/engine/test_doubles/fake_midi_gateway.dart';
import '../test/engine/test_doubles/fake_yse_gateway.dart';

/// Renaming or moving a patch group keeps the unsaved edits of the patches in
/// it (issue #729), through the real [PhiApp] on the **real** patcher engine:
/// in the open patch, which stays open, and in one two groups deep that was
/// edited before it. The next save writes them.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  EntityAddress addr(String text) => EntityAddress.parse(text);

  void seed(ProjectRegistry registry) {
    seedDefaultProject(registry);
    for (final name in [
      'patch.song',
      'patch.kit.tone',
      'patch.kit.drums.kick',
    ]) {
      registry.createEntity(addr(name), payload: PatchPayload.empty);
    }
    registry.createGroup(addr('patch.band'));
  }

  testWidgets('a renamed and a moved group keep their unsaved edits', (
    tester,
  ) async {
    System.instance
      ..requestedSampleRate = 48000
      ..initOffline();
    addTearDown(System.instance.close);

    final store = FakeProjectStore(codecs: defaultEntityCodecs());
    final gateway = FakeYseGateway();
    final patcher = RealPatcherGateway();
    final engine = PhiEngine(
      gateway,
      patcherGateway: patcher,
      midiGateway: FakeMidiGateway(),
      telemetryInterval: const Duration(milliseconds: 20),
    );
    final session = SessionState();
    final appSettings = AppSettingsController(FakeAppSettingsStore());
    final controller = ProjectController(
      session: session,
      settings: appSettings,
      storeFactory: (_) => store,
      journalStoreFactory: (_) => FakeJournalStore(),
      seedRegistry: seed,
      autosaveIntervalOverride: const Duration(hours: 1),
    );
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      await engine.dispose();
      await gateway.dispose();
      controller.dispose();
      appSettings.dispose();
      session.dispose();
    });
    await tester.pumpWidget(
      PhiApp(
        engine: engine,
        session: session,
        projectController: controller,
        directoryPicker: FakeProjectDirectoryPicker(
          newLocationPath: '/projects/groups.phi',
        ),
        autoStartProject: true,
      ),
    );
    await tester.pumpAndSettle();

    final library = engine.patchLibrary;

    /// The arguments of the sines the engine holds in the patch at [address].
    List<String> sines(String address) => [
      for (final object
          in patcher
              .enumerate(engine.patches.instanceIdOf(addr(address))!)
              .objects)
        if (object.type == Obj.dSine) object.args,
    ];

    /// The arguments of the sines saved in the patch at [address].
    List<Object?> storedSines(String address) => [
      for (final object in PatchPayload.of(
        library.registry.entityAt(addr(address))?.payload,
      ).dump.values)
        if (object case {'type': Obj.dSine, 'parms': final Object? args}) args,
    ];

    Finder onCanvas(String text) => find.descendant(
      of: find.byType(PatcherCanvas),
      matching: find.textContaining(text),
    );

    Future<void> open(String address) async {
      await tester.tap(find.byKey(PatchEntityStrip.rowKey(addr(address))));
      await tester.pumpAndSettle();
    }

    /// Double-click the open canvas [row] rows down and type a sine there.
    Future<void> addSine(int row, String frequency) async {
      final at =
          tester.getTopLeft(find.byType(PatcherCanvas)) +
          Offset(120, 60.0 + row * 80);
      await tester.tapAt(at);
      await tester.pump();
      await tester.tapAt(at);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(PatchInlineObjectBox.fieldKey),
        'sine $frequency',
      );
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(onCanvas(frequency), findsOneWidget);
    }

    Future<void> save() async {
      await tester.tap(find.byType(ProjectMenu));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
    }

    await save();
    await tester.tap(
      find.byWidgetPredicate(
        (w) => w is RailButton && w.label == SurfaceId.patcher.label,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(PatchEntityStrip.expandToggleKey));
    await tester.pumpAndSettle();

    // --- Rename the group, from its menu ------------------------------------
    await open('patch.kit.drums.kick');
    await addSine(0, '110');
    await open('patch.kit.tone');
    await addSine(0, '220');
    await tester.tap(find.byKey(PatchEntityStrip.menuKey(addr('patch.kit'))));
    await tester.pumpAndSettle();
    await tester.tap(find.text('rename…'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'rig');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    expect(sines('patch.rig.tone'), ['220']);
    expect(sines('patch.rig.drums.kick'), ['110']);
    expect(library.openAddress, addr('patch.rig.tone'));
    expect(onCanvas('220'), findsOneWidget);

    // --- Move it into another group. The strip has no handle on a group row. -
    await addSine(1, '330');
    await open('patch.rig.drums.kick');
    await addSine(1, '440');
    library.regroup(addr('patch.rig'), addr('patch.band'));
    await tester.pumpAndSettle();

    expect(sines('patch.band.rig.tone'), unorderedEquals(['220', '330']));
    expect(sines('patch.band.rig.drums.kick'), unorderedEquals(['110', '440']));
    expect(library.openAddress, addr('patch.band.rig.drums.kick'));
    expect(onCanvas('110'), findsOneWidget);
    expect(onCanvas('440'), findsOneWidget);

    // --- The next save writes them ------------------------------------------
    await save();
    expect(storedSines('patch.band.rig.tone'), unorderedEquals(['220', '330']));
    expect(
      storedSines('patch.band.rig.drums.kick'),
      unorderedEquals(['110', '440']),
    );
  });
}
