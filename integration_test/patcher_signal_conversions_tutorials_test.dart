import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phi/app.dart';
import 'package:phi/design/widgets/patcher/patch_level_meter.dart';
import 'package:phi/design/widgets/patcher/patch_message_box.dart';
import 'package:phi/design/widgets/patcher/patch_note_box.dart';
import 'package:phi/design/widgets/patcher/patch_scope_screen.dart';
import 'package:phi/design/widgets/patcher/patch_signal_number_box.dart';
import 'package:phi/design/widgets/patcher/patch_toggle_square.dart';
import 'package:phi/domain/project/app_settings/app_settings_controller.dart';
import 'package:phi/domain/project/lifecycle/project_controller.dart';
import 'package:phi/domain/project/registry_kinds.dart';
import 'package:phi/domain/project/registry_seed.dart';
import 'package:phi/domain/project/store/registry_codecs.dart';
import 'package:phi/domain/session/session_state.dart';
import 'package:phi/engine/bridge/patch_object_descriptor.dart';
import 'package:phi/engine/bridge/real_patcher_gateway.dart';
import 'package:phi/engine/engine.dart';
import 'package:phi/shell/left_rail/rail_button.dart';
import 'package:phi/shell/left_rail/surface_id.dart';
import 'package:phi/surfaces/patcher/palette/patcher_palette.dart';
import 'package:phi/surfaces/patcher/palette/patcher_palette_tab.dart';
import 'package:phi/surfaces/patcher/patcher_node_view.dart';
import 'package:phi/surfaces/patcher/tutorial/patch_tutorial_bar.dart';
import 'package:phi/surfaces/patcher/tutorial/patch_tutorial_browser.dart';
import 'package:yse/yse.dart';

import '../test/domain/project/test_doubles/fake_app_settings_store.dart';
import '../test/domain/project/test_doubles/fake_journal_store.dart';
import '../test/domain/project/test_doubles/fake_project_directory_picker.dart';
import '../test/domain/project/test_doubles/fake_project_store.dart';
import '../test/engine/test_doubles/fake_midi_gateway.dart';
import '../test/engine/test_doubles/fake_yse_gateway.dart';
import '../test/engine/test_support/wall_clock_wait.dart';
import '../test/surfaces/patcher/test_support/bring_into_view.dart';
import '../test/surfaces/patcher/test_support/open_tutorial_by_search.dart';

/// End-to-end proof of the **signal conversion tutorials** (issue #619, the
/// objects libYSE 3.2 added: `~mtof`, `~ftom`, `~dbtoa`, `~atodb`,
/// `~mstosamps`, `~sampstoms`, `~cartopol` and `~poltocar`) through
/// the real [PhiApp]: real rail navigation, fonts and layout, the real asset
/// bundle and the real patcher engine ([RealPatcherGateway] on an offline
/// libyse session). Only the audio device and MIDI are fakes.
///
/// Every tutorial is opened from the palette's Tutorials tab, under the math
/// heading, by searching for each type it covers. The test checks that the
/// notes render, the scopes and signal number boxes draw, and nothing
/// overlaps, then plays the patches with real taps: a tutorial is mounted on
/// the offline session's master bus, so rendering a few blocks and reading
/// the tutorial's signal number boxes and scopes, or the master meter, tells
/// whether the user would see and hear what the notes promise.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Finder railFor(SurfaceId id) =>
      find.byWidgetPredicate((w) => w is RailButton && w.label == id.label);

  testWidgets('patcher: every signal conversion tutorial opens from the '
      'Tutorials tab and works the way its notes say', (tester) async {
    System.instance
      ..requestedSampleRate = 48000
      ..initOffline();
    addTearDown(System.instance.close);

    final store = FakeProjectStore(codecs: defaultEntityCodecs());
    final yse = FakeYseGateway();
    final gateway = RealPatcherGateway();
    final engine = PhiEngine(
      yse,
      patcherGateway: gateway,
      midiGateway: FakeMidiGateway(),
      telemetryInterval: const Duration(milliseconds: 20),
    );
    final session = SessionState();
    final appSettings = AppSettingsController(FakeAppSettingsStore());
    final project = ProjectController(
      session: session,
      settings: appSettings,
      storeFactory: (_) => store,
      journalStoreFactory: (_) => FakeJournalStore(),
      seedRegistry: seedDefaultProject,
      autosaveIntervalOverride: const Duration(hours: 1),
    );

    await tester.binding.setSurfaceSize(const Size(1600, 1100));
    await tester.pumpWidget(
      PhiApp(
        engine: engine,
        session: session,
        projectController: project,
        directoryPicker: FakeProjectDirectoryPicker(
          newLocationPath: '/projects/signal-conversions.phi',
        ),
        autoStartProject: true,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(railFor(SurfaceId.patcher));
    await tester.pumpAndSettle();
    // The first visit leaves the new project's empty patch empty and stopped
    // (#523): nothing is mounted, and master stays silent, so the meter below
    // hears only the tutorials.
    expect(engine.patcher.graph.nodes, isEmpty);
    expect(gateway.isSourceReady(engine.patcher.instanceId), isFalse);

    await tester.tap(
      find.byKey(PatcherPalette.tabKey(PatcherPaletteTab.tutorials)),
    );
    await tester.pumpAndSettle();

    // The signal conversion objects sit under the math heading.
    await searchTutorials(tester, '~mstosamps');
    expect(
      find.descendant(
        of: find.byType(PatchTutorialBrowser),
        matching: find.text(
          PatcherPalette.categoryLabel(PatchObjectCategory.math),
        ),
      ),
      findsOneWidget,
    );
    expect(
      find.byKey(PatchTutorialBrowser.entryKey('~mstosamps')),
      findsOneWidget,
    );

    final library = engine.patchLibrary;
    final patchCount = project.registry
        .childrenOfKind(RegistryKinds.patch)
        .length;

    // ── Listening on master ─────────────────────────────────────────────────
    List<double> peaks(int blocks) => [
      for (var i = 0; i < blocks; i++)
        (() {
          System.instance
            ..renderOffline(1)
            ..update();
          return Channel.master.peakLinearPost();
        })(),
    ];
    double loudness([int blocks = 200]) => peaks(blocks).reduce(math.max);
    double level() {
      loudness(100);
      return loudness(100);
    }

    int blockAt(double ms) => (ms * 48 / System.blockSize).floor();
    // A patch reaches each side of the master at √½ of its level.
    const panned = math.sqrt1_2;

    // ── Opening a tutorial ──────────────────────────────────────────────────
    // Opens [type]'s tutorial from the browser and checks the banner, the
    // slug, the notes and the layout. Returns a lookup of objects by type and
    // position.
    Future<int Function(String, double, double)> open(
      String type, {
      required String slug,
      required int notes,
      required String heading,
      int meters = 0,
      int scopes = 0,
      int numbers = 0,
    }) async {
      await openTutorialBySearch(tester, type);
      final tutorial = library.tutorial;
      expect(tutorial, isNotNull, reason: type);
      expect(tutorial!.slug, slug);
      expect(find.byKey(PatchTutorialBar.bannerKey), findsOneWidget);
      expect(find.byType(PatchNoteBox), findsNWidgets(notes), reason: slug);
      expect(
        find.textContaining(heading, findRichText: true),
        findsOneWidget,
        reason: '$slug title note',
      );
      expect(find.byType(PatchLevelMeter), findsNWidgets(meters));
      expect(find.byType(PatchScopeScreen), findsNWidgets(scopes));
      expect(find.byType(PatchSignalNumberBox), findsNWidgets(numbers));
      // Laid out legibly in the real font: no note or object overlaps
      // another one on the canvas.
      final boxes = [
        for (final e in find.byType(PatcherNodeView).evaluate())
          (
            tester.widget<PatcherNodeView>(find.byWidget(e.widget)).node,
            tester.getRect(find.byWidget(e.widget)),
          ),
      ];
      final overlaps = [
        for (var i = 0; i < boxes.length; i++)
          for (var j = i + 1; j < boxes.length; j++)
            if (boxes[i].$2.overlaps(boxes[j].$2))
              '${boxes[i].$1.type} ${boxes[i].$2} / '
                  '${boxes[j].$1.type} ${boxes[j].$2}',
      ];
      expect(overlaps, isEmpty, reason: '$slug: overlapping nodes');
      // libyse sets the new sound up on a worker thread, in wall-clock time,
      // while an offline render runs far ahead of real time. Render with real
      // pauses until the sound is in the mix (#525).
      await waitUntilAsync(
        () => gateway.isSourceReady(tutorial.instanceId),
        step: () => System.instance
          ..renderOffline(1)
          ..update(),
      );
      expect(
        gateway.isSourceReady(tutorial.instanceId),
        isTrue,
        reason: '$slug joined the mix',
      );
      loudness(20);
      final graph = gateway.enumerate(tutorial.instanceId);
      return (String t, double x, double y) => graph.objects
          .firstWhere((o) => o.type == t && o.position == Offset(x, y))
          .handleId;
    }

    int inst() => library.tutorial!.instanceId;

    // A section below the fold is panned into view first (#650).
    Future<void> tap(Finder f) async {
      expect(f, findsOneWidget);
      await bringIntoView(tester, f);
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    Future<void> close() async {
      await tap(find.byKey(PatchTutorialBar.closeKey));
      expect(gateway.isSourceReady(engine.patcher.instanceId), isFalse);
    }

    Finder nodeAt(String type, double x, double y) => find.byWidgetPredicate(
      (w) =>
          w is PatcherNodeView &&
          w.node.type == type &&
          w.node.position == Offset(x, y),
    );
    Finder toggleAt(double x, double y) => find.descendant(
      of: nodeAt('.t', x, y),
      matching: find.byType(PatchToggleSquare),
    );
    Finder messageAt(double x, double y) => find.descendant(
      of: nodeAt('.m', x, y),
      matching: find.byType(PatchMessageBox),
    );
    // What a ~number shows.
    double shown(int id) => gateway.readSignalNumber(inst(), id)!.value;

    // What a float box or a message box shows.
    String gui(int id) => gateway.guiValue(inst(), id);

    // How many neighbouring points of a scope's trace rise, out of all of
    // them: a rising sawtooth's ramps make nearly all of them rise.
    double rising(int scope) {
      loudness(blockAt(100));
      final t = gateway.readScope(inst(), scope)!;
      var n = 0;
      for (var i = 1; i < t.points; i++) {
        if (t.second[i] > t.second[i - 1]) n++;
      }
      return n / (t.points - 1);
    }

    // Taps the message box at ([x], [y]) and reads [boxes] once the signal
    // number boxes, which update every 100 ms, have caught up.
    Future<List<double>> answers(double x, double y, List<int> boxes) async {
      await tap(messageAt(x, y));
      loudness(blockAt(150));
      return [for (final b in boxes) shown(b)];
    }

    Future<void> scopesDrawn() async {
      await tester.pump(const Duration(milliseconds: 100));
      for (final e in find.byType(PatchScopeScreen).evaluate()) {
        expect(
          (e.widget as PatchScopeScreen).trace,
          isNot(isEmpty),
          reason: 'the scope is drawn',
        );
      }
    }

    // Opens [type]'s tutorial and checks it is [slug], then closes it.
    Future<void> opensAs(
      String type,
      String slug, {
      required String heading,
      required int notes,
      required int numbers,
      required int scopes,
    }) async {
      await open(
        type,
        slug: slug,
        notes: notes,
        heading: heading,
        scopes: scopes,
        numbers: numbers,
      );
      await close();
    }

    // ── ~mtof ~ftom ─────────────────────────────────────────────────────────
    const pitch = 'Both tune equal temperament from a base frequency';
    var at = await open(
      '~mtof',
      slug: 'sig-mtof-ftom',
      notes: 3,
      heading: pitch,
      numbers: 6,
    );
    expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
    final tunings = [
      for (final x in [60.0, 170.0, 280.0, 390.0]) at('~number', x, 360),
    ];
    var got = await answers(390, 180, tunings); // 81
    for (final (i, want) in [880.0, 864.0, 1479.9777, 80.6823].indexed) {
      expect(got[i], closeTo(want, 1e-3), reason: '81: $got');
    }
    final hz = at('~number', 330, 800);
    final heard = at('~number', 200, 860);
    await tap(toggleAt(60, 440));
    expect(level(), closeTo(0.2 * panned, 0.003), reason: 'note 69');
    expect(shown(hz), closeTo(440, 1e-3));
    await tap(messageAt(200, 440)); // 57 500
    loudness(blockAt(700));
    expect(shown(hz), closeTo(220, 1e-3), reason: 'an octave down');
    expect(shown(heard), closeTo(57, 1e-3));
    await tap(messageAt(200, 680)); // base 415
    loudness(blockAt(150));
    expect(shown(hz), closeTo(207.5, 1e-3), reason: 'a semitone lower');
    expect(shown(heard), closeTo(55.99, 0.02), reason: '~ftom counts from 440');
    await tap(messageAt(310, 680)); // base 440
    await tap(messageAt(310, 440)); // 69 500
    loudness(blockAt(700));
    await tap(messageAt(420, 500)); // 2
    final wobble = <double>[];
    for (var i = 0; i < 30; i++) {
      loudness(blockAt(100));
      wobble.add(shown(heard));
    }
    expect(wobble.reduce(math.max), closeTo(71, 0.02), reason: 'vibrato');
    expect(wobble.reduce(math.min), inInclusiveRange(66.99, 67.4));
    expect(level(), closeTo(0.2 * panned, 0.003));
    await tap(toggleAt(60, 440));
    loudness(blockAt(100));
    expect(loudness(), lessThan(1e-4));
    await close();
    await opensAs(
      '~ftom',
      'sig-mtof-ftom',
      heading: pitch,
      notes: 3,
      numbers: 6,
      scopes: 0,
    );

    // ── ~dbtoa ~atodb ───────────────────────────────────────────────────────
    const decibels = 'They count from full scale';
    at = await open(
      '~dbtoa',
      slug: 'sig-dbtoa-atodb',
      notes: 4,
      heading: decibels,
      numbers: 6,
    );
    expect(loudness(), lessThan(1e-4), reason: 'the toggles start off');
    got = await answers(170, 180, [
      at('~number', 60, 360),
      at('~number', 200, 360),
    ]); // -6
    expect(got[0], closeTo(0.501187, 1e-5));
    expect(got[1], closeTo(-6, 1e-4));
    expect(
      double.parse(gui(at('.f', 330, 360))),
      closeTo(0.501187, 1e-5),
      reason: '.dbtoa of 94',
    );
    final fadeDb = at('~number', 330, 500);
    await tap(toggleAt(60, 440));
    expect(level(), closeTo(0.001 * 0.2 * panned, 1e-5), reason: '-60 dB');
    await tap(messageAt(200, 440)); // -60 0 0 4000
    loudness(blockAt(2000));
    expect(shown(fadeDb), closeTo(-30, 1.6), reason: 'halfway in dB');
    loudness(blockAt(2300));
    expect(shown(fadeDb), closeTo(0, 1e-4));
    expect(shown(at('~number', 200, 800)), closeTo(-3.01, 0.05));
    expect(level(), closeTo(0.2 * panned, 0.003));
    await tap(toggleAt(60, 440));
    loudness(blockAt(100));
    expect(loudness(), lessThan(1e-4));
    final linDb = at('~number', 200, 1040);
    await tap(toggleAt(60, 860));
    await tap(messageAt(200, 860)); // 0 0 1 4000
    loudness(blockAt(2000));
    expect(shown(linDb), closeTo(-6, 0.8), reason: '-6 dB halfway');
    loudness(blockAt(2300));
    expect(level(), closeTo(0.2 * panned, 0.003));
    await tap(toggleAt(60, 860));
    loudness(blockAt(100));
    expect(loudness(), lessThan(1e-4));
    await close();
    await opensAs(
      '~atodb',
      'sig-dbtoa-atodb',
      heading: decibels,
      notes: 4,
      numbers: 6,
      scopes: 0,
    );

    // ── ~mstosamps ~sampstoms ───────────────────────────────────────────────
    const samples = 'the right outlet is the control version';
    at = await open(
      '~mstosamps',
      slug: 'mstosamps-sampstoms',
      notes: 5,
      heading: samples,
      numbers: 3,
    );
    expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
    await tap(messageAt(390, 180)); // 1000
    expect(double.parse(gui(at('.f', 200, 300))), 48000, reason: 'at once');
    loudness(blockAt(150));
    expect(shown(at('~number', 60, 300)), closeTo(48000, 1e-3));
    await tap(messageAt(170, 380)); // 441
    expect(double.parse(gui(at('.f', 200, 500))), closeTo(9.1875, 1e-4));
    await tap(messageAt(60, 580)); // 10 20 50
    await tester.pump(const Duration(milliseconds: 100));
    expect(gui(at('.m', 60, 700)), '480. 960. 2400.');
    expect(
      find.descendant(
        of: nodeAt('.m', 60, 700),
        matching: find.textContaining('960', findRichText: true),
      ),
      findsOneWidget,
      reason: 'the message box shows the list',
    );
    final delay = at('~number', 330, 980);
    await tap(toggleAt(60, 800));
    final swept = <double>[];
    final heardDelay = <double>[];
    for (var i = 0; i < 40; i++) {
      heardDelay.addAll(peaks(blockAt(100)));
      swept.add(shown(delay));
    }
    expect(swept.reduce(math.min), closeTo(48, 2), reason: '1 ms');
    expect(swept.reduce(math.max), closeTo(240, 2), reason: '5 ms');
    expect(heardDelay.reduce(math.max), inInclusiveRange(0.15 * panned, 0.2));
    await tap(toggleAt(60, 800));
    loudness(blockAt(100));
    expect(loudness(), lessThan(1e-4));
    await close();
    await opensAs(
      '~sampstoms',
      'mstosamps-sampstoms',
      heading: samples,
      notes: 5,
      numbers: 3,
      scopes: 0,
    );

    // ── ~cartopol ~poltocar ─────────────────────────────────────────────────
    const polar = 'both inlets count at once';
    at = await open(
      '~cartopol',
      slug: 'sig-cartopol-poltocar',
      notes: 3,
      heading: polar,
      scopes: 1,
      numbers: 4,
    );
    expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
    final point = [
      for (final y in [360.0, 480.0])
        for (final x in [60.0, 200.0]) at('~number', x, y),
    ];
    await tap(messageAt(280, 180)); // x -1
    got = await answers(60, 240, point); // y 1, no new x needed
    for (final (i, want) in [math.sqrt2, 3 * math.pi / 4, -1.0, 1.0].indexed) {
      expect(got[i], closeTo(want, 1e-4), reason: '(-1, 1): $got');
    }
    final spectrum = at('~scope', 330, 860);
    await tap(toggleAt(60, 560));
    expect(level(), closeTo(0.99 * 0.1 * panned, 0.003), reason: 'the saw');
    expect(rising(spectrum), greaterThan(0.9));
    await tap(messageAt(310, 560)); // 0
    expect(level(), closeTo(3.16 * 0.1 * panned, 0.02), reason: 'peaks');
    await tap(messageAt(420, 560)); // -1
    expect(rising(spectrum), lessThan(0.1), reason: 'the sawtooth falls');
    expect(level(), closeTo(0.99 * 0.1 * panned, 0.003));
    await scopesDrawn();
    await tap(toggleAt(60, 560));
    loudness(blockAt(100));
    expect(loudness(), lessThan(1e-4));
    await close();
    await opensAs(
      '~poltocar',
      'sig-cartopol-poltocar',
      heading: polar,
      notes: 3,
      numbers: 4,
      scopes: 1,
    );

    expect(library.tutorial, isNull);
    expect(
      project.registry.childrenOfKind(RegistryKinds.patch).length,
      patchCount,
      reason: 'opening tutorials never touches the project',
    );

    await tester.pumpWidget(const SizedBox());
    await engine.dispose();
    await yse.dispose();
    project.dispose();
    appSettings.dispose();
    session.dispose();
    await tester.binding.setSurfaceSize(null);
  });
}
