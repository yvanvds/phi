import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phi/app.dart';
import 'package:phi/design/widgets/patcher/patch_bang_square.dart';
import 'package:phi/design/widgets/patcher/patch_list_box.dart';
import 'package:phi/design/widgets/patcher/patch_message_box.dart';
import 'package:phi/design/widgets/patcher/patch_note_box.dart';
import 'package:phi/design/widgets/patcher/patch_plot_graph.dart';
import 'package:phi/design/widgets/patcher/patch_scope_screen.dart';
import 'package:phi/design/widgets/patcher/patch_signal_number_box.dart';
import 'package:phi/design/widgets/patcher/patch_spectrum_graph.dart';
import 'package:phi/design/widgets/patcher/patch_toggle_square.dart';
import 'package:phi/domain/patcher/display/patch_spectrum_frame.dart';
import 'package:phi/domain/patcher/patch_node.dart';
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
import 'package:phi/surfaces/patcher/patch_canvas_mode.dart';
import 'package:phi/surfaces/patcher/patcher_canvas.dart';
import 'package:phi/surfaces/patcher/patcher_node_view.dart';
import 'package:phi/surfaces/patcher/subpatch/subpatch_window_view.dart';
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

/// End-to-end proof of the **spectral tutorials** (issue #584, the spectral
/// objects libYSE 3.2 added that work outside a `~pfft`) through the real
/// [PhiApp]: real rail navigation, fonts and layout, the real asset bundle and
/// the real patcher engine ([RealPatcherGateway] on an offline libyse
/// session). Only the audio device and MIDI are fakes.
///
/// Every tutorial is opened from the palette's Tutorials tab, under the
/// spectral heading, by searching for each type it covers. The test checks
/// that the notes render, the scopes and spectroscopes draw, and nothing
/// overlaps, then plays the patches with real taps and listens on master: a
/// tutorial is mounted on the offline session's master bus, so rendering a
/// few blocks and reading the master meter, or the tutorial's own scopes,
/// tells whether the user would hear and see what the notes promise.
///
/// The frame processor tutorials also show the same objects inside a `~pfft`
/// (issue #652): the test plays those boxes, double-clicks each open in its
/// own native window, checks the window, and closes it with the tutorial.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Finder railFor(SurfaceId id) =>
      find.byWidgetPredicate((w) => w is RailButton && w.label == id.label);

  testWidgets('patcher: every spectral tutorial opens from the Tutorials tab '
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
          newLocationPath: '/projects/spectral.phi',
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

    // The spectral objects sit under the spectral heading.
    await searchTutorials(tester, '~vectral');
    expect(
      find.descendant(
        of: find.byType(PatchTutorialBrowser),
        matching: find.text(
          PatcherPalette.categoryLabel(PatchObjectCategory.spectral),
        ),
      ),
      findsOneWidget,
    );
    expect(
      find.byKey(PatchTutorialBrowser.entryKey('~vectral')),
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

    // Closes the tutorial, which closes a ~pfft window it opened. The native
    // window goes a platform round trip after its widgets.
    Future<void> close() async {
      await tap(find.byKey(PatchTutorialBar.closeKey));
      expect(find.byType(SubpatchWindowView), findsNothing);
      await waitUntilAsync(
        () => tester.binding.platformDispatcher.views.length == 1,
        step: tester.pump,
      );
      expect(tester.binding.platformDispatcher.views, hasLength(1));
      expect(gateway.isSourceReady(engine.patcher.instanceId), isFalse);
    }

    Finder mainCanvas() =>
        find.byWidgetPredicate((w) => w is PatcherCanvas && w.scope == null);
    Finder windowCanvas() => find.byKey(SubpatchWindowView.canvasKey);

    // Double-clicks the ~pfft at ([x], [y]), as the notes say, and checks the
    // window that opens: titled [name], read-only in run mode, holding
    // [inside] (type and arguments) and one note, nothing overlapping.
    Future<void> openWindow(
      double x,
      double y, {
      required String name,
      required Set<String> inside,
    }) async {
      final editor = library.tutorial!.editor;
      final box = editor.graph.nodes.singleWhere(
        (n) => n.type == Obj.dPfft && n.position == Offset(x, y),
      );
      final line = find.descendant(
        of: mainCanvas(),
        matching: find.byKey(PatcherNodeView.objectLineKey(box.id)),
      );
      await tester.tap(line);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(line);
      await tester.pumpAndSettle();
      expect(find.byType(SubpatchWindowView), findsOneWidget);
      expect(tester.binding.platformDispatcher.views, hasLength(2));
      // The platform sizes a new window after its first frame.
      await waitUntilAsync(
        () => windowCanvas().evaluate().isNotEmpty,
        step: tester.pump,
      );
      await tester.pumpAndSettle();
      expect(windowCanvas(), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(SubpatchWindowView.titleKey)).data,
        name,
      );
      expect(find.byKey(SubpatchWindowView.modeKey), findsNothing);
      expect(
        tester.widget<PatcherCanvas>(windowCanvas()).mode,
        PatchCanvasMode.run,
      );
      final views = find.descendant(
        of: windowCanvas(),
        matching: find.byType(PatcherNodeView),
      );
      final drawn = {
        for (final e in views.evaluate())
          if ((e.widget as PatcherNodeView).node case final PatchNode n
              when n.type != '.text')
            '${n.type} ${editor.argsOf(n.id)}'.trim(),
      };
      expect(drawn, inside, reason: name);
      expect(
        find.descendant(
          of: windowCanvas(),
          matching: find.byType(PatchNoteBox),
        ),
        findsOneWidget,
        reason: '$name: its note',
      );
      final boxes = [
        for (final e in views.evaluate())
          (
            (e.widget as PatcherNodeView).node,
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
      expect(overlaps, isEmpty, reason: 'inside $name: overlapping nodes');
    }

    // The newest frame of a spectroscope after 300 ms of sound: long enough
    // for its 4096 sample window to hold only what plays now.
    PatchSpectrumFrame spectrum(int scope) {
      loudness(blockAt(300));
      final f = gateway.readSpectrum(inst(), scope)!;
      expect(f.isEmpty, isFalse, reason: 'the spectroscope drew a frame');
      return f;
    }

    // The magnitude of [f] at [hz]: its largest bin within one of [hz].
    double mag(PatchSpectrumFrame f, double hz) {
      final bin = (hz / f.binFrequency(1)).round();
      return f.bins.sublist(bin - 1, bin + 2).reduce(math.max);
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

    // A mono patch reaches master through the pan law.
    const panned = math.sqrt1_2;

    // The newest trace of a waveform ~scope: every point's maximum.
    List<double> tops(int scope) => gateway.readScope(inst(), scope)!.second;
    // The points of a spectrum scope above half its height: a frame's peaks,
    // two bins a point.
    List<int> peaksOf(int scope) {
      final t = tops(scope);
      return [
        for (var i = 0; i < t.length; i++)
          if (t[i] > 0.5) i,
      ];
    }

    // Rising zero crossings of a waveform scope's trace.
    int cycles(int scope) {
      final t = tops(scope);
      var n = 0;
      for (var i = 1; i < t.length; i++) {
        if (t[i - 1] < 0 && t[i] >= 0) n++;
      }
      return n;
    }

    // Renders until point [point] of [scope] has been above 0.5 and drops
    // below 0.05 (a burst stops), then counts the blocks point [point] of
    // [after] stays above 0.05.
    int tail(int scope, int after, int point) {
      var on = false;
      for (var i = 0; i < blockAt(2000); i++) {
        loudness(1);
        if (tops(scope)[point] > 0.5) on = true;
        if (on && tops(scope)[point] < 0.05) break;
      }
      expect(tops(scope)[point], lessThan(0.05), reason: 'the burst stopped');
      var n = 0;
      while (n < blockAt(1000) && tops(after)[point] > 0.05) {
        loudness(1);
        n++;
      }
      return n;
    }

    Future<void> scopesDrawn() async {
      await tester.pump(const Duration(milliseconds: 100));
      expect(
        tester
            .widgetList<PatchScopeScreen>(find.byType(PatchScopeScreen))
            .every((s) => !s.trace.isEmpty),
        isTrue,
        reason: 'every scope is drawn',
      );
    }

    // ── ~fft / ~ifft ────────────────────────────────────────────────────────
    var at = await open(
      '~fft',
      slug: 'fft-ifft',
      notes: 5,
      heading: 'A ~fft cuts a signal into frames',
      spectra: 1,
      scopes: 1,
    );
    expect(loudness(), lessThan(1e-4), reason: 'both toggles start off');
    final frame = at('~scope', 380, 260);
    loudness(40);
    expect(peaksOf(frame), [4, 252], reason: '750 Hz: bin 8 and its mirror');
    await tap(messageAt(310, 140)); // 1500
    loudness(40);
    expect(peaksOf(frame), [8, 248], reason: '1500 Hz: bin 16');
    await tap(toggleAt(60, 140));
    expect(level(), closeTo(0.1 * panned, 0.003));
    await tap(toggleAt(60, 140));
    await scopesDrawn();
    await close();
    at = await open(
      '~ifft',
      slug: 'fft-ifft',
      notes: 5,
      heading: 'A ~fft cuts a signal into frames',
      spectra: 1,
      scopes: 1,
    );
    await tap(toggleAt(60, 520));
    // The loudest block: a sawtooth's per-block peak is its largest sample,
    // which a block on its falling half never reaches
    // (yse-soundengine#1360).
    loudness(100);
    expect(loudness(), closeTo(0.2 * panned, 0.006), reason: 'its own level');
    final spec = at('~spectroscope', 380, 880);
    // The sawtooth's harmonics, 187.5 Hz (16 spectroscope bins) apart.
    List<double> harmonics() {
      loudness(100);
      final b = gateway.readSpectrum(inst(), spec)!.bins;
      return [
        for (var n = 1; n <= 6; n++)
          b.sublist(16 * n - 2, 16 * n + 3).reduce(math.max),
      ];
    }

    expect(harmonics(), everyElement(greaterThan(0.05)));
    await tap(messageAt(420, 520)); // threshold 60
    final h = harmonics();
    expect(h.sublist(0, 2), everyElement(greaterThan(0.25)), reason: '$h');
    expect(h.sublist(2), everyElement(lessThan(1e-3)), reason: '$h');
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      tester
          .widgetList<PatchSpectrumGraph>(find.byType(PatchSpectrumGraph))
          .any((g) => !g.frame.isEmpty),
      isTrue,
      reason: 'the spectrum is drawn',
    );
    await close();

    // ── ~vectral ────────────────────────────────────────────────────────────
    at = await open(
      '~vectral',
      slug: 'vectral',
      notes: 5,
      heading: 'A ~vectral smooths a stream of frames',
      scopes: 2,
    );
    expect(loudness(), lessThan(1e-4), reason: 'both toggles start off');
    final raw = at('~scope', 380, 520);
    final smooth = at('~scope', 380, 680);
    // rampsmooth 1 passes the beep (bin 16, point 8) through; slide 1 20
    // holds it long after it stops.
    expect(tail(raw, smooth, 8), lessThan(8), reason: 'passed through');
    await tap(messageAt(500, 140)); // slide 1 20
    expect(tail(raw, smooth, 8), greaterThan(150), reason: 'it lingers');
    await tap(toggleAt(60, 140));
    expect(loudness(blockAt(1000)), greaterThan(0.1 * panned));
    await scopesDrawn();
    await close();

    // ── ~frameaverage / ~framesmooth ────────────────────────────────────────
    at = await open(
      '~frameaverage',
      slug: 'frameaverage-framesmooth',
      notes: 5,
      heading: 'Both take a stream of frames',
      spectra: 1,
      scopes: 3,
    );
    expect(loudness(), lessThan(1e-4), reason: 'both toggles start off');
    // The first harmonic, bin 4 (point 2), let go over eight frames.
    final n = tail(at('~scope', 380, 320), at('~scope', 380, 440), 2);
    expect(n, inInclusiveRange(20, 40), reason: 'eight frames of 4 blocks');
    await tap(toggleAt(60, 140));
    expect(loudness(blockAt(1000)), greaterThan(0.1 * panned));
    await tap(toggleAt(60, 140));
    await scopesDrawn();
    // Note 4: the bursts through ~frameaverage 8 inside smooth, at the
    // sawtooth's level once built up, and its window.
    loudness(blockAt(300));
    expect(loudness(), lessThan(1e-4));
    await tap(toggleAt(560, 700));
    // (A burst's last frames come back a little louder, with the phases of
    // the silence after it.)
    expect(loudness(blockAt(1000)), inInclusiveRange(0.95 * 0.2 * panned, 0.2));
    await tap(toggleAt(560, 700));
    await openWindow(
      380,
      700,
      name: 'smooth',
      inside: {
        '~fftin 0',
        '~cartopol',
        '~frameaverage 8',
        '~poltocar',
        '~fftout 0',
      },
    );
    await close();
    at = await open(
      '~framesmooth',
      slug: 'frameaverage-framesmooth',
      notes: 5,
      heading: 'Both take a stream of frames',
      spectra: 1,
      scopes: 3,
    );
    // The gaps between harmonics filled in.
    final comb = at('~scope', 380, 320);
    for (var i = 0; i < blockAt(1000) && tops(comb)[2] < 0.6; i++) {
      loudness(1);
    }
    loudness(8);
    expect(tops(comb)[5], lessThan(0.01), reason: 'between harmonics');
    expect(tops(at('~scope', 380, 560))[5], greaterThan(0.04));
    await tap(toggleAt(170, 140));
    expect(loudness(blockAt(1000)), greaterThan(0.02));
    await tap(toggleAt(170, 140));
    // Note 4: ~framesmooth 9 centred inside envelope: 375 Hz on its bin with
    // 328 and 422 Hz beside it, evenly.
    var f = spectrum(at('~spectroscope', 460, 880));
    expect(mag(f, 375), greaterThan(0.05), reason: 'on its bin');
    expect(mag(f, 328.125), closeTo(mag(f, 421.875), 0.005));
    expect(mag(f, 328.125), greaterThan(0.3 * mag(f, 375)), reason: 'spread');
    expect(mag(f, 468.75), lessThan(0.005), reason: 'not trailing');
    await tap(toggleAt(580, 820));
    expect(loudness(blockAt(500)), inInclusiveRange(0.05, 0.15));
    await tap(toggleAt(580, 820));
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      tester
          .widgetList<PatchSpectrumGraph>(find.byType(PatchSpectrumGraph))
          .any((g) => !g.frame.isEmpty),
      isTrue,
      reason: 'the spectrum is drawn',
    );
    await openWindow(
      380,
      820,
      name: 'envelope',
      inside: {
        '~fftin 0',
        '~cartopol',
        '~framesmooth 9',
        '~poltocar',
        '~fftout 0',
      },
    );
    await close();

    // ── ~frame / ~framesnap ─────────────────────────────────────────────────
    at = await open(
      '~frame',
      slug: 'frame-framesnap',
      notes: 7,
      heading: 'A ~frame puts out a list of numbers as a frame',
      spectra: 1,
      scopes: 2,
    );
    expect(loudness(), lessThan(1e-4), reason: 'the toggles start off');
    final wave = at('~scope', 380, 380);
    await tap(messageAt(200, 140)); // 0 1
    loudness(8);
    expect(tops(wave).reduce(math.max), closeTo(0.3, 0.005));
    expect(cycles(wave), 2, reason: '375 Hz');
    await tap(messageAt(310, 140)); // 0 0 1
    loudness(8);
    expect(cycles(wave), 4, reason: '750 Hz');
    await tap(toggleAt(60, 140));
    expect(level(), closeTo(0.3 * 0.2 * panned, 0.003));
    await tap(toggleAt(60, 140));
    // Note 5: inside draw, harmonics of 187.5 Hz on every fourth bin, at
    // half level until mirror 1.
    final drawn = at('~spectroscope', 440, 1060);
    await tap(toggleAt(620, 800));
    await tap(messageAt(200, 520));
    f = spectrum(drawn);
    expect(mag(f, 187.5), closeTo(96 / 768, 0.004));
    expect(mag(f, 375), closeTo(48 / 768, 0.004));
    await tap(messageAt(330, 580)); // mirror 1
    f = spectrum(drawn);
    expect(mag(f, 187.5), closeTo(96 / 384, 0.004));
    expect(mag(f, 375), closeTo(48 / 384, 0.004));
    // Note 6: bin 5 comes out on 187.5 Hz.
    await tap(messageAt(200, 580));
    f = spectrum(drawn);
    expect(mag(f, 187.5), closeTo(96 / 384 / 2, 0.004));
    expect(mag(f, 234.375), lessThan(0.004));
    await tap(messageAt(550, 580)); // 0
    loudness(blockAt(300));
    expect(loudness(), lessThan(1e-4));
    await tap(toggleAt(620, 800));
    await openWindow(
      500,
      640,
      name: 'draw',
      inside: {'.r draw', '~frame', '~fftout 0'},
    );
    await close();
    at = await open(
      '~framesnap',
      slug: 'frame-framesnap',
      notes: 7,
      heading: 'A ~frame puts out a list of numbers as a frame',
      spectra: 1,
      scopes: 2,
    );
    final frozen = at('~scope', 380, 880);
    loudness(8);
    expect(tops(frozen).reduce(math.max), 0, reason: 'nothing frozen yet');
    await tap(buttonAt(280, 680));
    loudness(8);
    final held = tops(frozen);
    expect(held.reduce(math.max), greaterThan(0.9), reason: 'a triangle');
    loudness(blockAt(500));
    expect(tops(frozen), held, reason: 'held');
    await tap(toggleAt(170, 680));
    expect(level(), closeTo(0.2 * panned, 0.006));
    await tap(messageAt(390, 680)); // interval 250
    loudness(blockAt(300));
    expect(tops(frozen), isNot(held), reason: 'a new snapshot');
    await scopesDrawn();
    await tap(messageAt(530, 680)); // stop
    await tap(toggleAt(170, 680));
    // Note 6: the button reached freeze too; its spectrum held.
    await tap(buttonAt(280, 680));
    await tap(toggleAt(620, 800));
    expect(level(), closeTo(0.2 * panned, 0.01), reason: 'the triangle');
    f = spectrum(at('~spectroscope', 440, 1060));
    final first = mag(f, 375);
    expect(first, greaterThan(0.5), reason: 'on 375 Hz');
    loudness(blockAt(500));
    f = spectrum(at('~spectroscope', 440, 1060));
    expect(mag(f, 375), closeTo(first, 1e-3), reason: 'held');
    await tap(toggleAt(620, 800));
    await openWindow(
      330,
      820,
      name: 'freeze',
      inside: {'~fftin 0', '.r freeze', '~framesnap', '~frame', '~fftout 0'},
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
