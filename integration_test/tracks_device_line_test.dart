import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phi/app.dart';
import 'package:phi/domain/project/app_settings/app_settings_controller.dart';
import 'package:phi/domain/project/entity_address.dart';
import 'package:phi/domain/project/lifecycle/project_controller.dart';
import 'package:phi/domain/project/registry_seed.dart';
import 'package:phi/domain/project/store/registry_codecs.dart';
import 'package:phi/domain/session/session_state.dart';
import 'package:phi/domain/synth/va_synth.dart';
import 'package:phi/domain/tracks/devices/device_section.dart';
import 'package:phi/domain/tracks/edit/rack_chain_location.dart';
import 'package:phi/domain/tracks/track.dart';
import 'package:phi/domain/tracks/track_tree.dart';
import 'package:phi/engine/engine.dart';
import 'package:phi/shell/project/project_menu.dart';
import 'package:phi/surfaces/racks/editors/editor_slider_row.dart';
import 'package:phi/surfaces/tracks/devices/device_add_button.dart';
import 'package:phi/surfaces/tracks/devices/device_card.dart';
import 'package:phi/surfaces/tracks/track_column.dart';
import 'package:phi/surfaces/tracks/track_column_header.dart';
import 'package:phi/surfaces/tracks/tracks_surface.dart';

import '../test/domain/project/test_doubles/fake_app_settings_store.dart';
import '../test/domain/project/test_doubles/fake_journal_store.dart';
import '../test/domain/project/test_doubles/fake_project_directory_picker.dart';
import '../test/domain/project/test_doubles/fake_project_store.dart';
import '../test/engine/test_doubles/fake_yse_gateway.dart';

/// The device line in the real app (issue #691): select the starter track, give
/// it a scale, a rack, a VA synth and a delay, turn a knob, undo and redo it,
/// save, and find the same line in a second launch. Storage and audio are
/// in-memory fakes.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  final lead = EntityAddress.parse('track.lead');

  testWidgets('a device line survives a save and a reopen', (tester) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final store = FakeProjectStore(codecs: defaultEntityCodecs());
    final journal = FakeJournalStore();
    final settings = FakeAppSettingsStore();

    Future<({ProjectController project, Future<void> Function() close})> launch(
      String key,
    ) async {
      final gateway = FakeYseGateway();
      final engine = PhiEngine(
        gateway,
        telemetryInterval: const Duration(milliseconds: 20),
      );
      final session = SessionState();
      final appSettings = AppSettingsController(settings);
      final project = ProjectController(
        session: session,
        settings: appSettings,
        storeFactory: (_) => store,
        journalStoreFactory: (_) => journal,
        seedRegistry: seedDefaultProject,
        autosaveIntervalOverride: const Duration(hours: 1),
      );
      await tester.pumpWidget(
        PhiApp(
          key: ValueKey(key),
          engine: engine,
          session: session,
          projectController: project,
          directoryPicker: FakeProjectDirectoryPicker(
            newLocationPath: '/projects/devices.phi',
          ),
          autoStartProject: true,
        ),
      );
      await tester.pumpAndSettle();
      return (
        project: project,
        close: () async {
          await engine.dispose();
          await gateway.dispose();
          project.dispose();
          appSettings.dispose();
          session.dispose();
        },
      );
    }

    Future<void> chord(LogicalKeyboardKey key, {bool shift = false}) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(key);
      if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
    }

    Finder card(String name) => find.byKey(DeviceCard.keyFor(name));
    Finder inCard(String name, Finder what) =>
        find.descendant(of: card(name), matching: what);

    Future<void> selectLead() async {
      await tester.tap(
        find.descendant(
          of: find.byKey(TrackColumn.keyFor(lead)),
          matching: find.byKey(TrackColumnHeader.backgroundKey),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> add(
      DeviceSection section,
      String label, {
      RackChainLocation? chain,
    }) async {
      final button = find.byKey(DeviceAddButton.keyFor(section, chain: chain));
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
    Track track() => TrackTree(first.project.registry).trackAt(lead)!;
    List<String> names(Track track) => [for (final d in track.devices) d.name];

    await chord(LogicalKeyboardKey.digit8);
    expect(find.byType(TracksSurface), findsOneWidget);
    await selectLead();
    expect(names(track()), ['sine']);
    expect(card('sine'), findsOneWidget);

    await add(DeviceSection.midi, 'scale');
    await add(DeviceSection.midi, 'rack');
    await add(
      DeviceSection.midi,
      'reverse',
      chain: const RackChainLocation('rack', 0),
    );
    await add(DeviceSection.instrument, 'VA');
    await add(DeviceSection.effects, 'lowpass delay');
    expect(names(track()), ['scale', 'rack', 'va', 'delay']);
    expect(
      find.text(DeviceCard.clipOnlyLabel),
      findsNWidgets(2),
      reason: 'the reverse, and the rack because of it',
    );

    await tester.enterText(inCard('scale', find.byType(TextField)), '62');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    double detune(Track track) =>
        (track.instrument!.synth! as VaSynth).oscillators.first.detune;
    final slider = inCard('va', find.widgetWithText(EditorSliderRow, 'detune'));
    await tester.ensureVisible(slider);
    await tester.pumpAndSettle();
    await tester.drag(slider, const Offset(40, 0));
    await tester.pumpAndSettle();
    final turned = detune(track());
    expect(turned, isNot(0));

    // Undo goes to this surface, one step per drag.
    await chord(LogicalKeyboardKey.keyZ);
    expect(detune(track()), 0);
    expect(names(track()), ['scale', 'rack', 'va', 'delay']);
    await chord(LogicalKeyboardKey.keyZ, shift: true);
    expect(detune(track()), turned);

    // A step of a screen reader is an undo step too (issue #752).
    final heard = find.semantics.byLabel('detune');
    expect(heard.evaluate().single.value, endsWith(' semitones'));
    tester.semantics.decrease(heard);
    await tester.pumpAndSettle();
    expect(detune(track()), closeTo(turned - 1, 0.006));
    await chord(LogicalKeyboardKey.keyZ);
    expect(detune(track()), turned);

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
    final saved = track();

    // --- Launch 2 ------------------------------------------------------------
    final second = await launch('launch-2');
    await first.close();
    if (find.byType(TracksSurface).evaluate().isEmpty) {
      await chord(LogicalKeyboardKey.digit8);
    }
    expect(TrackTree(second.project.registry).trackAt(lead), saved);
    await selectLead();
    for (final name in ['scale', 'rack', 'reverse', 'va', 'delay']) {
      expect(card(name), findsOneWidget);
    }
    expect(inCard('scale', find.text('62')), findsOneWidget);
    expect(tester.widget<EditorSliderRow>(slider).value, closeTo(turned, 1e-9));
    expect(tester.takeException(), isNull);
    await second.close();
  });
}
