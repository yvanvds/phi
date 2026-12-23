import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart' show TextField;
import 'package:phi/app.dart';
import 'package:phi/design/widgets/channel_strip/channel_strip.dart';
import 'package:phi/domain/project/app_settings/app_settings_controller.dart';
import 'package:phi/domain/project/entity_address.dart';
import 'package:phi/domain/project/lifecycle/project_controller.dart';
import 'package:phi/domain/project/registry_seed.dart';
import 'package:phi/domain/project/store/registry_codecs.dart';
import 'package:phi/domain/session/session_state.dart';
import 'package:phi/domain/tracks/return_track.dart';
import 'package:phi/domain/tracks/track.dart';
import 'package:phi/domain/tracks/track_group.dart';
import 'package:phi/domain/tracks/track_payload.dart';
import 'package:phi/domain/tracks/track_tree.dart';
import 'package:phi/engine/engine.dart';
import 'package:phi/shell/project/project_menu.dart';
import 'package:phi/surfaces/tracks/track_column.dart';
import 'package:phi/surfaces/tracks/track_domain_picker.dart';
import 'package:phi/surfaces/tracks/track_drag_handle.dart';
import 'package:phi/surfaces/tracks/track_group_frame.dart';
import 'package:phi/surfaces/tracks/track_send_row.dart';
import 'package:phi/surfaces/tracks/track_sends.dart';
import 'package:phi/surfaces/tracks/tracks_header.dart';
import 'package:phi/surfaces/tracks/tracks_surface.dart';

import '../test/domain/project/test_doubles/fake_app_settings_store.dart';
import '../test/domain/project/test_doubles/fake_journal_store.dart';
import '../test/domain/project/test_doubles/fake_project_directory_picker.dart';
import '../test/domain/project/test_doubles/fake_project_store.dart';
import '../test/engine/test_doubles/fake_yse_gateway.dart';

/// The Tracks surface in the real app (issue #688): add a track, a group and a
/// return, drag the track into the group, set a fader, a send and a domain,
/// undo and redo one of them, rename a track, save, and find it all back
/// in a second launch. Storage and audio are in-memory fakes.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  EntityAddress addr(String dotted) => EntityAddress.parse(dotted);

  testWidgets('tracks, strips and sends survive a save and a reopen', (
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
        ProjectController project,
        Future<void> Function() close,
      })
    >
    launch(String key) async {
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
            newLocationPath: '/projects/tracks.phi',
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

    Finder column(String address) =>
        find.byKey(TrackColumn.keyFor(addr(address)));
    Finder inColumn(String address, Finder what) =>
        find.descendant(of: column(address), matching: what);
    Future<void> select(Finder dropDown, String item) async {
      await tester.tap(dropDown);
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(of: dropDown, matching: find.text(item)).last,
      );
      await tester.pumpAndSettle();
    }

    // --- Launch 1 ------------------------------------------------------------
    final first = await launch('launch-1');
    T at<T extends TrackPayload>(String address) =>
        TrackTree(first.project.registry).payloadAt(addr(address))! as T;

    await chord(LogicalKeyboardKey.digit8);
    expect(find.byType(TracksSurface), findsOneWidget);
    expect(column('track.lead'), findsOneWidget, reason: 'the starter track');

    for (final what in ['track', 'group', 'return']) {
      await tester.tap(find.byKey(TracksHeader.addKey));
      await tester.pumpAndSettle();
      await tester.tap(find.text('add $what'));
      await tester.pumpAndSettle();
      expect(column('track.${what}_1'), findsOneWidget);
    }

    // Into the group, by dropping it on the edge of the frame.
    final drag = await tester.startGesture(
      tester.getCenter(inColumn('track.track_1', find.byType(TrackDragHandle))),
    );
    await tester.pump();
    await drag.moveTo(
      tester.getRect(find.byType(TrackGroupFrame)).centerRight -
          const Offset(10, 0),
    );
    await tester.pump();
    await drag.up();
    await tester.pumpAndSettle();
    const moved = 'track.group_1.track_1';
    expect(
      find.descendant(
        of: find.byType(TrackGroupFrame),
        matching: column(moved),
      ),
      findsOneWidget,
    );

    await tester.drag(
      inColumn(moved, find.byKey(ChannelStrip.faderHitAreaKey)),
      const Offset(0, 40),
    );
    await tester.pumpAndSettle();
    final volume = at<Track>(moved).volume;
    expect(volume, inExclusiveRange(0, 0.6));

    await select(inColumn(moved, find.byKey(TrackSends.addKey)), 'return_1');
    await tester.drag(
      inColumn(moved, find.byKey(TrackSendRow.levelKey)),
      const Offset(0, 60),
    );
    await tester.pumpAndSettle();
    final level = at<Track>(moved).sends.single.level;
    expect(level, inExclusiveRange(0, 1));

    // The list of this one opens upwards: the picker is low in the window.
    await select(inColumn(moved, find.byType(TrackDomainPicker)), 'drum');
    expect(at<Track>(moved).domain, addr('domain.drum'));

    // Undo goes to the focused surface, one step per drag.
    await chord(LogicalKeyboardKey.keyZ);
    expect(at<Track>(moved).domain, addr('domain.main'));
    await chord(LogicalKeyboardKey.keyZ);
    expect(at<Track>(moved).sends.single.level, 1);
    expect(at<Track>(moved).volume, volume);
    await chord(LogicalKeyboardKey.keyZ, shift: true);
    await chord(LogicalKeyboardKey.keyZ, shift: true);
    expect(at<Track>(moved).sends.single.level, level);

    // A screen reader moves the fader and the send in steps, and hears where they
    // are (issue #749). One step is one undo step.
    Future<void> step(
      String label,
      void Function(FinderBase<SemanticsNode>) by,
    ) {
      by(find.semantics.byLabel(label));
      return tester.pumpAndSettle();
    }

    String heard(String label) =>
        find.semantics.byLabel(label).evaluate().single.value;
    String percent(num value) => '${(value * 100).round()} %';

    for (final (label, now, stored) in [
      ('track_1 volume', volume, () => at<Track>(moved).volume),
      (
        'track_1 send to return_1',
        level,
        () => at<Track>(moved).sends.single.level,
      ),
    ]) {
      expect(heard(label), percent(now));
      final up = ((now * 100).round() + 5) / 100;
      await step(label, tester.semantics.increase);
      expect(stored(), closeTo(up, 1e-9));
      expect(heard(label), percent(up));
      await step(label, tester.semantics.decrease);
      expect(heard(label), percent(now));
      await chord(LogicalKeyboardKey.keyZ);
      expect(stored(), closeTo(up, 1e-9));
      await chord(LogicalKeyboardKey.keyZ);
      expect(stored(), now);
    }

    // `track.stop` is a verb in live code, so the name gets a number. The first
    // click selects the track, the second edits its name.
    for (var i = 0; i < 2; i++) {
      await tester.tap(inColumn('track.lead', find.text('lead')));
      await tester.pumpAndSettle();
    }
    await tester.enterText(
      inColumn('track.lead', find.byType(TextField)),
      'Stop',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(column('track.stop_2'), findsOneWidget);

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
    if (find.byType(TracksSurface).evaluate().isEmpty) {
      await chord(LogicalKeyboardKey.digit8);
    }

    for (final address in ['track.stop_2', 'track.return_1', moved]) {
      expect(column(address), findsOneWidget);
    }
    expect(
      find.descendant(
        of: find.byType(TrackGroupFrame),
        matching: column(moved),
      ),
      findsOneWidget,
    );
    final tree = TrackTree(second.project.registry);
    expect(tree.payloadAt(addr('track.group_1')), isA<TrackGroup>());
    expect(tree.payloadAt(addr('track.return_1')), isA<ReturnTrack>());
    final track = tree.trackAt(addr(moved))!;
    expect(track.volume, closeTo(volume, 1e-9));
    expect(track.domain, addr('domain.drum'));
    expect(track.sends.single.to, addr('track.return_1'));
    expect(track.sends.single.level, closeTo(level, 1e-9));
    expect(
      second.engine.tracks.stripAt(addr(moved))!.volume,
      closeTo(volume, 1e-9),
    );
    expect(tester.takeException(), isNull);
    await second.close();
  });
}
