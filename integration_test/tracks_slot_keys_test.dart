import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:phi/app.dart';
import 'package:phi/domain/project/app_settings/app_settings_controller.dart';
import 'package:phi/domain/project/entity_address.dart';
import 'package:phi/domain/project/lifecycle/project_controller.dart';
import 'package:phi/domain/project/registry_seed.dart';
import 'package:phi/domain/project/store/registry_codecs.dart';
import 'package:phi/domain/session/session_state.dart';
import 'package:phi/domain/shell_layout/drop_edge.dart';
import 'package:phi/domain/tracks/edit/slot_cell.dart';
import 'package:phi/domain/tracks/track_tree.dart';
import 'package:phi/engine/engine.dart';
import 'package:phi/shell/layout/pane_tab_strip.dart';
import 'package:phi/shell/layout/shell_layout_controller.dart';
import 'package:phi/shell/left_rail/surface_id.dart';
import 'package:phi/surfaces/tracks/browser/browser_row.dart';
import 'package:phi/surfaces/tracks/browser/browser_search_field.dart';
import 'package:phi/surfaces/tracks/detail_header.dart';
import 'package:phi/surfaces/tracks/slots/slot_cell_view.dart';
import 'package:phi/surfaces/tracks/track_column.dart';
import 'package:phi/surfaces/tracks/track_column_header.dart';
import 'package:phi/surfaces/tracks/tracks_browser_area.dart';

import '../test/domain/project/test_doubles/fake_app_settings_store.dart';
import '../test/domain/project/test_doubles/fake_journal_store.dart';
import '../test/domain/project/test_doubles/fake_project_directory_picker.dart';
import '../test/domain/project/test_doubles/fake_project_store.dart';
import '../test/engine/test_doubles/fake_midi_gateway.dart';
import '../test/engine/test_doubles/fake_patcher_gateway.dart';
import '../test/engine/test_doubles/fake_synth_gateway.dart';
import '../test/engine/test_doubles/fake_yse_gateway.dart';

/// The keys of the clip slots in the real app (issue #741), where the pane around the
/// surface takes the focus on every pointer down. A click on a slot gives the slots
/// the keys, in a second pane too, and a click anywhere else takes them away.
/// Storage and audio are in-memory fakes.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  EntityAddress addr(String dotted) => EntityAddress.parse(dotted);

  testWidgets('a click on a slot gives it the keys', (tester) async {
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
    final layout = ShellLayoutController();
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
        layoutController: layout,
        projectController: project,
        directoryPicker: FakeProjectDirectoryPicker(
          newLocationPath: '/projects/keys.phi',
        ),
        autoStartProject: true,
      ),
    );
    await tester.pumpAndSettle();

    final lead = addr('track.lead');
    final slot = find.byKey(SlotCellView.keyFor(SlotCell(lead, 0)));
    String? clip() =>
        TrackTree(project.registry).trackAt(lead)!.slots.first?.clip.name;

    Future<void> chord(LogicalKeyboardKey key) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(key);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
    }

    Future<void> tap(Finder finder) async {
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    Future<void> delete() async {
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await tester.pumpAndSettle();
    }

    /// Clicks the slot, empties it with the key, and takes that back.
    Future<void> expectKeysAfterClick() async {
      await tap(slot);
      await delete();
      expect(clip(), isNull);
      await chord(LogicalKeyboardKey.keyZ);
      expect(clip(), 'phrase_a');
    }

    await chord(LogicalKeyboardKey.digit8);
    await expectKeysAfterClick();
    await tap(find.byKey(TracksBrowserArea.toggleKey));
    await tap(find.byKey(BrowserSearchField.fieldKey));
    await expectKeysAfterClick();

    for (final elsewhere in [
      find.byKey(BrowserRow.keyFor(addr('clip.phrase_a'))),
      find.byKey(BrowserSearchField.fieldKey),
      find.byKey(DetailHeader.nameKey),
      find.descendant(
        of: find.byKey(TrackColumn.keyFor(lead)),
        matching: find.byKey(TrackColumnHeader.backgroundKey),
      ),
    ]) {
      await tap(slot);
      await tap(elsewhere);
      await delete();
      expect(clip(), 'phrase_a', reason: '$elsewhere');
    }

    // So does a click that ends a rename.
    await tester.tap(slot, buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tap(find.text('rename clip'));
    await tap(find.byKey(DetailHeader.nameKey));
    await delete();
    expect(clip(), 'phrase_a');

    // In a second pane, the click also makes that pane the active one.
    final first = layout.activePaneId;
    final other = layout.layout.paneById(first)!.tabs.first;
    layout.split(first, SurfaceId.tracks.name, DropEdge.right);
    await tester.pumpAndSettle();
    await tap(find.byKey(PaneTabStrip.tabKey(first, other)));
    expect(layout.activePaneId, first);
    await tap(slot);
    expect(layout.focusedSurface, SurfaceId.tracks.name);
    await expectKeysAfterClick();

    expect(tester.takeException(), isNull);
    await engine.dispose();
    await midi.dispose();
    await yse.dispose();
    project.dispose();
    settings.dispose();
    session.dispose();
    layout.dispose();
  });
}
