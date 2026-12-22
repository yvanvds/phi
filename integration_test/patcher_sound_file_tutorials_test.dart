import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as path;
import 'package:phi/app.dart';
import 'package:phi/design/widgets/patcher/patch_bang_square.dart';
import 'package:phi/design/widgets/patcher/patch_message_box.dart';
import 'package:phi/design/widgets/patcher/patch_note_box.dart';
import 'package:phi/design/widgets/patcher/patch_number_box.dart';
import 'package:phi/design/widgets/patcher/patch_playlist.dart';
import 'package:phi/design/widgets/patcher/patch_signal_number_box.dart';
import 'package:phi/domain/patcher/playlist_state.dart';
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

import '../test/design/test_support/touchpad_scroll.dart';
import '../test/domain/project/test_doubles/fake_app_settings_store.dart';
import '../test/domain/project/test_doubles/fake_journal_store.dart';
import '../test/domain/project/test_doubles/fake_project_directory_picker.dart';
import '../test/domain/project/test_doubles/fake_project_store.dart';
import '../test/engine/test_doubles/fake_midi_gateway.dart';
import '../test/engine/test_doubles/fake_yse_gateway.dart';
import '../test/engine/test_support/sound_file_frames.dart';
import '../test/engine/test_support/wall_clock_wait.dart';
import '../test/surfaces/patcher/test_support/bring_into_view.dart';
import '../test/surfaces/patcher/test_support/desktop_file_drag.dart';
import '../test/surfaces/patcher/test_support/file_holds.dart';
import '../test/surfaces/patcher/test_support/open_tutorial_by_search.dart';

/// End-to-end proof of the **sound file tutorials** (issue #601: `~sfplay`,
/// `~sflist`, `~sfrecord`, `~sfinfo`, `~playlist` and `~sfizz`) through the
/// real [PhiApp]: real rail navigation, fonts and layout, the real asset
/// bundle and the real patcher engine ([RealPatcherGateway] on an offline
/// libyse session, its tutorial files in a temp folder of this test's own).
/// Only the audio device and MIDI are fakes.
///
/// Every tutorial is opened from the palette's Tutorials tab, under the
/// sampling heading, by searching for the type it covers. The test checks
/// that the notes render and nothing overlaps, then plays the patch with real
/// taps and listens on master. Each tutorial fills a buffer when it opens and
/// saves it as a sound file when its write message is tapped (never at load,
/// #641). Every file goes through Phi's path resolver, so the test waits for a
/// file's contents and renders at the pace of the wall clock, as the user
/// hears it.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Finder railFor(SurfaceId id) =>
      find.byWidgetPredicate((w) => w is RailButton && w.label == id.label);

  testWidgets('patcher: every sound file tutorial opens from the Tutorials '
      'tab and sounds on master the way its notes say', (tester) async {
    System.instance
      ..requestedSampleRate = 48000
      ..initOffline();
    addTearDown(System.instance.close);

    final scratch = Directory.systemTemp.createTempSync('phi-601-');
    addTearDown(() => scratch.deleteSync(recursive: true));
    // Where files dragged in from the desktop come from (#654).
    final outside = Directory.systemTemp.createTempSync('phi-654-');
    addTearDown(() => outside.deleteSync(recursive: true));

    final store = FakeProjectStore(codecs: defaultEntityCodecs());
    final yse = FakeYseGateway();
    final gateway = RealPatcherGateway(scratchFileFolder: scratch.path);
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
          newLocationPath: '/projects/sound-files.phi',
        ),
        autoStartProject: true,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(railFor(SurfaceId.patcher));
    await tester.pumpAndSettle();
    // The new project's empty patch stays stopped (#523): master hears only
    // the tutorials.
    expect(engine.patcher.graph.nodes, isEmpty);
    expect(gateway.isSourceReady(engine.patcher.instanceId), isFalse);

    await tester.tap(
      find.byKey(PatcherPalette.tabKey(PatcherPaletteTab.tutorials)),
    );
    await tester.pumpAndSettle();

    // The sound file objects sit under the sampling heading.
    await searchTutorials(tester, '~sfplay');
    expect(
      find.descendant(
        of: find.byType(PatchTutorialBrowser),
        matching: find.text(
          PatcherPalette.categoryLabel(PatchObjectCategory.sampling),
        ),
      ),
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
    int blockAt(double ms) => (ms * 48 / System.blockSize).floor();
    double msOf(int block) => block * System.blockSize / 48;
    const full = 0.3 * math.sqrt1_2;

    // [ms] of audio rendered no faster than the wall clock, the event loop
    // running: the peak of every block.
    Future<List<double>> play(double ms) async {
      final out = <double>[];
      final clock = Stopwatch()..start();
      for (var b = 0; b < blockAt(ms); b++) {
        out.addAll(peaks(1));
        final due = Duration(microseconds: (msOf(b + 1) * 1000).round());
        while (clock.elapsed < due) {
          await Future<void>.delayed(const Duration(milliseconds: 1));
        }
      }
      return out;
    }

    double loudest(List<double> p) => p.fold(0.0, math.max);
    // How long [p] sounds, in ms, from its first block above silence to its
    // last: a play waits for the file work before it, so it starts a little
    // after the tap.
    double lasts(List<double> p) {
      final first = p.indexWhere((v) => v > 1e-6);
      if (first < 0) return 0;
      return msOf(p.lastIndexWhere((v) => v > 1e-6) + 1 - first);
    }

    Future<void> settle(bool Function() done, {required String reason}) async {
      await waitUntilAsync(done, step: () => peaks(1));
      expect(done(), isTrue, reason: reason);
    }

    File file(String name) => File(path.join(scratch.path, name));

    // ── Opening a tutorial ──────────────────────────────────────────────────
    Future<int Function(String, double, double)> open(
      String type, {
      required int notes,
      required String heading,
      int numbers = 0,
      int signalNumbers = 0,
    }) async {
      await openTutorialBySearch(tester, type);
      final tutorial = library.tutorial;
      expect(tutorial, isNotNull, reason: type);
      expect(tutorial!.slug, type.substring(1));
      expect(find.byKey(PatchTutorialBar.bannerKey), findsOneWidget);
      expect(find.byType(PatchNoteBox), findsNWidgets(notes), reason: type);
      expect(
        find.textContaining(heading, findRichText: true),
        findsOneWidget,
        reason: '$type title note',
      );
      // A ~number draws a number box too.
      expect(
        find.byType(PatchNumberBox),
        findsNWidgets(numbers + signalNumbers),
      );
      expect(find.byType(PatchSignalNumberBox), findsNWidgets(signalNumbers));
      // Laid out legibly in the real font: nothing overlaps.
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
      expect(overlaps, isEmpty, reason: '$type: overlapping nodes');
      await settle(
        () => gateway.isSourceReady(tutorial.instanceId),
        reason: '$type joined the mix',
      );
      peaks(20);
      final graph = gateway.enumerate(tutorial.instanceId);
      return (String t, double x, double y) => graph.objects
          .firstWhere((o) => o.type == t && o.position == Offset(x, y))
          .handleId;
    }

    int inst() => library.tutorial!.instanceId;
    String shown(int id) => gateway.guiValue(inst(), id).trim();

    Future<void> tap(Finder f) async {
      expect(f, findsOneWidget);
      await bringIntoView(tester, f);
      await tester.tap(f);
      await tester.pump();
    }

    Future<void> close() async {
      await tester.tap(find.byKey(PatchTutorialBar.closeKey));
      await tester.pumpAndSettle();
    }

    Finder nodeAt(String type, double x, double y) => find.byWidgetPredicate(
      (w) =>
          w is PatcherNodeView &&
          w.node.type == type &&
          w.node.position == Offset(x, y),
    );
    Finder messageAt(double x, double y) => find.descendant(
      of: nodeAt('.m', x, y),
      matching: find.byType(PatchMessageBox),
    );
    Finder buttonAt(double x, double y) => find.descendant(
      of: nodeAt('.b', x, y),
      matching: find.byType(PatchBangSquare),
    );
    // What the node at ([x], [y]) shows on the canvas.
    Future<bool> shows(String type, double x, double y, String text) async {
      await tester.pump(const Duration(milliseconds: 100));
      return find
          .descendant(
            of: nodeAt(type, x, y),
            matching: find.textContaining(text),
          )
          .evaluate()
          .isNotEmpty;
    }

    // ── ~sfplay ─────────────────────────────────────────────────────────────
    var at = await open(
      '~sfplay',
      notes: 5,
      heading: '~sfplay plays a sound file straight from disk',
      numbers: 1,
      signalNumbers: 1,
    );
    await tap(messageAt(500, 260)); // write song.wav
    await settle(
      () => soundFileFrames(file('song.wav')) == 96000,
      reason: 'song.wav written',
    );
    expect(loudest(peaks(20)), 0, reason: 'starts stopped');
    await tap(messageAt(60, 400)); // open song.wav
    await tap(messageAt(200, 400)); // 1
    var p = await play(2300);
    expect(loudest(p), closeTo(full, 0.003));
    expect(lasts(p), closeTo(2000, 30), reason: 'two seconds');
    expect(await shows('.i', 360, 840, '1'), isTrue, reason: 'the end counted');
    await tap(messageAt(60, 460)); // speed 2
    await tap(messageAt(200, 400)); // 1
    p = await play(1300);
    expect(lasts(p), closeTo(1000, 30), reason: 'twice as fast');
    await tap(messageAt(390, 460)); // speed 1
    await tap(messageAt(60, 580)); // preload 2 0 500
    await tap(messageAt(230, 580)); // 2
    p = await play(800);
    expect(lasts(p), closeTo(500, 30), reason: 'cue 2');
    await close();

    // ── ~sflist ─────────────────────────────────────────────────────────────
    at = await open(
      '~sflist',
      notes: 4,
      heading: '~sflist keeps cues, parts of sound files',
    );
    await tap(messageAt(470, 260)); // write note.wav
    await settle(
      () => soundFileFrames(file('note.wav')) == 48000,
      reason: 'note.wav written',
    );
    final left = at('~sfplay', 60, 720);
    // A preload is background work, and only playing tells it is done.
    Future<void> playable(int cue) async {
      var heard = false;
      await waitUntilAsync(
        () => heard,
        step: () async {
          gateway.sendInt(inst(), left, 0, cue);
          heard = loudest(await play(120)) > 0.01;
          gateway.sendInt(inst(), left, 0, 0);
          await play(30);
        },
      );
      expect(heard, isTrue, reason: 'cue $cue');
    }

    await tap(messageAt(60, 400)); // preload 2 note.wav
    await playable(2);
    await tap(messageAt(60, 460)); // preload 3 … 1.25
    await playable(3);
    await tap(messageAt(60, 520)); // preload 4 … 1.5
    await playable(4);
    await tap(messageAt(170, 660)); // 2 3 4
    p = await play(2700);
    expect(lasts(p), closeTo(2467, 30), reason: '1000 + 800 + 667 ms');
    await tap(messageAt(60, 660)); // 2, on the left
    await tap(messageAt(330, 660)); // 4, on the right
    p = await play(1100);
    expect(loudest(p), greaterThan(full * 1.2), reason: 'both at once');
    await close();

    // ── ~sfrecord ───────────────────────────────────────────────────────────
    at = await open(
      '~sfrecord',
      notes: 5,
      heading: '~sfrecord writes what arrives at its inlet',
      numbers: 1,
      signalNumbers: 1,
    );
    final time = at('~number', 60, 460);
    await tap(messageAt(60, 220)); // open take.wav
    await tap(messageAt(420, 220)); // record 1000
    p = await play(1300);
    expect(loudest(p), 0, reason: 'the sine is not on master');
    await settle(
      () => soundFileFrames(file('take.wav')) == 48000,
      reason: 'one second recorded',
    );
    expect(gateway.readSignalNumber(inst(), time)!.value, 1000);
    expect(await shows('.i', 200, 460, '0'), isTrue, reason: 'nothing lost');
    await tap(messageAt(60, 560)); // open take.wav, on ~sfplay
    await tap(messageAt(200, 560)); // 1
    p = await play(1300);
    expect(loudest(p), closeTo(full, 0.003), reason: 'the recording');
    expect(lasts(p), closeTo(1000, 10));
    await close();

    // ── ~sfinfo ─────────────────────────────────────────────────────────────
    at = await open(
      '~sfinfo',
      notes: 4,
      heading: '~sfinfo reads the header of a sound file',
      numbers: 4,
    );
    await tap(messageAt(200, 320)); // write clip.wav
    await tap(messageAt(340, 320)); // writeflac clip.flac
    await settle(
      () => soundFileFrames(file('clip.flac')) == 24000,
      reason: 'clip.wav and clip.flac written',
    );
    await tap(buttonAt(60, 460));
    await settle(
      () => shown(at('.l', 170, 660)) == 'clip.wav',
      reason: 'reported',
    );
    expect(await shows('.l', 60, 660, 'float32'), isTrue);
    expect(await shows('.f', 390, 600, '500'), isTrue, reason: 'the length');
    await tap(messageAt(270, 460)); // open clip.flac
    await settle(
      () => shown(at('.l', 170, 660)) == 'clip.flac',
      reason: 'opened',
    );
    expect(await shows('.l', 60, 660, 'int24'), isTrue);
    expect(await shows('.i', 170, 600, '24'), isTrue, reason: 'the bits');
    await close();

    // ── ~playlist ───────────────────────────────────────────────────────────
    at = await open(
      '~playlist',
      notes: 5,
      heading: '~playlist keeps a list of clips',
      numbers: 1,
      signalNumbers: 1,
    );
    // The list is drawn as rows (#637), and its clips play by click.
    final list = at('~playlist', 60, 640);
    final playlist = find.descendant(
      of: nodeAt('~playlist', 60, 640),
      matching: find.byType(PatchPlaylist),
    );
    PlaylistState rows() => tester.widget<PatchPlaylist>(playlist).state;
    PlaylistState engineRows() => PlaylistState.parse(shown(list));
    RenderBox panel() => tester.renderObject<RenderBox>(playlist);
    // The point [x] of the way across clip [index]'s row (from 0).
    Offset clipPoint(int index, double x) => panel().localToGlobal(
      PatchPlaylist.clipPoint(index, panel().size.width, at: x),
    );
    Offset gripPoint(int index) =>
        panel().localToGlobal(PatchPlaylist.gripPoint(index));
    Future<void> clickClip(int index) async {
      await tester.tapAt(clipPoint(index, 0.3));
      await tester.pump();
    }

    Future<void> dragFrom(Offset from, Offset to) async {
      final g = await tester.startGesture(from, kind: PointerDeviceKind.mouse);
      await tester.pump();
      for (var i = 1; i <= 6; i++) {
        await g.moveTo(Offset.lerp(from, to, i / 6)!);
        await tester.pump();
      }
      await g.up();
      await tester.pump();
    }

    expect(
      find.descendant(
        of: playlist,
        matching: find.text(PatchPlaylist.emptyText),
      ),
      findsOneWidget,
    );
    await tap(messageAt(500, 260)); // write fade.wav
    await settle(
      () => soundFileFrames(file('fade.wav')) == 48000,
      reason: 'fade.wav written',
    );
    await tap(messageAt(60, 400)); // append fade.wav, three times
    await tap(messageAt(60, 400));
    await tap(messageAt(60, 400));
    await tap(messageAt(360, 580)); // getcontent
    await settle(() => shown(at('.i', 200, 900)) == '3', reason: 'three clips');
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      find.descendant(of: playlist, matching: find.text('fade.wav')),
      findsNWidgets(3),
      reason: 'a row per clip',
    );
    await tap(messageAt(60, 460)); // setclip 2 speed 1.25
    await clickClip(1); // clip 2
    p = await play(1100);
    expect(lasts(p), closeTo(800, 30), reason: 'clip 2 a third up');
    expect(
      await shows('.l', 340, 780, 'done 2 fade.wav'),
      isTrue,
      reason: 'the notification',
    );
    // A drag across clip 1 selects the second half of it.
    var serial = engineRows().serial;
    await dragFrom(clipPoint(0, 0.5), clipPoint(0, 0.99));
    await settle(() => engineRows().serial != serial, reason: 'selected');
    expect(engineRows().clips[0].start, closeTo(0.5, 0.01));
    await tester.pump(const Duration(milliseconds: 100));
    expect(rows().clips[0].isWhole, isFalse, reason: 'shaded in its row');
    await clickClip(0);
    p = await play(300);
    await tester.pump();
    expect(rows().playing, 1, reason: 'the row that plays');
    expect(rows().where, greaterThanOrEqualTo(0.5), reason: 'its playhead');
    p.addAll(await play(500));
    expect(lasts(p), closeTo(490, 30), reason: 'half of clip 1');
    // A drag on clip 3's grip moves it to the top: clip 1 is second now.
    serial = engineRows().serial;
    await dragFrom(gripPoint(2), gripPoint(0));
    await settle(() => engineRows().serial != serial, reason: 'moved');
    await tester.pump(const Duration(milliseconds: 100));
    expect(rows().clips[0].isWhole, isTrue);
    expect(rows().clips[1].isWhole, isFalse, reason: 'the old clip 1');
    // A sound file dragged in from the desktop goes in before the clip it is
    // dropped on (#654). From outside the patch's folder it is copied in
    // first, its space made an `_` so the append message can carry it.
    final desktop = Directory(path.join(outside.path, 'desktop'))..createSync();
    final dragged = file('fade.wav')
        .copySync(path.join(desktop.path, 'drop me.wav'));
    await DesktopFileDrag.hover(tester, clipPoint(0, 0.5));
    expect(
      tester.widget<PatchPlaylist>(playlist).dropAt,
      1,
      reason: 'a line where it would go',
    );
    serial = engineRows().serial;
    await DesktopFileDrag.drop(tester, clipPoint(0, 0.5), [dragged.path]);
    await settle(() => engineRows().count == 4, reason: 'dropped in');
    expect(engineRows().clips[0].name, 'drop_me.wav');
    expect(soundFileFrames(file('drop_me.wav')), 48000, reason: 'copied in');
    await tester.pump(const Duration(milliseconds: 100));
    expect(rows().count, 4);
    expect(
      find.descendant(of: playlist, matching: find.text('drop_me.wav')),
      findsOneWidget,
    );
    expect(tester.widget<PatchPlaylist>(playlist).dropAt, isNull);
    await clickClip(0);
    p = await play(1100);
    expect(lasts(p), closeTo(1000, 30), reason: 'the dropped clip plays');
    // Two more clips make the list longer than its panel: two fingers on a
    // touchpad scroll it, and the canvas stays where it is (#735).
    await tap(messageAt(60, 400));
    await tap(messageAt(60, 400));
    await settle(() => engineRows().count == 6, reason: 'six clips');
    await tester.pump(const Duration(milliseconds: 100));
    final place = panel().localToGlobal(Offset.zero);
    await touchpadScroll(tester, clipPoint(1, 0.5), const Offset(0, -80));
    expect(tester.widget<PatchPlaylist>(playlist).first, 1);
    expect(panel().localToGlobal(Offset.zero), place);
    await close();

    // ── ~sfizz ──────────────────────────────────────────────────────────────
    at = await open(
      '~sfizz',
      notes: 5,
      heading: '~sfizz plays a sampled instrument',
    );
    await tap(messageAt(180, 260)); // write sample.wav
    await tap(messageAt(530, 440)); // write sine.sfz
    await settle(
      () => fileHolds(file('sine.sfz'), (t) => t.contains('ampeg_release')),
      reason: 'sine.sfz written',
    );
    await settle(
      () => soundFileFrames(file('sample.wav')) == 48000,
      reason: 'sample.wav written',
    );
    await tap(messageAt(60, 520)); // read sine.sfz
    await tap(messageAt(60, 580)); // 60 100, once the read is done
    p = await play(400);
    expect(loudest(p), greaterThan(0.05), reason: 'middle C sounds');
    await tap(messageAt(280, 580)); // 60 0
    p = await play(1000);
    expect(loudest(p.sublist(blockAt(800))), lessThan(1e-3), reason: 'let go');
    await tap(messageAt(60, 640)); // velocity 30
    await tap(messageAt(280, 640)); // 69
    final soft = loudest(await play(300));
    await tap(messageAt(390, 640)); // 69 0
    await play(800);
    await tap(messageAt(170, 640)); // velocity 100
    await tap(messageAt(280, 640)); // 69
    final hard = loudest(await play(300));
    expect(soft, lessThan(hard * 0.3), reason: 'velocity');
    await tap(messageAt(390, 640)); // 69 0
    await play(800);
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
