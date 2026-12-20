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
import 'package:phi/domain/patcher/display/patch_scope_trace.dart';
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

/// End-to-end proof of the **signal bit and lo-fi tutorials** (issue #620, the
/// objects libYSE 3.2 added: `~bitand`, `~bitor`, `~bitxor`, `~bitnot`,
/// `~bitshift`, `~bitsafe`, `~degrade`, `~downsamp` and `~overdrive`) through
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

  testWidgets('patcher: every signal bit and lo-fi tutorial opens from the '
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
          newLocationPath: '/projects/signal-bits.phi',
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

    // The signal bit and lo-fi objects sit under the math heading.
    await searchTutorials(tester, '~degrade');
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
      find.byKey(PatchTutorialBrowser.entryKey('~degrade')),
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

    // A fresh trace off a scope.
    PatchScopeTrace trace(int scope) {
      loudness(blockAt(100));
      return gateway.readScope(inst(), scope)!;
    }

    // The levels a trace sits at.
    Set<double> levels(PatchScopeTrace t) => {...t.first, ...t.second};

    // How many points in a row, on average, a trace holds one value: a
    // `~scope 2 256` point is two samples.
    double held(PatchScopeTrace t) {
      var changes = 0;
      for (var i = 1; i < t.points; i++) {
        if (t.second[i] != t.second[i - 1]) changes++;
      }
      return (t.points - 1) / math.max(1, changes);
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

    // ── ~degrade ~downsamp ──────────────────────────────────────────────────
    const lofi = 'is a bitcrusher: it takes a new sample';
    var at = await open(
      '~degrade',
      slug: 'degrade-downsamp',
      notes: 3,
      heading: lofi,
      scopes: 2,
      numbers: 1,
    );
    expect(loudness(), lessThan(1e-4), reason: 'the toggles start off');
    final crushed = at('~scope', 330, 300);
    await tap(toggleAt(60, 180));
    expect(level(), closeTo(0.2 * panned, 0.003), reason: 'the sine');
    expect(levels(trace(crushed)).length, greaterThan(200), reason: 'smooth');
    await tap(messageAt(390, 240)); // 4 bits
    var t = trace(crushed);
    expect(levels(t).length, inInclusiveRange(15, 17), reason: 'stairs');
    for (final v in levels(t)) {
      expect((v * 8 - (v * 8).round()).abs(), lessThan(1e-3), reason: '$v');
    }
    await tap(messageAt(500, 240)); // 2 bits
    expect(levels(trace(crushed)), {-1.0, -0.5, 0.0, 0.5}, reason: '2 bits');
    await tap(messageAt(170, 240)); // 24
    await tap(messageAt(390, 180)); // 0.1: every tenth sample
    expect(held(trace(crushed)), closeTo(5, 0.2));
    expect(level(), closeTo(0.2 * panned, 0.01));
    await scopesDrawn();
    await tap(messageAt(170, 180)); // 1
    await tap(toggleAt(60, 180));
    loudness(blockAt(100));
    expect(loudness(), lessThan(1e-4));
    final held16 = at('~scope', 330, 740);
    await tap(toggleAt(60, 560));
    expect(level(), closeTo(0.2 * panned, 0.003));
    await tap(messageAt(390, 560)); // 16
    expect(held(trace(held16)), closeTo(8, 0.8), reason: '16 samples');
    await tap(messageAt(200, 620)); // 1 0 50 4000
    loudness(blockAt(4300));
    expect(shown(at('~number', 330, 680)), closeTo(50, 1e-3));
    expect(held(trace(held16)), closeTo(25, 2.5), reason: '50 samples');
    await tap(toggleAt(60, 560));
    loudness(blockAt(100));
    expect(loudness(), lessThan(1e-4));
    await close();
    await opensAs(
      '~downsamp',
      'degrade-downsamp',
      heading: lofi,
      notes: 3,
      numbers: 1,
      scopes: 2,
    );

    // ── ~overdrive ──────────────────────────────────────────────────────────
    const soft = 'drives a signal into -1 to 1';
    at = await open(
      '~overdrive',
      slug: 'overdrive',
      notes: 3,
      heading: soft,
      scopes: 1,
      numbers: 6,
    );
    expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
    var got = await answers(170, 180, [
      for (final x in [60.0, 190.0, 320.0, 450.0]) at('~number', x, 360),
    ]); // 0.5
    for (final (i, want) in [0.5, 0.75, 0.9375, 0.9990234].indexed) {
      expect(got[i], closeTo(want, 1e-4), reason: '0.5: $got');
    }
    final rms = at('~number', 200, 740);
    await tap(toggleAt(60, 440));
    expect(level(), closeTo(0.2 * panned, 0.003), reason: 'clean');
    expect(shown(rms), closeTo(0.71, 0.005));
    await tap(messageAt(500, 440)); // 10
    expect(level(), closeTo(0.2 * panned, 0.003), reason: 'peak still 1');
    expect(shown(rms), closeTo(0.96, 0.005), reason: 'nearly square');
    await scopesDrawn();
    await tap(messageAt(170, 500)); // 0.5
    loudness(blockAt(250));
    expect(shown(rms), closeTo(0.56, 0.005), reason: 'thin points');
    await tap(messageAt(280, 500)); // 1 0 10 4000
    loudness(blockAt(2000));
    expect(shown(at('~number', 330, 560)), closeTo(5.5, 0.4), reason: 'half');
    loudness(blockAt(2300));
    expect(shown(rms), closeTo(0.96, 0.005));
    await tap(toggleAt(60, 440));
    loudness(blockAt(100));
    expect(loudness(), lessThan(1e-4));
    await close();

    // ── ~bitand ~bitor ~bitxor ~bitnot ──────────────────────────────────────
    const bitwise = "These work on each sample's 32 bits";
    at = await open(
      '~bitand',
      slug: 'signal-bitwise',
      notes: 4,
      heading: bitwise,
      scopes: 3,
      numbers: 5,
    );
    expect(loudness(), lessThan(1e-4), reason: 'the toggles start off');
    got = await answers(170, 180, [
      for (final x in [60.0, 170.0, 280.0, 390.0, 500.0]) at('~number', x, 360),
    ]); // 12.7
    for (final (i, want) in [8.0, 14.0, 6.0, -13.0, -0.353125].indexed) {
      expect(got[i], closeTo(want, 1e-5), reason: '12.7: $got');
    }
    final masked = at('~scope', 330, 500);
    await tap(toggleAt(60, 440));
    expect(level(), closeTo(0.2 * panned, 0.003));
    await tap(messageAt(500, 440)); // -8388608
    final powers = levels(trace(masked));
    expect(powers, containsAll([0.5, 0.25, 0.125, -0.5, -0.25]));
    for (final v in powers.where((v) => v != 0)) {
      final log2 = math.log(v.abs()) / math.ln2;
      expect(log2, closeTo(log2.roundToDouble(), 1e-6), reason: '$v');
    }
    await scopesDrawn();
    await tap(messageAt(170, 440)); // -1
    await tap(toggleAt(60, 440));
    final xored = at('~scope', 330, 1000);
    await tap(toggleAt(60, 820));
    expect(level(), closeTo(0.5 * 0.2 * panned, 0.003), reason: 'half');
    await tap(messageAt(280, 820)); // 4194304
    t = trace(xored);
    var jumps = 0;
    for (var i = 1; i < t.points; i++) {
      if ((t.second[i] - t.second[i - 1]).abs() > 0.1) jumps++;
    }
    expect(jumps, greaterThan(10), reason: 'a glitch');
    await tap(toggleAt(60, 880));
    expect(level(), lessThan(2 * 0.2 * panned), reason: 'both under 1');
    await tap(messageAt(170, 820)); // 0
    await tap(toggleAt(60, 820));
    await tap(toggleAt(60, 880));
    loudness(blockAt(100));
    expect(loudness(), lessThan(1e-4));
    await close();
    for (final type in ['~bitor', '~bitxor', '~bitnot']) {
      await opensAs(
        type,
        'signal-bitwise',
        heading: bitwise,
        notes: 4,
        numbers: 5,
        scopes: 3,
      );
    }

    // ── ~bitshift ───────────────────────────────────────────────────────────
    const shifts = "moves each sample's bits left";
    at = await open(
      '~bitshift',
      slug: 'bitshift',
      notes: 3,
      heading: shifts,
      scopes: 1,
      numbers: 4,
    );
    expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
    got = await answers(280, 180, [
      for (final x in [60.0, 190.0]) at('~number', x, 360),
    ]); // -5
    expect(got, [-10, -2], reason: 'doubled, and a quarter rounded down');
    final shifted = at('~scope', 330, 760);
    await tap(toggleAt(60, 440));
    expect(level(), closeTo(0.2 * panned, 0.003));
    await tap(messageAt(420, 440)); // 3: 4 bits
    t = trace(shifted);
    expect(levels(t).length, 16, reason: 'steps of 1/8 from -1 to 0.875');
    expect(level(), closeTo(0.2 * panned, 0.003));
    await scopesDrawn();
    await tap(messageAt(200, 440)); // 1
    await tap(toggleAt(60, 440));
    loudness(blockAt(100));
    expect(loudness(), lessThan(1e-4));
    await close();

    // ── ~bitsafe ────────────────────────────────────────────────────────────
    const safe = 'passes every sample on, except NaN';
    at = await open(
      '~bitsafe',
      slug: 'bitsafe',
      notes: 3,
      heading: safe,
      numbers: 7,
    );
    expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
    got = await answers(280, 180, [
      at('~number', 60, 360),
      at('~number', 170, 420),
      at('~number', 450, 480),
      at('~number', 170, 600),
      at('~number', 330, 660),
    ]); // 1e20
    expect(got, [0, 1, 0, 1, 0], reason: 'infinity and NaN, then 0');
    await tap(toggleAt(60, 740));
    expect(level(), closeTo(0.2 * panned, 0.003), reason: 'the tone');
    await tap(messageAt(200, 740)); // 1e20
    expect(loudness(blockAt(300)), 0, reason: 'silence, not infinity');
    expect(shown(at('~number', 200, 980)), 1, reason: 'infinite before');
    await tap(messageAt(310, 740)); // 0
    expect(level(), closeTo(0.2 * panned, 0.003), reason: 'the tone again');
    await tap(toggleAt(60, 740));
    loudness(blockAt(100));
    expect(loudness(), lessThan(1e-4));
    await close();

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
