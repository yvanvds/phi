import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phi/app.dart';
import 'package:phi/design/widgets/patcher/patch_bang_square.dart';
import 'package:phi/design/widgets/patcher/patch_gain_fader.dart';
import 'package:phi/design/widgets/patcher/patch_message_box.dart';
import 'package:phi/design/widgets/patcher/patch_note_box.dart';
import 'package:phi/design/widgets/patcher/patch_number_box.dart';
import 'package:phi/design/widgets/patcher/patch_scope_screen.dart';
import 'package:phi/design/widgets/patcher/patch_spectrum_graph.dart';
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

/// End-to-end proof of the **dynamics tutorials** (issue #582, the
/// compressors, limiters, fader and normalizer libYSE 3.2 added) through the
/// real [PhiApp]: real rail navigation, fonts and layout, the real asset
/// bundle and the real patcher engine ([RealPatcherGateway] on an offline
/// libyse session). Only the audio device and MIDI are fakes.
///
/// Every tutorial is opened from the palette's Tutorials tab, under the
/// dynamics heading, by searching for each type it covers. The test checks
/// that the notes render, the scopes, spectroscope and number boxes draw, and
/// nothing overlaps, then plays the patches with real taps and a dragged
/// fader and listens on master: a tutorial is mounted on the offline
/// session's master bus, so rendering a few blocks and reading the master
/// meter, or the tutorial's own number boxes, tells whether the user would
/// hear what the notes promise.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Finder railFor(SurfaceId id) =>
      find.byWidgetPredicate((w) => w is RailButton && w.label == id.label);

  testWidgets('patcher: every dynamics tutorial opens from the Tutorials tab '
      'and sounds on master the way its notes say', (tester) async {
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
          newLocationPath: '/projects/dynamics.phi',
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

    // The dynamics objects sit under the dynamics heading.
    await searchTutorials(tester, '~comp');
    expect(
      find.descendant(
        of: find.byType(PatchTutorialBrowser),
        matching: find.text(
          PatcherPalette.categoryLabel(PatchObjectCategory.dynamics),
        ),
      ),
      findsOneWidget,
    );
    expect(find.byKey(PatchTutorialBrowser.entryKey('~comp')), findsOneWidget);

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
    // The loudest master peak once a change has settled: the amplitude of a
    // steady tone.
    double level([int blocks = 100]) {
      loudness(100);
      return loudness(blocks);
    }

    int blockAt(double ms) => (ms * 48 / System.blockSize).floor();

    // ── Opening a tutorial ──────────────────────────────────────────────────
    // Opens [type]'s tutorial from the browser and checks the banner, the
    // slug, the notes and the layout. Returns a lookup of objects by type and
    // position.
    Future<int Function(String, double, double)> open(
      String type, {
      required String slug,
      required int notes,
      required String heading,
      int spectra = 0,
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
      expect(find.byType(PatchSpectrumGraph), findsNWidgets(spectra));
      expect(find.byType(PatchScopeScreen), findsNWidgets(scopes));
      expect(find.byType(PatchNumberBox), findsNWidgets(numbers));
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

    // A press at [from], dragged through to [to] in two steps.
    Future<void> drag(Offset from, Offset to) async {
      final pointer = await tester.startGesture(from);
      await tester.pump();
      await pointer.moveTo(Offset.lerp(from, to, 0.5)!);
      await tester.pump();
      await pointer.moveTo(to);
      await tester.pump();
      await pointer.up();
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pumpAndSettle();
    }

    // A patch reaches each side of the master at √½ of its level.
    const panned = math.sqrt1_2;

    double number(int box) =>
        double.parse(gateway.guiValue(inst(), box).trim().split(' ').first);

    // The deepest reduction a number box shows over half a second, read every
    // 25 ms after a second to settle.
    double watch(int box) {
      loudness(blockAt(1000));
      var deepest = 0.0;
      for (var i = 0; i < 20; i++) {
        loudness(blockAt(25));
        deepest = math.min(deepest, number(box));
      }
      return deepest;
    }

    // The largest value on a ~scope's newest trace, once a release has
    // settled. The comp's scope draws a beat, half a second, from a hit, so
    // a trace that started after a change is finished after 1.2 s.
    double scope(int id) {
      loudness(blockAt(1200));
      final t = gateway.readScope(inst(), id)!;
      expect(t.isEmpty, isFalse, reason: 'the scope drew a trace');
      return [...t.first, ...t.second].map((v) => v.abs()).reduce(math.max);
    }

    // ── ~comp ───────────────────────────────────────────────────────────────
    var at = await open(
      '~comp',
      slug: 'comp',
      notes: 7,
      heading: 'A compressor turns a sound down',
      scopes: 1,
      numbers: 2,
    );
    expect(loudness(), lessThan(1e-4), reason: 'both toggles start off');
    await tap(toggleAt(60, 140));
    final red = at('.f', 300, 620);
    // A hit's loudest sample, off the tutorial's own scope.
    final hit = at('~scope', 400, 560);
    expect(watch(red), closeTo(-13.5, 0.5), reason: 'threshold -18, ratio 4');
    final squashed = scope(hit);
    await tap(messageAt(500, 140)); // threshold 0
    expect(watch(red), greaterThan(-0.1));
    expect(squashed / scope(hit), inInclusiveRange(0.2, 0.28));
    await tap(messageAt(350, 140)); // threshold -18
    await tap(messageAt(330, 260)); // attack 10
    expect(scope(hit), greaterThan(3 * squashed), reason: 'the punch');
    await tap(messageAt(200, 260)); // attack 0.1
    await tap(messageAt(330, 380)); // makeup 9
    expect(scope(hit), closeTo(squashed * 2.818, 0.02 * squashed));
    await tap(messageAt(460, 380)); // makeup 0
    // The scope on the canvas has drawn the squashed kick.
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      tester
          .widgetList<PatchScopeScreen>(find.byType(PatchScopeScreen))
          .any((s) => !s.trace.isEmpty),
      isTrue,
      reason: 'the scope is drawn',
    );
    await tap(toggleAt(60, 140));
    loudness(100);
    // The drone ducks under the kick it never plays.
    await tap(toggleAt(60, 840));
    expect(watch(at('.f', 420, 1080)), lessThan(-15));
    await close();

    // ── ~limi / ~peaklim ────────────────────────────────────────────────────
    at = await open(
      '~limi',
      slug: 'limi-peaklim',
      notes: 6,
      heading: 'A limiter is a compressor with an endless ratio',
      scopes: 1,
      numbers: 1,
    );
    expect(loudness(), lessThan(1e-4), reason: 'the toggles start off');
    await tap(toggleAt(60, 140));
    final limited = at('~scope', 400, 320);
    expect(scope(limited), closeTo(0.5, 0.01), reason: '-6 dB');
    await tap(messageAt(420, 140)); // 4
    expect(scope(limited), closeTo(0.5, 0.01), reason: '12 dB hotter');
    expect(level(), lessThan(0.5 * 0.3 * panned * 1.01));
    await tap(messageAt(500, 200)); // threshold 0
    expect(scope(limited), closeTo(1, 0.01));
    await tap(toggleAt(60, 140));
    loudness(100);
    // The click, then the click half a second later.
    await tap(buttonAt(60, 600));
    final p = peaks(blockAt(700));
    final late = blockAt(500);
    expect(p.sublist(0, 4).reduce(math.max), closeTo(0.5 * panned, 0.01));
    expect(
      p.sublist(late - 2, late + 3).reduce(math.max),
      closeTo(0.5 * panned, 0.01),
      reason: 'half a second late',
    );
    await close();
    at = await open(
      '~peaklim',
      slug: 'limi-peaklim',
      notes: 6,
      heading: 'A limiter is a compressor with an endless ratio',
      scopes: 1,
      numbers: 1,
    );
    await tap(toggleAt(60, 940));
    final reduction = at('.f', 300, 1180);
    expect(watch(reduction), greaterThan(-0.1), reason: 'under it');
    await tap(messageAt(330, 940)); // ingain 12
    expect(watch(reduction), closeTo(-9, 0.1));
    expect(level(), closeTo(0.708 * 0.3 * panned, 0.003), reason: '-3 dB');
    // The number box on the canvas shows it.
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      find.descendant(
        of: nodeAt('.f', 300, 1180),
        matching: find.textContaining('-8.9'),
      ),
      findsOneWidget,
    );
    await close();

    // ── ~gain / ~normalize ──────────────────────────────────────────────────
    at = await open(
      '~gain',
      slug: 'gain-normalize',
      notes: 5,
      heading: '~gain is a mixer fader',
      scopes: 1,
      numbers: 1,
    );
    expect(loudness(), lessThan(1e-4), reason: 'a fader starts at 0');
    const unity = 0.1 * panned;
    final position = at('.i', 200, 540);
    // ~gain is drawn as its fader (#598), with a unity tick at 128 of 158.
    final faderFinder = find.descendant(
      of: nodeAt('~gain', 60, 380),
      matching: find.byType(PatchGainFader),
    );
    expect(faderFinder, findsOneWidget);
    PatchGainFader fader() => tester.widget<PatchGainFader>(faderFinder);
    expect(fader().position, 0);
    expect(fader().unity, closeTo(128 / 157, 1e-9));
    await tap(messageAt(420, 140)); // 128
    expect(level(), closeTo(unity, 0.002));
    await tap(messageAt(310, 140)); // 118
    expect(level(), closeTo(unity / 2, 0.002), reason: '6 dB down');
    expect(number(position), 118);
    // The fader follows a position that arrives over a cable.
    await tester.pump(const Duration(milliseconds: 100));
    expect(fader().position, closeTo(118 / 157, 1e-9));
    // Dragged to the top: position 157, 17.4 dB up.
    final body = tester.getRect(faderFinder);
    await drag(body.center, Offset(body.center.dx, body.top - 20));
    expect(number(position), 157);
    expect(fader().position, 1);
    expect(level(), closeTo(unity * 7.41, 0.05 * unity * 7.41));
    // A tap on the unity tick brings it back to 128. The tick is placed in
    // the node's own pixels, scaled to the screen by the canvas's zoom.
    final local = tester
        .widget<PatcherNodeView>(nodeAt('~gain', 60, 380))
        .node
        .size
        .height;
    final zoom = body.height / local;
    await tester.tapAt(
      Offset(
        body.center.dx,
        body.top + zoom * PatchGainFader.yOf(128 / 157, local),
      ),
    );
    await tester.pumpAndSettle();
    expect(number(position), 128);
    expect(level(), closeTo(unity, 0.002));
    await tap(messageAt(200, 140)); // 0
    loudness(10);
    expect(loudness(), lessThan(1e-4));
    await close();
    at = await open(
      '~normalize',
      slug: 'gain-normalize',
      notes: 5,
      heading: '~gain is a mixer fader',
      scopes: 1,
      numbers: 1,
    );
    await tap(toggleAt(60, 600));
    const out = 0.5 * 0.3 * panned;
    expect(level(), closeTo(out, 0.003), reason: '0.05 brought up to 0.5');
    await tap(messageAt(310, 600)); // 0.2
    expect(level(), closeTo(out, 0.003));
    await tap(messageAt(200, 600)); // 0.05
    expect(level(), closeTo(out / 4, 0.002), reason: 'the peak stays up');
    await tap(messageAt(200, 660)); // reset
    expect(level(), closeTo(out, 0.003));
    await close();

    // ── ~multiband ──────────────────────────────────────────────────────────
    at = await open(
      '~multiband',
      slug: 'multiband',
      notes: 5,
      heading: 'A ~multiband splits a stereo signal',
      spectra: 1,
      numbers: 4,
    );
    expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
    await tap(toggleAt(60, 140));
    final bands = [
      for (final x in [200.0, 290.0, 380.0, 470.0]) at('.f', x, 620),
    ];
    expect(watch(bands[0]), closeTo(-7.7, 0.5), reason: 'the bass');
    expect(watch(bands[3]), greaterThan(-0.1), reason: 'the hiss');
    final squashedBass = level();
    await tap(messageAt(480, 140)); // threshold1 -30
    expect(watch(bands[0]), closeTo(-16.2, 0.7));
    expect(watch(bands[3]), greaterThan(-0.1));
    await tap(messageAt(330, 320)); // bypass 1
    expect(level(), greaterThan(1.5 * squashedBass), reason: 'uncompressed');
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      tester
          .widgetList<PatchSpectrumGraph>(find.byType(PatchSpectrumGraph))
          .any((g) => !g.frame.isEmpty),
      isTrue,
      reason: 'the spectrum is drawn',
    );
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
