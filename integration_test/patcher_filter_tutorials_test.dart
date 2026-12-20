import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phi/app.dart';
import 'package:phi/design/widgets/patcher/patch_bang_square.dart';
import 'package:phi/design/widgets/patcher/patch_filter_graph.dart';
import 'package:phi/design/widgets/patcher/patch_list_box.dart';
import 'package:phi/design/widgets/patcher/patch_message_box.dart';
import 'package:phi/design/widgets/patcher/patch_note_box.dart';
import 'package:phi/design/widgets/patcher/patch_plot_graph.dart';
import 'package:phi/design/widgets/patcher/patch_scope_screen.dart';
import 'package:phi/design/widgets/patcher/patch_signal_number_box.dart';
import 'package:phi/design/widgets/patcher/patch_spectrum_graph.dart';
import 'package:phi/design/widgets/patcher/patch_toggle_square.dart';
import 'package:phi/design/widgets/patcher/patch_z_plane.dart';
import 'package:phi/domain/patcher/filter_editor/filter_graph_state.dart';
import 'package:phi/domain/patcher/filter_editor/filter_graph_view.dart';
import 'package:phi/domain/patcher/filter_editor/z_plane_root_kind.dart';
import 'package:phi/domain/patcher/filter_editor/z_plane_state.dart';
import 'package:phi/domain/patcher/filter_editor/z_plane_view.dart';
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

/// End-to-end proof of the **filter tutorials** (issue #581, the filters,
/// smoothers and sample-and-hold objects libYSE 3.2 added) through the real
/// [PhiApp]: real rail navigation, fonts and layout, the real asset bundle and
/// the real patcher engine ([RealPatcherGateway] on an offline libyse
/// session). Only the audio device and MIDI are fakes.
///
/// Every tutorial is opened from the palette's Tutorials tab, under the
/// filters heading, by searching for each type it covers. The test checks that
/// the notes render, the spectroscopes, plots, scopes, signal number and list
/// boxes draw, and nothing overlaps, then plays the patches with real taps and
/// listens on master: a tutorial is mounted on the offline session's master
/// bus, so rendering a few blocks and reading the master meter, or the
/// tutorial's own displays, tells whether the user would hear what the notes
/// promise.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Finder railFor(SurfaceId id) =>
      find.byWidgetPredicate((w) => w is RailButton && w.label == id.label);

  testWidgets('patcher: every filter tutorial opens from the Tutorials tab '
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
          newLocationPath: '/projects/filters.phi',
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

    // The filters sit under the filters heading.
    await searchTutorials(tester, '~onepole');
    expect(
      find.descendant(
        of: find.byType(PatchTutorialBrowser),
        matching: find.text(
          PatcherPalette.categoryLabel(PatchObjectCategory.filter),
        ),
      ),
      findsOneWidget,
    );
    expect(
      find.byKey(PatchTutorialBrowser.entryKey('~onepole')),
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
      int plots = 0,
      int scopes = 0,
      int numbers = 0,
      int lists = 0,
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
      expect(find.byType(PatchPlotGraph), findsNWidgets(plots));
      expect(find.byType(PatchScopeScreen), findsNWidgets(scopes));
      expect(find.byType(PatchSignalNumberBox), findsNWidgets(numbers));
      expect(find.byType(PatchListBox), findsNWidgets(lists));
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

    // A patch reaches each side of the master at √½ of its level.
    const panned = math.sqrt1_2;

    double shown(int number) => gateway.readSignalNumber(inst(), number)!.value;

    // A ~spectroscope's frame (4096 points at 48 kHz, a bin 11.7 Hz wide)
    // after [blocks] more blocks: the mean of [frames] frames 40 blocks
    // apart, so the spectrum of noise settles.
    List<double> spectrum(int scope, [int blocks = 100, int frames = 8]) {
      loudness(blocks);
      List<double>? sum;
      for (var i = 0; i < frames; i++) {
        if (i > 0) loudness(40);
        final f = gateway.readSpectrum(inst(), scope)!;
        expect(f.bins, isNotEmpty, reason: 'the spectroscope drew a frame');
        sum = [
          for (var j = 0; j < f.bins.length; j++) (sum?[j] ?? 0) + f.bins[j],
        ];
      }
      return [for (final v in sum!) v / frames];
    }

    int bin(double hz) => (hz * 4096 / 48000).round();
    double db(double a) => 20 * math.log(a) / math.ln10;
    // The mean level of a spectrum between [lo] and [hi] Hz, in dB.
    double band(List<double> s, double lo, double hi) =>
        db(mean(s.sublist(bin(lo), bin(hi) + 1)));
    // The level at [hz], the loudest bin within two, in dB.
    double dbAt(List<double> s, double hz) =>
        db(s.sublist(bin(hz) - 2, bin(hz) + 3).reduce(math.max));
    // The frequency of the loudest bin below [below] Hz.
    double peakHz(List<double> s, [double below = 12000]) {
      var best = 2;
      for (var j = 3; j < bin(below); j++) {
        if (s[j] > s[best]) best = j;
      }
      return best * 48000 / 4096;
    }

    // The value of a ~number each time it changes, read every block.
    List<double> changes(int number, int blocks) {
      final out = <double>[];
      for (var i = 0; i < blocks; i++) {
        loudness(1);
        final v = shown(number);
        if (out.isEmpty || (v - out.last).abs() > 1e-6) out.add(v);
      }
      return out;
    }

    // ── ~onepole / ~lores ───────────────────────────────────────────────────
    var at = await open(
      '~onepole',
      slug: 'onepole-lores',
      notes: 5,
      heading: 'A ~onepole is the cheapest lowpass',
      spectra: 2,
    );
    expect(loudness(), lessThan(1e-4), reason: 'both toggles start off');
    await tap(toggleAt(60, 140));
    await tap(messageAt(200, 140)); // 200 Hz
    final dull = level(200);
    await tap(messageAt(530, 140)); // 12000 Hz
    expect(level(200), greaterThan(4 * dull), reason: 'the whole hiss');
    var s = spectrum(at('~spectroscope', 380, 200));
    expect((band(s, 9000, 11000) - band(s, 900, 1100)).abs(), lessThan(3));
    // The spectroscope on the canvas has drawn a frame.
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      tester
          .widgetList<PatchSpectrumGraph>(find.byType(PatchSpectrumGraph))
          .any((g) => !g.frame.isEmpty),
      isTrue,
      reason: 'the spectrum is drawn',
    );
    await tap(toggleAt(60, 140));
    await close();
    at = await open(
      '~lores',
      slug: 'onepole-lores',
      notes: 5,
      heading: 'A ~onepole is the cheapest lowpass',
      spectra: 2,
    );
    await tap(toggleAt(60, 540));
    final lores = at('~spectroscope', 380, 660);
    final flat = spectrum(lores);
    await tap(messageAt(420, 600)); // resonance 0.95
    final ringing = spectrum(lores);
    expect(dbAt(ringing, 770), greaterThan(dbAt(flat, 770) + 14));
    expect((dbAt(ringing, 110) - dbAt(flat, 110)).abs(), lessThan(1.5));
    await close();

    // ── ~reson / ~svf ───────────────────────────────────────────────────────
    at = await open(
      '~reson',
      slug: 'reson-svf',
      notes: 6,
      heading: 'A ~reson lets a band through',
      spectra: 2,
    );
    expect(loudness(), lessThan(1e-4));
    await tap(toggleAt(60, 140));
    final reson = at('~spectroscope', 380, 260);
    expect(peakHz(spectrum(reson)), closeTo(700, 25));
    await tap(messageAt(420, 140)); // 1500
    expect(peakHz(spectrum(reson)), closeTo(1500, 25));
    await close();
    at = await open(
      '~svf',
      slug: 'reson-svf',
      notes: 6,
      heading: 'A ~reson lets a band through',
      spectra: 2,
    );
    expect(loudness(), lessThan(1e-4), reason: 'every outlet starts off');
    final svf = at('~spectroscope', 380, 900);
    await tap(toggleAt(60, 720)); // lowpass
    final lp = spectrum(svf);
    await tap(toggleAt(60, 720));
    await tap(toggleAt(170, 720)); // highpass
    final hp = spectrum(svf);
    await tap(toggleAt(170, 720));
    expect(dbAt(lp, 110) - dbAt(hp, 110), greaterThan(25));
    expect(dbAt(hp, 2200) - dbAt(lp, 2200), greaterThan(15));
    await tap(toggleAt(390, 720)); // notch
    expect(dbAt(spectrum(svf), 770), lessThan(dbAt(lp, 770) - 15));
    await close();

    // ── ~biquad / ~filtercoeff ──────────────────────────────────────────────
    at = await open(
      '~biquad',
      slug: 'biquad-filtercoeff',
      notes: 6,
      heading: 'A ~biquad is the filter behind most others',
      spectra: 2,
      scopes: 1,
    );
    expect(loudness(), lessThan(1e-4));
    await tap(toggleAt(60, 140));
    expect(loudness(100), lessThan(1e-4), reason: 'no coefficients yet');
    await tap(messageAt(200, 140)); // the lowpass
    s = spectrum(at('~spectroscope', 380, 260));
    expect(band(s, 3800, 4200), lessThan(band(s, 400, 600) - 20));
    await tap(toggleAt(60, 140));
    loudness(20);
    await tap(messageAt(60, 540)); // stoke 0.0115 0
    var p = peaks(blockAt(1000));
    expect(p.last, closeTo(0.2 * panned, 0.005), reason: 'a ringing sine');
    await tap(messageAt(240, 540)); // clear
    loudness(2);
    expect(loudness(), lessThan(1e-4));
    await close();
    await open(
      '~filtercoeff',
      slug: 'biquad-filtercoeff',
      notes: 6,
      heading: 'A ~biquad is the filter behind most others',
      spectra: 2,
      scopes: 1,
    );
    await close();

    // ── ~cascade / .filterdesign / .filterdetail ────────────────────────────
    at = await open(
      '~cascade',
      slug: 'cascade-filterdesign',
      notes: 5,
      heading: 'A ~cascade runs ~biquad sections in a row',
      spectra: 1,
      plots: 1,
    );
    expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
    final count = at('.i', 500, 440);
    expect(gateway.guiValue(inst(), count), '15', reason: 'designed on load');
    // The plot on the canvas shows the first 32 points of the magnitude.
    await tester.pump(const Duration(milliseconds: 100));
    final plotted = tester.widget<PatchPlotGraph>(find.byType(PatchPlotGraph));
    expect(plotted.frame.points, 32);
    expect(plotted.frame.subplots.single.values[7], closeTo(1, 0.02));
    await tap(toggleAt(60, 140));
    s = spectrum(at('~spectroscope', 440, 500));
    expect(band(s, 650, 750), greaterThan(band(s, 80, 120) + 40));
    var loudest = 0.0;
    for (final (x, y) in [
      (200.0, 140.0), // response lowpass
      (310.0, 200.0), // order 8
      (400.0, 260.0), // topology chebyshev-1
      (360.0, 140.0), // response highpass
      (200.0, 260.0), // topology butterworth
    ]) {
      await tap(messageAt(x, y));
      loudest = math.max(loudest, loudness(40));
    }
    expect(gateway.guiValue(inst(), count), '20', reason: 'order 8');
    expect(loudest, lessThan(0.5), reason: 'no design blew up');
    s = spectrum(at('~spectroscope', 440, 500));
    expect(band(s, 80, 120), lessThan(band(s, 1400, 1600) - 60));
    await close();
    for (final type in ['.filterdesign', '.filterdetail']) {
      await open(
        type,
        slug: 'cascade-filterdesign',
        notes: 5,
        heading: 'A ~cascade runs ~biquad sections in a row',
        spectra: 1,
        plots: 1,
      );
      await close();
    }

    // ── ~filtergraph / ~zplane ──────────────────────────────────────────────
    at = await open(
      '~filtergraph',
      slug: 'filtergraph-zplane',
      notes: 5,
      heading: 'A ~filtergraph holds the bands of an equaliser',
      spectra: 1,
      lists: 3,
    );
    // Both are drawn as their editors (issue #485).
    final graphView = find.descendant(
      of: nodeAt('~filtergraph', 60, 260),
      matching: find.byType(PatchFilterGraph),
    );
    final planeView = find.descendant(
      of: nodeAt('~zplane', 60, 460),
      matching: find.byType(PatchZPlane),
    );
    expect(graphView, findsOneWidget);
    expect(planeView, findsOneWidget);
    expect(loudness(), lessThan(1e-4));
    await tap(toggleAt(60, 140));
    final eq = at('~spectroscope', 380, 680);
    expect(peakHz(spectrum(eq), 5000), closeTo(1000, 60), reason: 'the bell');
    await tester.pump(const Duration(milliseconds: 100));
    final drawn = tester.widget<PatchFilterGraph>(graphView).state!;
    expect(drawn.bands.single.frequency, closeTo(1000, 1e-3));
    await tap(messageAt(200, 200)); // query 1000
    final answer = gateway.guiValue(inst(), at('.l', 380, 260)).split(' ');
    expect(double.parse(answer.first), closeTo(4, 1e-3));

    // A point of [finder]'s own (untransformed) layout on screen.
    Offset onScreen(Finder finder, (double, double) local) {
      final rect = tester.getRect(finder);
      final size = tester.getSize(finder);
      return rect.topLeft +
          Offset(
            local.$1 * rect.width / size.width,
            local.$2 * rect.height / size.height,
          );
    }

    Future<void> dragOn(Finder finder, Offset from, Offset to) async {
      final drag = await tester.startGesture(from);
      await tester.pump();
      for (var i = 1; i <= 8; i++) {
        await drag.moveTo(Offset.lerp(from, to, i / 8)!);
        await tester.pump();
      }
      await drag.up();
      await tester.pumpAndSettle();
    }

    // Drag the bell's handle to 2 kHz and up to 12 dB: the band's settings
    // and coefficients change, and the new coefficients reach ~zplane and
    // ~cascade.
    final fg = at('~filtergraph', 60, 260);
    final zp = at('~zplane', 60, 460);
    final poleList = at('.l', 260, 530);
    double hzOf(List<double> roots) =>
        math.atan2(roots[1], roots[0]) * 48000 / (2 * math.pi);
    List<double> listed(int list) => [
      for (final w in gateway.guiValue(inst(), list).trim().split(' '))
        double.parse(w),
    ];
    final coefficientsBefore = FilterGraphState.parse(
      gateway.guiValue(inst(), fg),
    )!.bands.single.section;
    await bringIntoView(tester, graphView);
    final size = tester.getSize(graphView);
    final view = FilterGraphView(
      width: size.width,
      height: size.height,
      sampleRate: gateway.sampleRate,
    );
    await dragOn(
      graphView,
      onScreen(graphView, view.handleOf(drawn.bands.single)),
      onScreen(graphView, (view.xOf(2000), view.yOfDb(12))),
    );
    final dragged = FilterGraphState.parse(gateway.guiValue(inst(), fg))!
        .bands
        .single;
    expect(dragged.frequency, closeTo(2000, 60), reason: 'dragged across');
    expect(FilterGraphView.toDb(dragged.gain), closeTo(12, 0.5));
    expect(dragged.q, closeTo(2, 1e-6), reason: 'the Q stays');
    expect(dragged.section, isNot(coefficientsBefore));
    expect(hzOf(listed(poleList)), closeTo(2000, 100), reason: 'sent on');
    expect(
      tester.widget<PatchFilterGraph>(graphView).state!.bands.single.frequency,
      dragged.frequency,
      reason: 'the editor redraws what the object holds',
    );
    expect(peakHz(spectrum(eq), 5000), closeTo(2000, 100));

    // Drag the upper pole out to 0.9 + 0.38i, near the circle at about
    // 3 kHz: its mirror image follows, and a new peak rings there.
    await bringIntoView(tester, planeView);
    final plane = tester.widget<PatchZPlane>(planeView);
    final planeSize = tester.getSize(planeView);
    final zView = ZPlaneView(
      width: planeSize.width,
      height: planeSize.height,
      extent: plane.extent,
    );
    final upper = plane.state!.roots.firstWhere(
      (r) => r.kind == ZPlaneRootKind.pole && r.imaginary > 0,
    );
    await dragOn(
      planeView,
      onScreen(planeView, zView.toPixel(upper.real, upper.imaginary)),
      onScreen(planeView, zView.toPixel(0.9, 0.38)),
    );
    final moved = listed(poleList);
    expect(moved[upper.index * 2], closeTo(0.9, zView.step * 2));
    expect(moved[upper.index * 2 + 1], closeTo(0.38, zView.step * 2));
    final mirror = 2 * (1 - upper.index);
    expect(moved[mirror + 1], closeTo(-moved[upper.index * 2 + 1], 1e-6));
    expect(
      ZPlaneState.parse(gateway.guiValue(inst(), zp))!.roots,
      tester.widget<PatchZPlane>(planeView).state!.roots,
    );
    expect(peakHz(spectrum(eq)), closeTo(3050, 200), reason: 'the moved pole');
    await close();
    await open(
      '~zplane',
      slug: 'filtergraph-zplane',
      notes: 5,
      heading: 'A ~filtergraph holds the bands of an equaliser',
      spectra: 1,
      lists: 3,
    );
    await close();

    // ── ~allpass / ~phaseshift ──────────────────────────────────────────────
    at = await open(
      '~allpass',
      slug: 'allpass-phaseshift',
      notes: 5,
      heading: 'An allpass filter lets every frequency through',
      spectra: 1,
    );
    expect(loudness(), lessThan(1e-4));
    await tap(buttonAt(60, 140));
    p = peaks(blockAt(200));
    // The click comes straight through at -0.7, then the echoes, 20 ms apart,
    // each 0.7 times the last.
    final clicked = p.indexWhere((v) => v > 1e-3);
    expect(clicked, isNonNegative, reason: 'the click sounds');
    final echo = [
      for (var k = 1; k <= 4; k++)
        p
            .sublist(
              clicked + blockAt(20.0 * k) - 1,
              clicked + blockAt(20.0 * k) + 3,
            )
            .reduce(math.max),
    ];
    for (var k = 1; k < echo.length; k++) {
      expect(
        echo[k],
        closeTo(0.7 * echo[k - 1], 0.03 * echo[0]),
        reason: '$echo',
      );
    }
    await close();
    at = await open(
      '~phaseshift',
      slug: 'allpass-phaseshift',
      notes: 5,
      heading: 'An allpass filter lets every frequency through',
      spectra: 1,
    );
    await tap(toggleAt(60, 480));
    await tap(messageAt(200, 480)); // Q 0.5
    s = spectrum(at('~spectroscope', 380, 840));
    expect(dbAt(s, 990), lessThan(dbAt(s, 880) - 15), reason: 'the notch');
    await close();

    // ── ~freqshift / ~hilbert ───────────────────────────────────────────────
    at = await open(
      '~freqshift',
      slug: 'hilbert-freqshift',
      notes: 5,
      heading: 'A ~freqshift moves every frequency',
      spectra: 1,
      scopes: 1,
      numbers: 1,
    );
    expect(loudness(), lessThan(1e-4));
    await tap(toggleAt(60, 140));
    s = spectrum(at('~spectroscope', 380, 300));
    final partials = [
      for (var j = 3; j < bin(700); j++)
        if (s[j] > s[j - 1] && s[j] >= s[j + 1] && s[j] > 0.02)
          j * 48000 / 4096,
    ];
    expect(partials.take(4), [
      closeTo(147, 12),
      closeTo(257, 12),
      closeTo(367, 12),
      closeTo(477, 12),
    ]);
    await tap(toggleAt(60, 140));
    await close();
    at = await open(
      '~hilbert',
      slug: 'hilbert-freqshift',
      notes: 5,
      heading: 'A ~freqshift moves every frequency',
      spectra: 1,
      scopes: 1,
      numbers: 1,
    );
    await tap(toggleAt(60, 600));
    loudness(blockAt(300));
    final envelope = at('~number', 200, 900);
    expect(shown(envelope), closeTo(0.3, 0.005), reason: 'the envelope');
    await tap(messageAt(420, 600)); // 0.6
    loudness(blockAt(300));
    expect(shown(envelope), closeTo(0.6, 0.01));
    expect(level(100), closeTo(0.7 * 0.6, 0.05), reason: 'noise at 0.6');
    await close();

    // ── ~rampsmooth / ~slide / ~deltaclip ───────────────────────────────────
    at = await open(
      '~rampsmooth',
      slug: 'rampsmooth-slide-deltaclip',
      notes: 6,
      heading: 'Three ways to turn a jump into a glide',
      scopes: 3,
      numbers: 3,
    );
    expect(loudness(), lessThan(1e-4));
    await tap(messageAt(60, 140)); // 1
    loudness(blockAt(250));
    expect(shown(at('~number', 300, 260)), closeTo(0.5, 0.08), reason: 'ramp');
    expect(shown(at('~number', 300, 380)), greaterThan(0.98), reason: 'slide');
    expect(shown(at('~number', 300, 500)), closeTo(0.24, 0.06), reason: 'clip');
    loudness(blockAt(1000));
    expect(shown(at('~number', 300, 500)), 1);
    expect(level(100), greaterThan(0.01), reason: 'the chord');
    await close();
    for (final type in ['~slide', '~deltaclip']) {
      await open(
        type,
        slug: 'rampsmooth-slide-deltaclip',
        notes: 6,
        heading: 'Three ways to turn a jump into a glide',
        scopes: 3,
        numbers: 3,
      );
      await close();
    }

    // ── ~sah / ~sash ────────────────────────────────────────────────────────
    at = await open(
      '~sah',
      slug: 'sah-sash',
      notes: 5,
      heading: 'A ~sah samples its left inlet',
      numbers: 2,
    );
    expect(loudness(), lessThan(1e-4));
    await tap(toggleAt(60, 140));
    expect(
      changes(at('~number', 200, 260), blockAt(2000)).length,
      inInclusiveRange(7, 9),
      reason: 'four notes a second',
    );
    await close();
    at = await open(
      '~sash',
      slug: 'sah-sash',
      notes: 5,
      heading: 'A ~sah samples its left inlet',
      numbers: 2,
    );
    await tap(messageAt(200, 720)); // samplelevel 2: frozen
    await tap(toggleAt(60, 720));
    const filled = [0.1, -0.5, 0.8, -0.2, 0.4, -0.7, 0.3, 0.0];
    int place(double v) => filled.indexWhere((x) => (x - v).abs() < 1e-6);
    var c = changes(at('~number', 240, 900), blockAt(3000)).sublist(1);
    for (var i = 0; i + 1 < c.length; i++) {
      expect(place(c[i + 1]), (place(c[i]) + 1) % 8, reason: 'the loop: $c');
    }
    await close();

    // ── ~stash ──────────────────────────────────────────────────────────────
    at = await open(
      '~stash',
      slug: 'stash',
      notes: 5,
      heading: 'A ~stash stores signal values',
      numbers: 1,
    );
    expect(loudness(), lessThan(1e-4));
    await tap(toggleAt(60, 140));
    c = changes(at('~number', 400, 380), blockAt(2000));
    expect(c.toSet(), {220.0, 277.0, 330.0, 392.0});
    await tap(messageAt(310, 260)); // write position 2
    await tap(messageAt(420, 260)); // 880
    c = changes(at('~number', 400, 380), blockAt(2000)).sublist(1);
    expect(c.toSet(), {220.0, 277.0, 880.0, 392.0});
    await close();

    // ── ~cross / ~fffb ──────────────────────────────────────────────────────
    at = await open(
      '~cross',
      slug: 'cross-fffb',
      notes: 5,
      heading: 'A ~cross splits a sound at one cutoff',
      spectra: 2,
    );
    expect(loudness(), lessThan(1e-4));
    await tap(toggleAt(60, 140));
    final split = at('~spectroscope', 380, 320);
    s = spectrum(split);
    expect((band(s, 80, 120) - band(s, 9000, 11000)).abs(), lessThan(4));
    await tap(messageAt(200, 260)); // treble 0
    s = spectrum(split);
    expect(band(s, 9000, 11000), lessThan(band(s, 80, 120) - 50));
    await tap(toggleAt(60, 140));
    await close();
    at = await open(
      '~fffb',
      slug: 'cross-fffb',
      notes: 5,
      heading: 'A ~cross splits a sound at one cutoff',
      spectra: 2,
    );
    await tap(toggleAt(60, 660));
    await tap(messageAt(200, 660)); // gain 0 1 0 0 0
    s = spectrum(at('~spectroscope', 380, 900));
    expect(dbAt(s, 110), greaterThan(dbAt(s, 220) + 30), reason: 'only 110');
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
