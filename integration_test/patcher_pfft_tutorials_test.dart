import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phi/app.dart';
import 'package:phi/design/widgets/patcher/patch_message_box.dart';
import 'package:phi/design/widgets/patcher/patch_note_box.dart';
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
import 'package:phi/surfaces/patcher/nodes/number_node_body.dart';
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

/// End-to-end proof of the **spectral tutorials inside a `~pfft`** (issue
/// #609: `~pfft`, `~fftin`, `~fftout`, `~fftinfo`, `~gizmo`, `~fbinshift`,
/// `~framedelta` and `~frameaccum`) through the real [PhiApp]: real rail
/// navigation, fonts and layout, the real asset bundle, the real patcher
/// engine ([RealPatcherGateway] on an offline libyse session) and a **second
/// native window** for each `~pfft`. Only the audio device and MIDI are fakes.
///
/// Every tutorial is opened from the palette's Tutorials tab, under the
/// spectral heading, by searching for each type it covers. The test checks the
/// notes and that nothing overlaps, plays the patch with real taps and reads
/// what comes out of the `~pfft` off the tutorial's spectroscope and the
/// master meter. It then double-clicks the `~pfft`, as the notes say, and
/// checks the window that opens: named after the box, read-only in run mode,
/// the contents and their note laid out without overlaps. Closing the
/// tutorial closes the window.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Finder railFor(SurfaceId id) =>
      find.byWidgetPredicate((w) => w is RailButton && w.label == id.label);

  testWidgets('patcher: every spectral tutorial inside a ~pfft opens from the '
      'Tutorials tab, works the way its notes say, and opens its ~pfft in '
      'its own window', (tester) async {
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
          newLocationPath: '/projects/pfft-tutorials.phi',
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

    // The ~pfft and the objects that work inside one sit under the spectral
    // heading.
    await searchTutorials(tester, '~pfft');
    expect(
      find.descendant(
        of: find.byType(PatchTutorialBrowser),
        matching: find.text(
          PatcherPalette.categoryLabel(PatchObjectCategory.spectral),
        ),
      ),
      findsOneWidget,
    );
    expect(find.byKey(PatchTutorialBrowser.entryKey('~pfft')), findsOneWidget);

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
    // A sawtooth's harmonic [n] at amplitude 1.
    double harmonic(int n) => 2 / (math.pi * n);

    Finder mainCanvas() =>
        find.byWidgetPredicate((w) => w is PatcherCanvas && w.scope == null);
    Finder windowCanvas() => find.byKey(SubpatchWindowView.canvasKey);

    // No note or object in [canvas] overlaps another one, in the real font.
    void expectNoOverlaps(Finder canvas, String where) {
      final views = find.descendant(
        of: canvas,
        matching: find.byType(PatcherNodeView),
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
      expect(overlaps, isEmpty, reason: '$where: overlapping nodes');
    }

    // ── Opening a tutorial ──────────────────────────────────────────────────
    // Opens [type]'s tutorial from the browser and checks the banner, the
    // slug, the notes and the layout. Returns a lookup of objects by type and
    // position.
    Future<int Function(String, double, double)> open(
      String type, {
      required String slug,
      required String heading,
    }) async {
      await openTutorialBySearch(tester, type);
      final tutorial = library.tutorial;
      expect(tutorial, isNotNull, reason: type);
      expect(tutorial!.slug, slug);
      expect(find.byKey(PatchTutorialBar.bannerKey), findsOneWidget);
      // The title note and notes 1 to 4; the notes inside a ~pfft are drawn
      // in its window only.
      expect(
        find.descendant(of: mainCanvas(), matching: find.byType(PatchNoteBox)),
        findsNWidgets(5),
        reason: slug,
      );
      expect(
        find.textContaining(heading, findRichText: true),
        findsOneWidget,
        reason: '$slug title note',
      );
      expectNoOverlaps(mainCanvas(), slug);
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
      expect(f, findsOneWidget, reason: 'tap target: $f');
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

    Finder nodeAt(Finder canvas, String type, double x, double y) =>
        find.descendant(
          of: canvas,
          matching: find.byWidgetPredicate(
            (w) =>
                w is PatcherNodeView &&
                w.node.type == type &&
                w.node.position == Offset(x, y),
          ),
        );
    Finder toggleAt(double x, double y) => find.descendant(
      of: nodeAt(mainCanvas(), '.t', x, y),
      matching: find.byType(PatchToggleSquare),
    );
    Finder messageAt(double x, double y) => find.descendant(
      of: nodeAt(mainCanvas(), '.m', x, y),
      matching: find.byType(PatchMessageBox),
    );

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
      final drawn = {
        for (final e
            in find
                .descendant(
                  of: windowCanvas(),
                  matching: find.byType(PatcherNodeView),
                )
                .evaluate())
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
      expectNoOverlaps(windowCanvas(), 'inside $name');
    }

    // ── ~pfft ~fftin ~fftout ~fftinfo ───────────────────────────────────────
    var at = await open(
      '~pfft',
      slug: 'pfft',
      heading: 'A ~pfft box holds a patch',
    );
    expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
    var spec = at('~spectroscope', 200, 380);
    // Note 1: unchanged, at its own level.
    await tap(toggleAt(60, 140));
    expect(level(), closeTo(0.2 * panned, 0.003), reason: 'its own level');
    List<int> kept() {
      final f = spectrum(spec);
      return [
        for (var n = 1; n <= 20; n++)
          if (mag(f, 187.5 * n) > harmonic(n) * 0.9) n,
      ];
    }

    expect(kept(), [for (var n = 1; n <= 20; n++) n]);
    // Note 2: the window, with ~fftinfo reporting inside it.
    await openWindow(
      60,
      320,
      name: 'fx',
      inside: {
        '~fftin 0',
        '.r cutoff',
        '~< 512',
        '~*',
        '~fftout 0',
        '~fftinfo',
        '.i',
      },
    );
    loudness(5);
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pumpAndSettle();
    expect(
      [
        for (final x in [60.0, 170.0, 280.0, 390.0])
          tester
              .widget<TextField>(
                find.descendant(
                  of: nodeAt(windowCanvas(), '.i', x, 400),
                  matching: find.descendant(
                    of: find.byType(NumberNodeBody),
                    matching: find.byType(TextField),
                  ),
                ),
              )
              .controller!
              .text,
      ],
      ['1024', '512', '256', '0'],
      reason: 'note 4: size, bins, hop, full spectrum',
    );
    // Note 3: the cutoff, sent into the box by name.
    await tap(messageAt(420, 140)); // 10
    expect(kept(), [1, 2]);
    await tap(messageAt(530, 140)); // 6
    expect(kept(), [1]);
    await tap(messageAt(200, 140)); // 512
    expect(kept(), [for (var n = 1; n <= 20; n++) n]);
    await tap(toggleAt(60, 140));
    loudness(40);
    expect(loudness(), lessThan(1e-4));
    await close();
    for (final type in ['~fftin', '~fftout', '~fftinfo']) {
      await openTutorialBySearch(tester, type);
      expect(library.tutorial?.slug, 'pfft', reason: type);
      await close();
    }

    // ── ~gizmo ~fbinshift ───────────────────────────────────────────────────
    at = await open(
      '~gizmo',
      slug: 'gizmo-fbinshift',
      heading: 'multiplies every frequency by a ratio',
    );
    expect(loudness(), lessThan(1e-4), reason: 'the toggles start off');
    spec = at('~spectroscope', 240, 680);
    // Note 1: a fifth up, still harmonic.
    await tap(toggleAt(60, 140));
    expect(level(), closeTo(0.1 * panned, 0.003), reason: 'unchanged');
    await tap(messageAt(310, 140)); // 1.5
    var f = spectrum(spec);
    for (final (n, hz) in [(1, 330.0), (2, 660.0), (3, 990.0)]) {
      expect(mag(f, hz), greaterThan(harmonic(n) / 2), reason: '$hz Hz');
    }
    expect(mag(f, 220), lessThan(0.05), reason: 'moved');
    await tap(messageAt(200, 140)); // 1
    await tap(toggleAt(60, 140));
    // Notes 2 and 3: 75 Hz up, then -300 folded, then clipped.
    await tap(toggleAt(60, 260));
    await tap(messageAt(310, 260)); // 75
    f = spectrum(spec);
    for (final (n, hz) in [(1, 295.0), (2, 515.0), (3, 735.0)]) {
      expect(mag(f, hz), greaterThan(harmonic(n) / 2), reason: '$hz Hz');
    }
    expect(loudness(), lessThan(0.5), reason: 'a safe level');
    await tap(messageAt(530, 260)); // -300
    expect(mag(spectrum(spec), 80), greaterThan(harmonic(1) / 2));
    await tap(messageAt(460, 380)); // clip 1
    expect(mag(spectrum(spec), 80), lessThan(0.05), reason: 'clipped');
    await tap(messageAt(570, 380)); // clip 0
    await tap(toggleAt(60, 260));
    loudness(40);
    expect(loudness(), lessThan(1e-4));
    await openWindow(
      60,
      560,
      name: 'gizmo',
      inside: {
        '~fftin 0',
        '.r gizmo',
        '.r clip',
        '.r ratio',
        '~gizmo 1',
        '~fftout 0',
      },
    );
    await close();
    await openTutorialBySearch(tester, '~fbinshift');
    expect(library.tutorial?.slug, 'gizmo-fbinshift');
    await openWindow(
      240,
      560,
      name: 'shift',
      inside: {'~fftin 0', '.r clip', '.r shift', '~fbinshift 0', '~fftout 0'},
    );
    await close();

    // ── ~framedelta ~frameaccum ─────────────────────────────────────────────
    at = await open(
      '~framedelta',
      slug: 'framedelta-frameaccum',
      heading: 'adds those steps back up',
    );
    expect(loudness(), lessThan(1e-4), reason: 'the toggles start off');
    spec = at('~spectroscope', 240, 500);
    // Note 1: the dry sawtooth, and the same through the pair.
    await tap(toggleAt(60, 260));
    final dry = spectrum(spec);
    await tap(toggleAt(60, 260));
    await tap(toggleAt(60, 140));
    f = spectrum(spec);
    for (var n = 1; n <= 10; n++) {
      expect(
        mag(f, 220.0 * n),
        closeTo(mag(dry, 220.0 * n), 0.005),
        reason: 'harmonic $n',
      );
    }
    // Note 2: 0, the robot on 93.75 Hz.
    await tap(messageAt(310, 140));
    f = spectrum(spec);
    expect(mag(f, 187.5), greaterThan(0.1), reason: 'twice 93.75 Hz');
    expect(mag(f, 220), lessThan(0.1), reason: 'no 220 Hz');
    // Note 3: 2 smears without moving the pitch.
    await tap(messageAt(420, 140));
    f = spectrum(spec);
    expect(mag(f, 440), lessThan(harmonic(1) / 2), reason: 'no octave');
    // Note 4: back at 1, clear, and the sawtooth is back.
    await tap(messageAt(200, 140)); // 1
    await tap(messageAt(200, 260)); // clear
    f = spectrum(spec);
    for (var n = 1; n <= 10; n++) {
      expect(
        mag(f, 220.0 * n),
        closeTo(mag(dry, 220.0 * n), 0.005),
        reason: 'cleared: harmonic $n',
      );
    }
    await tap(toggleAt(60, 140));
    loudness(40);
    expect(loudness(), lessThan(1e-4));
    await openWindow(
      60,
      380,
      name: 'pv',
      inside: {
        '~fftin 0',
        '~cartopol',
        '.r clear',
        '~framedelta',
        '.r ratio',
        '~* 1',
        '~frameaccum 1',
        '~poltocar',
        '~fftout 0',
      },
    );
    await close();
    await openTutorialBySearch(tester, '~frameaccum');
    expect(library.tutorial?.slug, 'framedelta-frameaccum');
    await close();

    expect(library.tutorial, isNull);
    expect(
      project.registry.childrenOfKind(RegistryKinds.patch).length,
      patchCount,
      reason: 'opening tutorials never touches the project',
    );

    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    await engine.dispose();
    await yse.dispose();
    project.dispose();
    appSettings.dispose();
    session.dispose();
    await tester.binding.setSurfaceSize(null);
  });
}
