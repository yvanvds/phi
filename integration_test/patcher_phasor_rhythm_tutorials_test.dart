import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phi/app.dart';
import 'package:phi/design/widgets/patcher/patch_bang_square.dart';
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

/// End-to-end proof of the **phasor rhythm and signal sequencing tutorials**
/// (issue #580, the phasor-driven clocks and sequencers libYSE 3.2 added)
/// through the real [PhiApp]: real
/// rail navigation, fonts and layout, the real asset bundle and the real
/// patcher engine ([RealPatcherGateway] on an offline libyse session). Only
/// the audio device and MIDI are fakes.
///
/// Every tutorial is opened from the palette's Tutorials tab by searching for
/// each type it covers: the clocks sit under the oscillators heading, `~count`
/// under timing, `~seq` and `~techno` under sequencing. The test checks that
/// the notes render, the scopes and signal number boxes draw, and nothing
/// overlaps, then plays the patches with real taps and listens on master: a
/// tutorial is mounted on the offline session's master bus, so rendering a few
/// blocks and reading the master meter tells whether the user would hear what
/// the notes promise. Most of these patches make each ramp a note, so a rhythm
/// is the blocks where the sound sets in again.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Finder railFor(SurfaceId id) =>
      find.byWidgetPredicate((w) => w is RailButton && w.label == id.label);

  testWidgets('patcher: every phasor rhythm and sequencing tutorial opens from '
      'the Tutorials tab and sounds on master the way its notes say', (
    tester,
  ) async {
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
          newLocationPath: '/projects/rhythm.phi',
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

    // The clocks sit under the oscillators heading, ~count under timing, the
    // sequencers under sequencing.
    for (final (type, category) in [
      ('~rate', PatchObjectCategory.oscillator),
      ('~count', PatchObjectCategory.time),
      ('~techno', PatchObjectCategory.sequence),
    ]) {
      await searchTutorials(tester, type);
      expect(
        find.descendant(
          of: find.byType(PatchTutorialBrowser),
          matching: find.text(PatcherPalette.categoryLabel(category)),
        ),
        findsOneWidget,
        reason: type,
      );
      expect(find.byKey(PatchTutorialBrowser.entryKey(type)), findsOneWidget);
    }

    final library = engine.patchLibrary;
    final patchCount = project.registry
        .childrenOfKind(RegistryKinds.patch)
        .length;

    // ── Listening on master ─────────────────────────────────────────────────
    // The per-block peak, held over two blocks unless [hold] is false: a low
    // note's peak swings from block to block when its period is longer than a
    // block.
    List<double> peaks(int blocks, {bool hold = true}) {
      final raw = [
        for (var i = 0; i < blocks; i++)
          (() {
            System.instance
              ..renderOffline(1)
              ..update();
            return Channel.master.peakLinearPost();
          })(),
      ];
      if (!hold) return raw;
      return [
        for (var i = 0; i < raw.length; i++)
          i == 0 ? raw[0] : math.max(raw[i], raw[i - 1]),
      ];
    }

    double loudness([int blocks = 200]) => peaks(blocks).reduce(math.max);
    int blockAt(double ms) => (ms * 48 / System.blockSize).floor();
    double blocksPer(double ms) => ms * 48 / System.blockSize;

    // The blocks where the sound sets in again: rising past [rise] of the
    // loudest within 16 blocks of being below [quiet] of it.
    List<int> onsets(
      List<double> p, {
      double rise = 1 / 4,
      double quiet = 1 / 8,
    }) {
      final top = p.reduce(math.max);
      return [
        for (var i = 16; i < p.length; i++)
          if (p[i] > top * rise &&
              p[i - 1] <= top * rise &&
              p.sublist(i - 16, i).reduce(math.min) < top * quiet)
            i,
      ];
    }

    List<int> gaps(List<int> o) => [
      for (var i = 1; i < o.length; i++) o[i] - o[i - 1],
    ];
    // Edges a few milliseconds long ([sharp]) dip for a block or two, which
    // the raw per-block peak shows only part of the way down.
    double period(int blocks, {bool sharp = false}) {
      final o = sharp
          ? onsets(peaks(blocks, hold: false), rise: 3 / 4, quiet: 1 / 2)
          : onsets(peaks(blocks));
      expect(o.length, greaterThan(2), reason: 'a steady rhythm');
      return (o.last - o.first) / (o.length - 1);
    }

    int wraps(List<double> xs) => [
      for (var i = 0; i + 1 < xs.length; i++)
        if (xs[i + 1] < xs[i] - 0.5) i,
    ].length;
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
    Finder buttonAt(double x, double y) => find.descendant(
      of: nodeAt('.b', x, y),
      matching: find.byType(PatchBangSquare),
    );

    double shown(int number) => gateway.readSignalNumber(inst(), number)!.value;
    ({List<double> min, List<double> max}) trace(int scope, [int blocks = 30]) {
      loudness(blocks);
      final t = gateway.readScope(inst(), scope)!;
      expect(t.isEmpty, isFalse, reason: 'the scope drew a trace');
      return (min: t.first.toList(), max: t.second.toList());
    }

    // Jumps a ~phasor to phase 0 at the next block.
    void restart(int phasor) => gateway.sendFloat(inst(), phasor, 1, 0);

    // A tap can take a while to land: the bang reaches the engine during the
    // pump, while the offline session waits. The first loud block is the
    // start.
    Future<List<double>> tapAndListen(
      Finder f,
      int blocks, {
      double floor = 1e-3,
    }) async {
      await tap(f);
      final p = peaks(blocks + 20);
      final start = p.indexWhere((v) => v > floor);
      expect(start, isNonNegative, reason: 'it sounds');
      return p.sublist(start, start + blocks);
    }

    // ── ~rate ───────────────────────────────────────────────────────────────
    var at = await open(
      '~rate',
      slug: 'rate',
      notes: 5,
      heading: 'A ~rate follows a ramp from 0 to 1',
      scopes: 1,
    );
    expect(loudness(), lessThan(1e-4), reason: 'both toggles start off');
    await tap(toggleAt(250, 380));
    expect(period(blockAt(2000)), closeTo(blocksPer(250), 1));
    expect(
      wraps(trace(at('~scope', 200, 520), blockAt(1100)).max),
      inInclusiveRange(3, 4),
      reason: 'four ramps a second on the scope',
    );
    await tap(messageAt(310, 200)); // 0.5
    loudness(blockAt(1100));
    expect(period(blockAt(3000)), closeTo(blocksPer(500), 1));
    await tap(toggleAt(250, 380));
    await tap(toggleAt(590, 380));
    expect(period(blockAt(4000)), closeTo(blocksPer(1000), 1));
    await tap(toggleAt(590, 380));
    await close();

    // ── ~subdiv ─────────────────────────────────────────────────────────────
    at = await open(
      '~subdiv',
      slug: 'subdiv',
      notes: 4,
      heading: 'A ~subdiv follows a ramp from 0 to 1',
      scopes: 1,
      numbers: 1,
    );
    expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
    await tap(toggleAt(250, 500));
    expect(period(blockAt(4000)), closeTo(blocksPer(500), 1));
    await tap(messageAt(310, 140)); // 3
    expect(period(blockAt(4000)), closeTo(blocksPer(2000 / 3), 1));
    await tap(messageAt(200, 140)); // 4
    await tap(messageAt(200, 200)); // pattern 1 1 2
    loudness(blockAt(2100));
    final uneven = gaps(onsets(peaks(blockAt(6000))));
    expect(uneven.where((g) => (g - blocksPer(1000)).abs() <= 1), isNotEmpty);
    expect(uneven.where((g) => (g - blocksPer(500)).abs() <= 1), isNotEmpty);
    final steps = <double>{};
    for (var i = 0; i < 30; i++) {
      loudness(blockAt(100));
      steps.add(shown(at('~number', 400, 320)));
    }
    expect(steps, {0, 1, 2});
    await tap(toggleAt(250, 500));
    await close();

    // ── ~swing / ~twist ─────────────────────────────────────────────────────
    at = await open(
      '~swing',
      slug: 'swing-twist',
      notes: 5,
      heading: 'Both follow a ramp from 0 to 1',
      scopes: 2,
    );
    expect(loudness(), lessThan(1e-4), reason: 'both toggles start off');
    await tap(toggleAt(250, 320));
    expect(period(blockAt(3000)), closeTo(blocksPer(500), 1));
    await tap(messageAt(420, 140)); // 0.75
    loudness(blockAt(1100));
    final dotted = gaps(onsets(peaks(blockAt(4000))));
    expect(dotted.length, greaterThan(4));
    for (final g in dotted) {
      expect(
        (g - blocksPer(250)).abs() <= 2 || (g - blocksPer(750)).abs() <= 2,
        isTrue,
        reason: 'a dotted pair: $dotted',
      );
    }
    await tap(toggleAt(250, 320));
    await tap(toggleAt(250, 720));
    await tap(messageAt(310, 480)); // 0.5
    restart(at('~phasor', 60, 480));
    final bunched = gaps(onsets(peaks(blockAt(2050))));
    expect(bunched, hasLength(7));
    for (var i = 1; i < bunched.length; i++) {
      expect(bunched[i], lessThan(bunched[i - 1]), reason: '$bunched');
    }
    await tap(toggleAt(250, 720));
    await close();
    await open(
      '~twist',
      slug: 'swing-twist',
      notes: 5,
      heading: 'Both follow',
      scopes: 2,
    );
    await close();

    // ── ~stepdiv / ~stepfun ─────────────────────────────────────────────────
    at = await open(
      '~stepdiv',
      slug: 'stepdiv-stepfun',
      notes: 5,
      heading: 'A ~stepdiv plays a fresh ramp',
      numbers: 2,
    );
    expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
    await tap(toggleAt(250, 440));
    await tap(messageAt(200, 140)); // pattern 2 1 1
    loudness(blockAt(2100));
    final threeSteps = gaps(onsets(peaks(blockAt(6000))));
    expect(threeSteps.length, greaterThan(3));
    for (final g in threeSteps) {
      expect(
        (g - blocksPer(500)).abs() <= 2 || (g - blocksPer(1000)).abs() <= 2,
        isTrue,
        reason: '$threeSteps',
      );
    }
    final pitches = <double>[];
    for (var i = 0; i < 20; i++) {
      loudness(blockAt(100));
      pitches.add(shown(at('~number', 250, 320)));
    }
    expect(pitches.reduce(math.min), inInclusiveRange(215, 240));
    expect(pitches.reduce(math.max), inInclusiveRange(410, 445));
    await tap(toggleAt(250, 440));
    loudness(blockAt(1000));
    await tap(messageAt(200, 600)); // pattern 100 100 200
    final free = await tapAndListen(buttonAt(60, 600), blockAt(1000));
    expect(onsets([...List.filled(16, 0.0), ...free]), hasLength(3));
    expect(free.sublist(blockAt(450)).reduce(math.max), lessThan(1e-4));
    await close();
    await open(
      '~stepfun',
      slug: 'stepdiv-stepfun',
      notes: 5,
      heading: 'A ~stepdiv',
      numbers: 2,
    );
    await close();

    // ── ~updown ─────────────────────────────────────────────────────────────
    at = await open(
      '~updown',
      slug: 'updown',
      notes: 4,
      heading: 'A ~updown is an envelope with edges of a fixed length',
      scopes: 1,
    );
    expect(loudness(), lessThan(1e-4), reason: 'both toggles start off');
    await tap(toggleAt(200, 320));
    expect(period(blockAt(2000), sharp: true), closeTo(blocksPer(250), 1));
    final full = loudness(100);
    expect(full, closeTo(0.1 * panned, 0.01));
    await tap(messageAt(420, 140)); // 12
    expect(
      period(blockAt(1000), sharp: true),
      closeTo(blocksPer(1000 / 12), 1),
    );
    await tap(messageAt(310, 200)); // down 200
    await tap(messageAt(420, 200)); // up 100
    loudness(blockAt(500));
    expect(loudness(100), closeTo(0.27 * full, 0.05 * full), reason: 'quiet');
    await tap(toggleAt(200, 320));
    loudness(blockAt(200));
    await tap(toggleAt(60, 480));
    var p = peaks(blockAt(400));
    expect(p.last, closeTo(full, 0.03 * full), reason: 'faded in');
    await tap(toggleAt(60, 480));
    p = peaks(blockAt(1200));
    expect(p.last, lessThan(1e-4), reason: 'faded out');
    await close();

    // ── ~sync ───────────────────────────────────────────────────────────────
    at = await open(
      '~sync',
      slug: 'sync',
      notes: 5,
      heading: 'A ~sync rises from 0 to 1 once a beat',
      numbers: 1,
    );
    expect(loudness(), lessThan(1e-4), reason: 'both toggles start off');
    double tempo(int id) => double.parse(gateway.guiValue(inst(), id));
    await tap(toggleAt(250, 320));
    expect(period(blockAt(3000)), closeTo(blocksPer(500), 1));
    await tap(messageAt(200, 140)); // bpm 90
    loudness(blockAt(500));
    expect(period(blockAt(3000)), closeTo(blocksPer(60000 / 90), 1));
    expect(tempo(at('.f', 440, 320)), 90);
    // Three taps 600 ms apart set 100 BPM.
    for (var i = 0; i < 3; i++) {
      await tap(buttonAt(60, 140));
      loudness(blockAt(600));
    }
    expect(tempo(at('.f', 440, 320)), closeTo(100, 1));
    expect(period(blockAt(3000)), closeTo(blocksPer(600), 1));
    await tap(toggleAt(250, 320));
    loudness(blockAt(200));
    // The lower toggle starts the domain clock and opens the note.
    await tap(toggleAt(60, 480));
    expect(period(blockAt(3000)), closeTo(blocksPer(500), 1));
    await tap(messageAt(200, 480)); // 90
    loudness(blockAt(1000));
    expect(period(blockAt(3000)), closeTo(blocksPer(60000 / 90), 1));
    await tap(toggleAt(60, 480));
    loudness(blockAt(300));
    expect(loudness(), lessThan(1e-4), reason: 'the clock stopped');
    await tap(messageAt(310, 480)); // 120
    await close();

    // ── ~count ──────────────────────────────────────────────────────────────
    at = await open(
      '~count',
      slug: 'count',
      notes: 4,
      heading: 'A ~count outputs a signal that goes up by 1 at every sample',
      scopes: 1,
      numbers: 2,
    );
    final count = at('~number', 60, 260);
    loudness(blockAt(300));
    expect(shown(count), 0, reason: 'waits at 0');
    await tap(buttonAt(60, 140));
    loudness(blockAt(300));
    final c0 = shown(count);
    loudness(blockAt(1000));
    expect(shown(count) - c0, closeTo(48000, 200), reason: 'one a sample');
    await tap(messageAt(200, 140)); // stop
    loudness(blockAt(300));
    expect(shown(count), 0);
    expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
    await tap(toggleAt(60, 380));
    expect(loudness(), closeTo(0.1 * panned, 0.002));
    final rounds = at('~number', 200, 500);
    double perSecond() {
      loudness(blockAt(200));
      final r = shown(rounds);
      loudness(blockAt(1000));
      return shown(rounds) - r;
    }

    expect(perSecond(), closeTo(480, 3));
    await tap(messageAt(310, 380)); // 120
    expect(perSecond(), closeTo(400, 3));
    await tap(toggleAt(60, 380));
    await close();

    // ── ~seq ────────────────────────────────────────────────────────────────
    at = await open(
      '~seq',
      slug: 'sig-seq',
      notes: 5,
      heading: 'A ~seq stores messages at positions in a cycle',
    );
    await tap(toggleAt(200, 620));
    expect(loudness(), lessThan(1e-4), reason: 'no events yet');
    for (final x in [200.0, 330.0, 460.0]) {
      await tap(messageAt(x, 140));
    }
    await tap(messageAt(200, 200)); // play 1
    final note = at('.i', 60, 380);
    final heard = <int>[];
    for (var i = 0; i < blockAt(2000); i++) {
      loudness(1);
      final n = int.parse(gateway.guiValue(inst(), note));
      if (heard.isEmpty || heard.last != n) heard.add(n);
    }
    expect(heard.toSet(), containsAll([60, 67, 64]));
    expect(loudness(), greaterThan(0.02));
    await tap(messageAt(200, 320)); // bang
    loudness(2);
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: messageAt(330, 380),
        matching: find.text('0 1 0 0 3 3'),
      ),
      findsOneWidget,
      reason: 'the state, shown in the box',
    );
    await tap(messageAt(310, 200)); // play 0
    loudness(blockAt(600));
    expect(loudness(), lessThan(1e-4), reason: 'the last note faded');
    await tap(toggleAt(200, 620));
    await close();

    // ── ~techno ─────────────────────────────────────────────────────────────
    at = await open(
      '~techno',
      slug: 'techno',
      notes: 5,
      heading: 'A ~techno is a step sequencer read by a phase',
      scopes: 1,
      numbers: 2,
    );
    expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
    // loadbang set up four steps with sharp attacks.
    final envelope = trace(at('~scope', 330, 460), blockAt(1100)).max;
    expect(
      [
        for (var i = 1; i < envelope.length; i++)
          if (envelope[i] > 0.95 && envelope[i - 1] <= 0.95) i,
      ].length,
      inInclusiveRange(3, 4),
    );
    await tap(toggleAt(200, 520));
    expect(loudness(), greaterThan(0.02));
    final hz = <double>{};
    for (var i = 0; i < 12; i++) {
      loudness(blockAt(100));
      hz.add(shown(at('~number', 200, 400)));
    }
    expect(hz, {110, 220, 165, 330});
    await tap(messageAt(200, 280)); // decay 1 4
    loudness(blockAt(1100));
    expect(
      trace(at('~scope', 330, 460), blockAt(1100)).max.reduce(math.min),
      lessThan(0.1),
      reason: 'step 1 dies away sooner',
    );
    await tap(toggleAt(200, 520));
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
