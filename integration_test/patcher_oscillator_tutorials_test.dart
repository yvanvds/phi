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

/// End-to-end proof of the **oscillator and envelope tutorials** (issue #579,
/// the signal generators libYSE 3.2 added) through the real [PhiApp]: real
/// rail navigation, fonts and layout, the real asset bundle and the real
/// patcher engine ([RealPatcherGateway] on an offline libyse session). Only
/// the audio device and MIDI are fakes.
///
/// Every tutorial is opened from the palette's Tutorials tab, under the
/// oscillators heading, by searching for each type it covers. The test checks
/// that the notes render, the scopes and signal number boxes draw, and nothing
/// overlaps, then plays the patches with real taps and listens on master: a
/// tutorial is mounted on the offline session's master bus, so rendering a few
/// blocks and reading the master meter tells whether the user would hear what
/// the notes promise. Shapes are read off the tutorials' own ~scope and
/// ~number objects.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Finder railFor(SurfaceId id) =>
      find.byWidgetPredicate((w) => w is RailButton && w.label == id.label);

  testWidgets('patcher: every oscillator and envelope tutorial opens from the '
      'Tutorials tab and sounds on master the way its notes say', (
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
          newLocationPath: '/projects/oscillators.phi',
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

    // The generators sit under the oscillators heading.
    await searchTutorials(tester, '~phasor');
    expect(
      find.descendant(
        of: find.byType(PatchTutorialBrowser),
        matching: find.text(
          PatcherPalette.categoryLabel(PatchObjectCategory.oscillator),
        ),
      ),
      findsOneWidget,
    );
    expect(
      find.byKey(PatchTutorialBrowser.entryKey('~phasor')),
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
    double mean(List<double> p) => p.reduce((a, b) => a + b) / p.length;
    double level([int blocks = 400]) {
      loudness(20);
      return mean(peaks(blocks));
    }

    int blockAt(double ms) => (ms * 48 / System.blockSize).floor();
    int argmax(List<double> p) {
      var best = 0;
      for (var i = 1; i < p.length; i++) {
        if (p[i] > p[best]) best = i;
      }
      return best;
    }

    List<int> onsets(List<double> p) {
      final top = p.reduce(math.max);
      return [
        for (var i = 16; i < p.length; i++)
          if (p[i] > top / 2 &&
              p[i - 1] <= top / 2 &&
              p.sublist(i - 16, i).reduce(math.min) < top / 4)
            i,
      ];
    }

    double frac(Iterable<bool> xs) => xs.where((x) => x).length / xs.length;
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

    // ── ~cycle / ~phasor ────────────────────────────────────────────────────
    var at = await open(
      '~cycle',
      slug: 'cycle-phasor',
      notes: 5,
      heading: 'A ~cycle reads a cosine from a table',
      scopes: 1,
      numbers: 1,
    );
    expect(loudness(), lessThan(1e-4), reason: 'both toggles start off');
    await tap(toggleAt(60, 140));
    final two = level(200);
    expect(two, greaterThan(0.1), reason: 'two cosines in step');
    await tap(messageAt(420, 140)); // 0.5
    expect(level(200), lessThan(1e-3 * two), reason: 'cancelled');
    await tap(messageAt(310, 140)); // 0.25
    expect(level(200), closeTo(two / math.sqrt2, 0.05 * two));
    await tap(toggleAt(60, 140));
    await tap(toggleAt(60, 540));
    expect(loudness(blockAt(1100)), closeTo(0.1 * panned, 0.005));
    final ramp = trace(at('~scope', 350, 600), blockAt(1100));
    expect(
      frac([
        for (var i = 0; i + 1 < ramp.max.length; i++)
          ramp.max[i + 1] >= ramp.max[i] - 1e-3,
      ]),
      greaterThan(0.95),
      reason: 'the scope shows the ramp rising',
    );
    await tap(messageAt(420, 540)); // 220
    expect(level(200), closeTo(two / 2, 0.03 * two), reason: 'a 220 Hz tone');
    await close();
    await open(
      '~phasor',
      slug: 'cycle-phasor',
      notes: 5,
      heading: 'A ~cycle',
      scopes: 1,
      numbers: 1,
    );
    await close();

    // ── ~tri / ~rect ────────────────────────────────────────────────────────
    at = await open(
      '~tri',
      slug: 'tri-rect',
      notes: 5,
      heading: 'A ~tri and a ~rect are oscillators',
      scopes: 2,
    );
    expect(loudness(), lessThan(1e-4));
    await tap(toggleAt(60, 140));
    expect(level(100), greaterThan(0.05), reason: 'the triangle');
    await tap(messageAt(310, 140)); // 0.95
    var t = trace(at('~scope', 380, 200));
    expect(
      frac([
        for (var i = 0; i + 1 < t.max.length; i++) t.max[i + 1] > t.max[i],
      ]),
      closeTo(0.95, 0.06),
      reason: 'it rises most of the cycle',
    );
    await tap(toggleAt(60, 140));
    await tap(toggleAt(60, 480));
    expect(level(100), greaterThan(0.05), reason: 'the square wave');
    await tap(messageAt(420, 480)); // 0.1
    t = trace(at('~scope', 380, 540));
    expect(
      frac([for (final v in t.min.sublist(0, 109)) v > 0.5]),
      closeTo(0.1, 0.06),
      reason: 'a narrow pulse',
    );
    await close();
    await open(
      '~rect',
      slug: 'tri-rect',
      notes: 5,
      heading: 'A ~tri',
      scopes: 2,
    );
    await close();

    // ── ~triangle / ~trapezoid ──────────────────────────────────────────────
    at = await open(
      '~triangle',
      slug: 'triangle-trapezoid',
      notes: 5,
      heading: 'A ~triangle and a ~trapezoid do not run on their own',
      scopes: 2,
    );
    expect(loudness(), lessThan(1e-4));
    final cycle = blockAt(500);
    await tap(toggleAt(60, 140));
    int peakAt(int phasor) {
      restart(phasor);
      return argmax(peaks(cycle));
    }

    expect(peakAt(at('~phasor', 60, 200)), closeTo(cycle / 2, 6));
    await tap(messageAt(310, 140)); // 0.05
    expect(peakAt(at('~phasor', 60, 200)), closeTo(0.05 * cycle, 6));
    await tap(toggleAt(60, 140));
    await tap(toggleAt(60, 620));
    restart(at('~phasor', 60, 680));
    var p = peaks(cycle);
    var top = p.reduce(math.max);
    expect(p[(0.75 * cycle).round()], closeTo(top / 2, 0.08 * top));
    await tap(messageAt(310, 680)); // 0.95 down
    restart(at('~phasor', 60, 680));
    p = peaks(cycle);
    expect(p[(0.75 * cycle).round()], closeTo(top, 0.03 * top), reason: 'held');
    await close();
    await open(
      '~trapezoid',
      slug: 'triangle-trapezoid',
      notes: 5,
      heading: 'A ~triangle',
      scopes: 2,
    );
    await close();

    // ── ~kink / ~shape ──────────────────────────────────────────────────────
    at = await open(
      '~kink',
      slug: 'kink-shape',
      notes: 5,
      heading: 'A ~kink bends it',
      scopes: 1,
    );
    expect(loudness(), lessThan(1e-4));
    await tap(toggleAt(60, 140));
    int toHalf() =>
        trace(at('~scope', 380, 200)).max.indexWhere((v) => v >= 0.5);
    expect(toHalf(), closeTo(436 / 2 / 4, 2), reason: 'slope 1');
    await tap(messageAt(310, 140)); // 3
    expect(toHalf(), closeTo(436 / 6 / 4, 2), reason: 'slope 3');
    await tap(toggleAt(60, 140));
    await tap(toggleAt(60, 620));
    expect(loudness(), lessThan(1e-4), reason: 'no envelope yet');
    await tap(messageAt(200, 680)); // 0 1 5 0 95
    restart(at('~phasor', 60, 680));
    p = peaks(blockAt(1000));
    expect(argmax(p), closeTo(0.05 * blockAt(1000), 4), reason: 'a pluck');
    await close();
    await open(
      '~shape',
      slug: 'kink-shape',
      notes: 5,
      heading: 'A ~kink',
      scopes: 1,
    );
    await close();

    // ── ~pink / ~rand ───────────────────────────────────────────────────────
    at = await open(
      '~pink',
      slug: 'pink-rand',
      notes: 4,
      heading: 'A ~pink is noise with the same energy in every octave',
      numbers: 1,
    );
    expect(loudness(), lessThan(1e-4));
    await tap(toggleAt(60, 140));
    final white = level();
    await tap(toggleAt(60, 140));
    await tap(toggleAt(200, 140));
    final pink = level();
    await tap(toggleAt(200, 140));
    expect(pink, inExclusiveRange(0.02, white), reason: 'pink is quieter');
    await tap(toggleAt(60, 540));
    expect(level(200), greaterThan(0.05), reason: 'the wandering sine');
    await tap(messageAt(420, 540)); // 0
    loudness(blockAt(300));
    final held = shown(at('~number', 200, 600));
    loudness(blockAt(500));
    expect(shown(at('~number', 200, 600)), held, reason: '0 holds');
    await close();
    await open(
      '~rand',
      slug: 'pink-rand',
      notes: 4,
      heading: 'A ~pink',
      numbers: 1,
    );
    await close();

    // ── ~click / ~train ─────────────────────────────────────────────────────
    at = await open(
      '~click',
      slug: 'click-train',
      notes: 5,
      heading: 'A ~click outputs a single sample of 1',
    );
    expect(loudness(), lessThan(1e-4));
    p = await tapAndListen(buttonAt(60, 140), 4);
    expect(p.first, closeTo(0.5 * panned, 0.01), reason: 'one sample');
    expect(p.sublist(1).reduce(math.max), lessThan(1e-4));
    p = await tapAndListen(messageAt(200, 140), 4); // 0.3
    expect(p.first, closeTo(0.15 * panned, 0.01), reason: 'scaled');
    await tap(toggleAt(60, 440));
    p = peaks(blockAt(2000));
    expect(
      onsets(p).length,
      inInclusiveRange(7, 9),
      reason: '4 beeps a second',
    );
    await tap(messageAt(310, 440)); // 125
    loudness(20);
    p = peaks(blockAt(2000));
    expect(onsets(p).length, inInclusiveRange(15, 17), reason: '8 a second');
    await tap(toggleAt(60, 440));
    await close();
    await open('~train', slug: 'click-train', notes: 5, heading: 'A ~click');
    await close();

    // ── ~sig ────────────────────────────────────────────────────────────────
    await open(
      '~sig',
      slug: 'sig',
      notes: 4,
      heading: 'A ~sig turns numbers into constant signals',
    );
    expect(loudness(), lessThan(1e-4));
    await tap(messageAt(60, 140)); // 0.2
    expect(loudness(), closeTo(0.2 * panned, 0.01), reason: 'the left sine');
    await tap(messageAt(390, 140)); // set 1 0.3
    expect(loudness(400), closeTo(0.5 * panned, 0.02), reason: 'both');
    await tap(messageAt(280, 140)); // 0 0
    loudness(2);
    expect(loudness(), lessThan(1e-4));
    await close();

    // ── ~oscbank / ~ioscbank ────────────────────────────────────────────────
    await open(
      '~oscbank',
      slug: 'oscbank-ioscbank',
      notes: 5,
      heading: 'An ~oscbank is a bank of sine oscillators',
    );
    expect(loudness(), lessThan(1e-4));
    await tap(messageAt(60, 140)); // the organ
    expect(level(100), greaterThan(0.05));
    await tap(messageAt(60, 260)); // silence
    loudness(20);
    expect(loudness(), lessThan(1e-4), reason: 'faded out');
    await tap(messageAt(60, 320)); // 4
    await tap(messageAt(170, 320)); // 1000
    await tap(messageAt(280, 320)); // 0.2
    expect(loudness(), closeTo(0.1 * panned, 0.005), reason: 'one partial');
    await tap(messageAt(170, 260)); // clear
    loudness(20);
    await tap(messageAt(380, 640)); // set 440 0.3
    await tap(toggleAt(240, 640));
    expect(level(100), greaterThan(0.05), reason: 'the clean sine');
    await tap(toggleAt(240, 640));
    await close();
    await open(
      '~ioscbank',
      slug: 'oscbank-ioscbank',
      notes: 5,
      heading: 'An ~oscbank',
    );
    await close();

    // ── ~adsr ───────────────────────────────────────────────────────────────
    at = await open(
      '~adsr',
      slug: 'adsr',
      notes: 5,
      heading: 'An ~adsr is the standard synth envelope',
    );
    expect(loudness(), lessThan(1e-4));
    p = await tapAndListen(messageAt(60, 140), blockAt(400)); // 0.8
    top = p.sublist(0, blockAt(30)).reduce(math.max);
    expect(
      mean(p.sublist(blockAt(200))),
      closeTo(top / 2, 0.04 * top),
      reason: 'the sustain, half the peak',
    );
    await tap(messageAt(170, 140)); // 0
    loudness(blockAt(500));
    expect(loudness(), lessThan(1e-4), reason: 'released');
    await tester.pumpAndSettle(const Duration(milliseconds: 200));
    expect(
      find.descendant(of: nodeAt('.i', 260, 380), matching: find.text('1')),
      findsOneWidget,
      reason: 'the mute outlet: at rest',
    );
    await tap(toggleAt(60, 660));
    p = peaks(blockAt(2000));
    expect(onsets(p).length, inInclusiveRange(3, 5), reason: 'the gate');
    await tap(toggleAt(60, 660));
    await close();

    // ── ~curve / ~ramp ──────────────────────────────────────────────────────
    await open(
      '~curve',
      slug: 'curve-ramp',
      notes: 5,
      heading: 'A ~curve plays ramp segments back to back',
    );
    expect(loudness(), lessThan(1e-4), reason: 'both start at 0');
    p = await tapAndListen(messageAt(60, 140), blockAt(1100)); // 1 1000 0
    expect(p[blockAt(500)] / p.last, closeTo(0.5, 0.05), reason: 'straight');
    await tap(messageAt(390, 140)); // 0
    loudness(2);
    expect(loudness(), lessThan(1e-4));
    // A curve that starts slowly has no loud first block to find: the tap
    // lands before the next block renders.
    await tap(messageAt(170, 140)); // 1 1000 0.8
    p = peaks(blockAt(1100));
    expect(p[blockAt(500)] / p.last, lessThan(0.35), reason: 'slow start');
    await tap(messageAt(390, 140)); // 0
    p = await tapAndListen(buttonAt(60, 600), blockAt(400));
    expect(p.last, lessThan(1e-4), reason: 'the ramp ends at 0');
    await close();
    await open('~ramp', slug: 'curve-ramp', notes: 5, heading: 'A ~curve');
    await close();

    // ── ~zigzag ─────────────────────────────────────────────────────────────
    at = await open(
      '~zigzag',
      slug: 'zigzag',
      notes: 4,
      heading: 'A ~zigzag plays a list of points as straight ramps',
      numbers: 1,
    );
    expect(loudness(), lessThan(1e-4), reason: 'no points yet');
    double period(int blocks) {
      final o = onsets(peaks(blocks));
      expect(o.length, greaterThan(2));
      return (o.last - o.first) / (o.length - 1);
    }

    await tap(messageAt(60, 140)); // 0 0 1 20 0.2 300
    expect(period(blockAt(2000)), closeTo(blockAt(320), 2));
    await tap(messageAt(210, 140)); // append 0 400
    loudness(blockAt(800));
    expect(period(blockAt(4000)), closeTo(blockAt(720), 2));
    await tap(messageAt(440, 140)); // stop
    loudness(2);
    p = peaks(blockAt(500));
    expect(p.last, closeTo(p.first, 0.01), reason: 'held');
    await close();

    // ── ~snowfall ───────────────────────────────────────────────────────────
    at = await open(
      '~snowfall',
      slug: 'snowfall',
      notes: 4,
      heading: 'A ~snowfall is a particle',
      numbers: 1,
    );
    expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
    await tap(toggleAt(60, 140));
    restart(at('~phasor', 60, 200));
    loudness(blockAt(2000));
    expect(
      shown(at('~number', 200, 440)),
      closeTo(220 + 0.5 * 660, 25),
      reason: 'halfway up the glide',
    );
    expect(loudness(), greaterThan(0.01));
    await tap(toggleAt(60, 140));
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
