import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:phi/app.dart';
import 'package:phi/domain/midi/midi_note.dart';
import 'package:phi/domain/midi/store/clip_document.dart';
import 'package:phi/domain/project/app_settings/app_settings_controller.dart';
import 'package:phi/domain/project/entity_address.dart';
import 'package:phi/domain/project/lifecycle/project_controller.dart';
import 'package:phi/domain/project/registry_seed.dart';
import 'package:phi/domain/project/store/registry_codecs.dart';
import 'package:phi/domain/session/session_state.dart';
import 'package:phi/domain/tracks/devices/device_section.dart';
import 'package:phi/domain/tracks/devices/effect_device.dart';
import 'package:phi/domain/tracks/edit/slot_cell.dart';
import 'package:phi/domain/tracks/track.dart';
import 'package:phi/domain/tracks/track_tree.dart';
import 'package:phi/engine/engine.dart';
import 'package:phi/shell/project/project_menu.dart';
import 'package:phi/surfaces/racks/editors/editor_slider_row.dart';
import 'package:phi/surfaces/tracks/browser/browser_heading.dart';
import 'package:phi/surfaces/tracks/browser/browser_menu_button.dart';
import 'package:phi/surfaces/tracks/browser/browser_model.dart';
import 'package:phi/surfaces/tracks/browser/browser_row.dart';
import 'package:phi/surfaces/tracks/browser/browser_search_field.dart';
import 'package:phi/surfaces/tracks/browser/clips_section.dart';
import 'package:phi/surfaces/tracks/browser/devices_section.dart';
import 'package:phi/surfaces/tracks/devices/device_card.dart';
import 'package:phi/surfaces/tracks/slots/clip_slot.dart';
import 'package:phi/surfaces/tracks/slots/empty_slot.dart';
import 'package:phi/surfaces/tracks/slots/slot_cell_view.dart';
import 'package:phi/surfaces/tracks/track_column.dart';
import 'package:phi/surfaces/tracks/track_column_header.dart';
import 'package:phi/surfaces/tracks/tracks_browser_area.dart';

import '../test/domain/project/test_doubles/fake_app_settings_store.dart';
import '../test/domain/project/test_doubles/fake_journal_store.dart';
import '../test/domain/project/test_doubles/fake_project_directory_picker.dart';
import '../test/domain/project/test_doubles/fake_project_store.dart';
import '../test/engine/test_doubles/fake_midi_gateway.dart';
import '../test/engine/test_doubles/fake_synth_gateway.dart';
import '../test/engine/test_doubles/fake_yse_gateway.dart';

/// The browser of the Tracks surface in the real app (issue #692). An instrument
/// dropped beside the starter track makes a second track. A delay saved as a preset
/// on the first goes to the second, and changing it there leaves the first alone.
/// The starter clip becomes a ghost and moves into a group, which the MIDI surface
/// must follow, and an unused clip is deleted and comes back. A second launch finds
/// it all. Storage and audio are in-memory fakes.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  EntityAddress addr(String dotted) => EntityAddress.parse(dotted);
  final lead = addr('track.lead');
  final second = addr('track.track_1');

  testWidgets('a preset from one track is a copy on another', (tester) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final store = FakeProjectStore(codecs: defaultEntityCodecs());
    final journal = FakeJournalStore();
    final settings = FakeAppSettingsStore();

    Future<
      ({
        PhiEngine engine,
        ProjectController project,
        Future<void> Function() close,
      })
    >
    launch(String key) async {
      final yse = FakeYseGateway();
      final midi = FakeMidiGateway();
      final engine = PhiEngine(
        yse,
        midiGateway: midi,
        synthGateway: FakeSynthGateway(),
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
            newLocationPath: '/projects/browser.phi',
          ),
          autoStartProject: true,
        ),
      );
      await tester.pumpAndSettle();
      return (
        engine: engine,
        project: project,
        close: () async {
          await engine.dispose();
          await midi.dispose();
          await yse.dispose();
          project.dispose();
          appSettings.dispose();
          session.dispose();
        },
      );
    }

    Future<void> chord(LogicalKeyboardKey key) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(key);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
    }

    Finder row(String address) => find.byKey(BrowserRow.keyFor(addr(address)));
    Finder column(EntityAddress track) => find.byKey(TrackColumn.keyFor(track));
    Finder cell(EntityAddress track, int row) =>
        find.byKey(SlotCellView.keyFor(SlotCell(track, row)));
    Finder inCard(String name, Finder what) => find.descendant(
      of: find.byKey(DeviceCard.keyFor(name)),
      matching: what,
    );

    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    Future<void> dragTo(Finder from, Offset to) async {
      await tester.ensureVisible(from);
      await tester.pumpAndSettle();
      final gesture = await tester.startGesture(tester.getCenter(from));
      await tester.pump();
      await gesture.moveTo(to);
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
    }

    Future<void> search(String text) async {
      await tester.tap(find.byKey(BrowserSearchField.fieldKey));
      await tester.pump();
      await tester.enterText(find.byKey(BrowserSearchField.fieldKey), text);
      await tester.pumpAndSettle();
    }

    Future<void> name(String address, String name) async {
      await tester.enterText(
        find.descendant(of: row(address), matching: find.byType(EditableText)),
        name,
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
    }

    Future<void> pickOfClips(String item) async {
      await tap(
        find.descendant(
          of: find.byKey(BrowserHeading.keyFor(BrowserModel.clips)),
          matching: find.byType(BrowserMenuButton),
        ),
      );
      await tap(find.text(item));
    }

    // --- Launch 1 ------------------------------------------------------------
    final first = await launch('launch-1');
    final registry = first.project.registry;
    Track track(EntityAddress address) => TrackTree(registry).trackAt(address)!;
    EffectDevice effect(EntityAddress address) => track(address).effects.single;

    await chord(LogicalKeyboardKey.digit8);
    await tap(find.byKey(TracksBrowserArea.toggleKey));

    // Devices: a second track with a VA synth, and a delay on the first.
    await search('va');
    await dragTo(
      find.byKey(DevicesSection.rowKey(DeviceSection.instrument, 'VA')),
      tester.getRect(column(lead)).topRight + const Offset(80, 150),
    );
    expect(track(second).instrument!.kindName, 'va');
    await search('lowpass delay');
    await dragTo(
      find.byKey(DevicesSection.rowKey(DeviceSection.effects, 'lowpass delay')),
      tester.getCenter(column(lead)),
    );
    expect(effect(lead).kindName, 'lowpassDelay');

    // A preset of it, on the second track, and changed there.
    await tap(inCard('delay', find.byKey(DeviceCard.saveKey)));
    await name('preset.delay', 'Echo');
    await dragTo(row('preset.echo'), tester.getCenter(column(second)));
    final original = effect(lead);
    expect(effect(second), original);
    final impact = inCard(
      'delay',
      find.widgetWithText(EditorSliderRow, 'impact'),
    );
    await tester.ensureVisible(impact);
    await tester.pumpAndSettle();
    await tester.drag(impact, const Offset(-60, 0));
    await tester.pumpAndSettle();
    expect(effect(second), isNot(original));
    expect(effect(lead), original);

    // The clip of the first track is a ghost on the second.
    await dragTo(row('clip.phrase_a'), tester.getCenter(cell(second, 1)));
    expect(find.byKey(ClipSlot.ghostKey), findsNWidgets(2));

    // The MIDI surface has that clip open. An edit there still lands in it after it
    // went into a group, and after the group got its name.
    await pickOfClips(ClipsSection.newGroupLabel);
    await dragTo(row('clip.phrase_a'), tester.getCenter(row('clip.group')));
    await tester.tap(row('clip.group'), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tap(find.text('rename'));
    await name('clip.group', 'Verses');
    final phrase = addr('clip.verses.phrase_a');
    expect(track(second).slots[1]!.clip, phrase);
    int notes() =>
        ClipDocument.sourceOf(registry.entityAt(phrase)!.payload)!.notes.length;
    final before = notes();
    first.engine.midi.editor.addNote(
      const MidiNote(pitch: 60, start: 0, duration: 1, velocity: 0.8),
    );
    expect(notes(), before + 1);

    // A clip that is in no slot any more goes, and undo brings it back.
    await tap(
      find.descendant(
        of: cell(second, 0),
        matching: find.byKey(EmptySlot.createKey),
      ),
    );
    await tester.tap(cell(second, 0), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tap(find.text('empty'));
    final unused = addr('clip.track_1_1');
    expect(registry.contains(unused), isTrue);
    expect(track(second).slots.first, isNull);
    await pickOfClips(ClipsSection.deleteUnusedLabel);
    await tap(find.text('delete'));
    expect(registry.contains(unused), isFalse);
    await chord(LogicalKeyboardKey.keyZ);
    expect(registry.contains(unused), isTrue);
    expect(row('$unused'), findsOneWidget);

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
    final saved = (track(lead), track(second));

    // --- Launch 2 ------------------------------------------------------------
    final reopened = await launch('launch-2');
    await first.close();
    final tree = TrackTree(reopened.project.registry);
    expect((tree.trackAt(lead), tree.trackAt(second)), saved);
    await chord(LogicalKeyboardKey.digit8);
    await tap(find.byKey(TracksBrowserArea.toggleKey));
    expect(row('clip.verses.phrase_a'), findsOneWidget);

    // The preset is what was saved, not what the second track made of it.
    await tester.tap(
      find.descendant(
        of: column(lead),
        matching: find.byKey(TrackColumnHeader.backgroundKey),
      ),
    );
    await tester.pumpAndSettle();
    await dragTo(row('preset.echo'), tester.getCenter(column(lead)));
    expect(tree.trackAt(lead)!.effects.last.fx, original.fx);

    expect(tester.takeException(), isNull);
    await reopened.close();
  });
}
