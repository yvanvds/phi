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
import 'package:phi/surfaces/patcher/library/patch_entity_strip.dart';
import 'package:phi/surfaces/patcher/patcher_canvas.dart';
import 'package:yse/yse.dart' show System;

import '../test/domain/project/test_doubles/fake_app_settings_store.dart';
import '../test/domain/project/test_doubles/fake_journal_store.dart';
import '../test/domain/project/test_doubles/fake_project_directory_picker.dart';
import '../test/domain/project/test_doubles/fake_project_store.dart';
import '../test/engine/test_doubles/fake_midi_gateway.dart';
import '../test/engine/test_doubles/fake_yse_gateway.dart';

/// The Patcher in a project whose patches are all in groups (issue #732),
/// through the real [PhiApp] on the **real** patcher engine: a grouped patch is
/// open from the start and again after the open one is deleted. With no patch
/// left the strip stays, and a new one is made from it.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  EntityAddress addr(String text) => EntityAddress.parse(text);

  void seed(ProjectRegistry registry) {
    seedDefaultProject(registry);
    for (final name in ['patch.kit.drums.kick', 'patch.kit.tone']) {
      registry.createEntity(addr(name), payload: PatchPayload.empty);
    }
  }

  testWidgets('a project with only grouped patches opens one of them', (
    tester,
  ) async {
    System.instance
      ..requestedSampleRate = 48000
      ..initOffline();
    addTearDown(System.instance.close);

    final store = FakeProjectStore(codecs: defaultEntityCodecs());
    final gateway = FakeYseGateway();
    final engine = PhiEngine(
      gateway,
      patcherGateway: RealPatcherGateway(),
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

    final strip = find.byType(PatchEntityStrip);
    final canvas = find.byType(PatcherCanvas);

    Future<void> tapKey(Key key) async {
      await tester.tap(find.byKey(key));
      await tester.pumpAndSettle();
    }

    Future<void> newPatch() async {
      await tapKey(PatchEntityStrip.addMenuKey);
      await tester.tap(find.text('new patch'));
      await tester.pumpAndSettle();
    }

    Future<void> delete(EntityAddress address) async {
      await tapKey(PatchEntityStrip.menuKey(address));
      await tester.tap(find.text('delete')); // the menu item
      await tester.pumpAndSettle();
      await tester.tap(find.text('delete')); // the dialog's button
      await tester.pumpAndSettle();
    }

    await tester.tap(
      find.byWidgetPredicate(
        (w) => w is RailButton && w.label == SurfaceId.patcher.label,
      ),
    );
    await tester.pumpAndSettle();
    expect(strip, findsOneWidget);
    expect(canvas, findsOneWidget);
    expect(library.openAddress, addr('patch.kit.drums.kick'));

    // --- The open patch goes, the others are in groups ----------------------
    await tapKey(PatchEntityStrip.expandToggleKey);
    await newPatch();
    final made = library.openAddress!;
    expect(made.groupPath, isEmpty);
    await delete(made);
    expect(library.openAddress, addr('patch.kit.drums.kick'));
    expect(canvas, findsOneWidget);

    // --- No patch left: the strip stays and makes a new one -----------------
    await delete(addr('patch.kit'));
    expect(library.openAddress, isNull);
    expect(find.textContaining('PATCHER OFFLINE'), findsNothing);
    expect(find.textContaining('ADD ONE FROM THE STRIP'), findsOneWidget);
    expect(strip, findsOneWidget);
    await newPatch();
    expect(library.openAddress, isNotNull);
    expect(canvas, findsOneWidget);
  });
}
