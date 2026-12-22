import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:phi/app.dart';
import 'package:phi/domain/project/app_settings/app_settings.dart';
import 'package:phi/domain/project/app_settings/app_settings_controller.dart';
import 'package:phi/domain/project/entity_address.dart';
import 'package:phi/domain/project/lifecycle/project_controller.dart';
import 'package:phi/domain/project/registry_seed.dart';
import 'package:phi/domain/project/store/registry_codecs.dart';
import 'package:phi/domain/session/session_state.dart';
import 'package:phi/domain/time_domains/time_domain.dart';
import 'package:phi/domain/tracks/edit/slot_cell.dart';
import 'package:phi/engine/engine.dart';
import 'package:phi/surfaces/tracks/master_column.dart';
import 'package:phi/surfaces/tracks/slots/clip_slot.dart';
import 'package:phi/surfaces/tracks/slots/empty_slot.dart';
import 'package:phi/surfaces/tracks/slots/slot_button.dart';
import 'package:phi/surfaces/tracks/slots/slot_cell_view.dart';
import 'package:phi/surfaces/tracks/track_column.dart';
import 'package:phi/surfaces/tracks/track_domain_picker.dart';
import 'package:phi/surfaces/tracks/tracks_header.dart';

import '../test/domain/project/test_doubles/fake_app_settings_store.dart';
import '../test/domain/project/test_doubles/fake_journal_store.dart';
import '../test/domain/project/test_doubles/fake_project_directory_picker.dart';
import '../test/domain/project/test_doubles/fake_project_store.dart';
import '../test/engine/test_doubles/fake_midi_gateway.dart';
import '../test/engine/test_doubles/fake_patcher_gateway.dart';
import '../test/engine/test_doubles/fake_synth_gateway.dart';
import '../test/engine/test_doubles/fake_yse_gateway.dart';

/// A project from before every project had `domain.main`, in the real app (issue
/// #745). Its clips play once it is opened, also after a save and a reopen. When
/// the domain goes missing anyway, the slot says so, and another domain helps.
/// Storage and audio are in-memory fakes, and the test moves the clock.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  const dir = '/projects/october.phi';
  EntityAddress addr(String dotted) => EntityAddress.parse(dotted);

  /// The files as an older version left them: `domain.drum` has no metre and
  /// `track.track_1` is on a `domain.main` that is not there.
  Map<String, String> olderProject() => {
    'project.json': '{"formatVersion": 1, "name": "october", "tempo": 120.0}',
    'domain/drum.json':
        '{"kind": "domain", "version": 1, "name": "drum", '
        '"payload": {"name": "drum", "tempo": 124.0}}',
    'clip/riff.json':
        '{"kind": "clip", "version": 2, "name": "riff", "payload": '
        '{"source": {"bars": 1, "beatsPerBar": 4, "notes": [{"pitch": 66.0, '
        '"start": 0.0, "duration": 1.0, "velocity": 0.7}]}, "mode": "chain"}}',
    'track/track_1.json':
        '{"kind": "track", "version": 1, "name": "track_1", '
        '"references": ["clip.riff", "domain.main"], "payload": '
        '{"type": "track", "color": "voice1", "domain": "domain.main", '
        '"instrument": {"name": "sine", "kind": "sine", "active": true, '
        '"params": {"voiceCount": 8}}, '
        '"slots": [{"id": "s1", "clip": "clip.riff", "loop": true, '
        '"launch": "bar"}]}}',
  };

  testWidgets('an older project gets domain.main, and its clips play', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final store = FakeProjectStore(codecs: defaultEntityCodecs())
      ..files.addAll(olderProject());
    final journal = FakeJournalStore();

    Future<void> chord(LogicalKeyboardKey key) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(key);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
    }

    /// Starts the app, which opens the project, on the Tracks surface.
    Future<
      ({
        PhiEngine engine,
        FakePatcherGateway patcher,
        ProjectController project,
        Future<void> Function() close,
      })
    >
    launch(String key) async {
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
      final settings = AppSettingsController(
        FakeAppSettingsStore(const AppSettings(recentProjects: [dir])),
      );
      final project = ProjectController(
        session: session,
        settings: settings,
        storeFactory: (_) => store,
        journalStoreFactory: (_) => journal,
        seedRegistry: seedDefaultProject,
        addMissing: addMissingEntities,
        autosaveIntervalOverride: const Duration(hours: 1),
      );
      await tester.pumpWidget(
        PhiApp(
          key: ValueKey(key),
          engine: engine,
          session: session,
          projectController: project,
          directoryPicker: FakeProjectDirectoryPicker(),
          autoStartProject: true,
        ),
      );
      await tester.pumpAndSettle();
      expect(project.location.value, dir);
      expect(project.isDirty.value, isFalse);
      await chord(LogicalKeyboardKey.digit8);
      return (
        engine: engine,
        patcher: patcher,
        project: project,
        close: () async {
          await engine.dispose();
          await midi.dispose();
          await yse.dispose();
          project.dispose();
          settings.dispose();
          session.dispose();
        },
      );
    }

    final old = addr('track.track_1');
    final added = addr('track.track_2');
    Finder inCell(EntityAddress track, int row, Key key) => find.descendant(
      of: find.byKey(SlotCellView.keyFor(SlotCell(track, row))),
      matching: find.byKey(key),
    );
    Finder inColumn(EntityAddress track, Finder what) => find.descendant(
      of: find.byKey(TrackColumn.keyFor(track)),
      matching: what,
    );

    /// Presses `▶` in the first row of [track] and stops it once it is heard.
    Future<void> expectPlays(
      PhiEngine engine,
      FakePatcherGateway patcher,
      EntityAddress track, {
      String domain = 'domain.main',
    }) async {
      await tester.tap(inCell(track, 0, ClipSlot.launchKey));
      await tester.pump();
      patcher.clockNamed(domain)!.beatPosition += 1;
      await tester.pump(const Duration(milliseconds: 100));
      expect(engine.tracks.players.at(track)!.playing, isNotNull);
      await tester.tap(find.byKey(MasterColumn.stopAllKey));
      await tester.pumpAndSettle();
      expect(engine.tracks.players.isPlaying.value, isFalse);
    }

    // --- Launch 1: the project is opened, played and saved --------------------
    final first = await launch('launch-1');
    await expectPlays(first.engine, first.patcher, old);

    // What the performer did: a new track, a new clip, `▶`.
    await tester.tap(find.byKey(TracksHeader.addKey));
    await tester.pumpAndSettle();
    await tester.tap(find.text('add track'));
    await tester.pumpAndSettle();
    await tester.tap(inCell(added, 0, EmptySlot.createKey));
    await tester.pumpAndSettle();
    await expectPlays(first.engine, first.patcher, added);

    await first.project.save();
    await first.close();

    // --- Launch 2: it is still there, until it is deleted ---------------------
    final second = await launch('launch-2');
    expect(store.files, contains('domain/main.json'));
    expect(
      second.project.registry.entityAt(addr('domain.main'))!.payload,
      const TimeDomain(name: 'main', tempo: 120, beatsPerBar: 4),
    );
    await expectPlays(second.engine, second.patcher, old);

    second.project.registry.remove(addr('domain.main'));
    await tester.pumpAndSettle();
    final play = inCell(old, 0, ClipSlot.launchKey);
    expect(tester.widget<SlotButton>(play).onPressed, isNull);
    final gone = inColumn(old, find.text('main is gone'));
    expect(gone, findsOneWidget);
    final paragraph = tester.renderObject<RenderParagraph>(
      find.descendant(of: gone, matching: find.byType(RichText)),
    );
    expect(paragraph.didExceedMaxLines, isFalse, reason: 'it fits');

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(play));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('The time domain domain.main is gone'),
      findsOneWidget,
    );
    await mouse.moveTo(Offset.zero);
    await mouse.removePointer();
    await tester.pumpAndSettle();

    final domains = inColumn(old, find.byType(TrackDomainPicker));
    await tester.tap(domains);
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: domains, matching: find.text('drum')).last,
    );
    await tester.pumpAndSettle();
    expect(gone, findsNothing);
    await expectPlays(
      second.engine,
      second.patcher,
      old,
      domain: 'domain.drum',
    );

    expect(tester.takeException(), isNull);
    await second.close();
  });
}
