import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phi/design/widgets/patcher/patch_playlist.dart';
import 'package:phi/domain/patcher/patch_node.dart';
import 'package:phi/engine/state/gui_value_read.dart';
import 'package:phi/engine/state/node_type_registry.dart';
import 'package:phi/engine/state/patcher_controller.dart';
import 'package:phi/surfaces/patcher/nodes/playlist_node_body.dart';
import 'package:phi/surfaces/patcher/patcher_node_types.dart';
import 'package:yse/yse.dart';

import '../../../domain/patcher/test_doubles/fake_patch_file_importer.dart';
import '../../../engine/test_doubles/fake_patcher_gateway.dart';
import '../test_support/desktop_file_drag.dart';

/// Widget tests for the `~playlist` body (issue #637): it draws a row per
/// clip from the object's GUI value, and turns a click, a drag across a clip
/// and a drag on a row's grip into the object's own messages.
void main() {
  late FakePatcherGateway gateway;
  late PatcherController controller;

  setUp(() {
    registerBuiltInPatcherNodes();
    gateway = FakePatcherGateway();
    controller = PatcherController(gateway);
  });

  tearDown(() => controller.dispose());

  PatchNode addNode() => controller.addNode(
    desc: NodeTypeRegistry.instance.find(Obj.dPlaylist)!,
    position: Offset.zero,
  );

  int handle() => gateway.nodes.keys.single;

  /// The GUI value of [clips] clips of a one-second file, clip [playing]
  /// playing at [where], at list change [serial].
  String value(
    int clips, {
    int serial = 1,
    int playing = 0,
    double where = 0,
    bool paused = false,
    String clip2 = '1000. 0. 1000.',
  }) => [
    '$serial $clips $playing ${paused ? 1 : 0} $where',
    for (var i = 1; i <= clips; i++)
      'clip$i.wav ${i == 2 ? clip2 : '1000. 0. 1000.'}',
  ].join(' ');

  /// Land [raw] on the object the way the engine would — Dart is told
  /// nothing until the poll.
  void driveFromEngine(String raw) =>
      gateway.nodes.values.single.guiValue = raw;

  Future<void> poll(WidgetTester tester) async {
    controller.refreshGuiValues();
    await tester.pump();
  }

  List<String> sent() => [
    for (final c in gateway.calls)
      if (c.startsWith('sendInt:${handle()}:0:') ||
          c.startsWith('sendMessage:${handle()}:0:'))
        c.substring(c.indexOf(':0:') + 3),
  ];

  PatchPlaylist drawn(WidgetTester tester) =>
      tester.widget<PatchPlaylist>(find.byType(PatchPlaylist));

  Future<void> pumpBody(
    WidgetTester tester,
    PatchNode node, {
    bool live = true,
  }) async {
    final size = node.size;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: size.width,
              height: size.height,
              // As the canvas has it: edit mode switches the body off.
              child: IgnorePointer(
                ignoring: !live,
                child: Builder(
                  builder: (context) => NodeTypeRegistry.instance
                      .find(node.type)!
                      .buildBody!(context, node, controller),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Rect panel(WidgetTester tester) => tester.getRect(find.byType(PatchPlaylist));

  /// The global point [at] of the way across clip [index]'s file.
  Offset clipAt(WidgetTester tester, int index, double at) {
    final rect = panel(tester);
    return rect.topLeft + PatchPlaylist.clipPoint(index, rect.width, at: at);
  }

  Offset gripAt(WidgetTester tester, int index) =>
      panel(tester).topLeft + PatchPlaylist.gripPoint(index);

  Future<void> drag(WidgetTester tester, Offset from, Offset to) async {
    final g = await tester.startGesture(from, kind: PointerDeviceKind.mouse);
    await tester.pump();
    for (var i = 1; i <= 4; i++) {
      await g.moveTo(Offset.lerp(from, to, i / 4)!);
      await tester.pump();
    }
    await g.up();
    await tester.pump();
  }

  test('registers as a whole-value list, wider for more channels', () {
    final d = NodeTypeRegistry.instance.find(Obj.dPlaylist)!;
    expect(d.isObjectBox, isFalse);
    expect(d.readsGuiValue, isTrue);
    expect(d.guiValueRead, GuiValueRead.whole);
    final size = d.sizeForArgs!('1');
    expect(size.width, 280);
    expect(PatchPlaylist.visibleRows(size.height), 5);
    expect(d.sizeForArgs!('64').width, greaterThan(280));
  });

  testWidgets('draws a row per clip, with its name and length', (tester) async {
    final node = addNode();
    driveFromEngine(value(3));
    await pumpBody(tester, node);

    expect(find.byType(PlaylistNodeBody), findsOneWidget);
    for (var i = 1; i <= 3; i++) {
      expect(find.byKey(PatchPlaylist.rowKey(i)), findsOneWidget);
      expect(find.text('clip$i.wav'), findsOneWidget);
    }
    expect(find.text('1.0 s'), findsNWidgets(3));
    expect(find.text(PatchPlaylist.emptyText), findsNothing);
  });

  testWidgets('an empty list says so', (tester) async {
    final node = addNode();
    driveFromEngine('0 0 0 0 0.');
    await pumpBody(tester, node);
    expect(find.text(PatchPlaylist.emptyText), findsOneWidget);
    // A click on it plays nothing.
    await tester.tap(find.byType(PatchPlaylist));
    await tester.pump();
    expect(sent(), isEmpty);
  });

  testWidgets('follows what the engine reports: the clip that plays and '
      'where', (tester) async {
    final node = addNode();
    driveFromEngine(value(3));
    await pumpBody(tester, node);
    expect(drawn(tester).state.playing, 0);

    driveFromEngine(value(3, playing: 2, where: 0.5));
    await poll(tester);
    expect(drawn(tester).state.playing, 2);
    expect(drawn(tester).state.where, 0.5);

    driveFromEngine(value(4, serial: 2, playing: 2, where: 0.75));
    await poll(tester);
    expect(find.text('clip4.wav'), findsOneWidget);
    expect(drawn(tester).state.where, 0.75);
  });

  testWidgets('a click on a clip plays it', (tester) async {
    final node = addNode();
    driveFromEngine(value(3));
    await pumpBody(tester, node);

    await tester.tapAt(clipAt(tester, 1, 0.3));
    await tester.pump();
    expect(sent(), ['2']);
    // Below the last row there is no clip to play.
    await tester.tapAt(clipAt(tester, 4, 0.3));
    await tester.pump();
    expect(sent(), ['2']);
  });

  testWidgets('a drag across a clip selects that part of it, drawn until '
      'the list changes', (tester) async {
    final node = addNode();
    driveFromEngine(value(3));
    await pumpBody(tester, node);

    await drag(tester, clipAt(tester, 1, 0.25), clipAt(tester, 1, 0.75));
    expect(sent(), ['selection 2 0.2500 0.7500']);
    final held = drawn(tester).selecting!;
    expect((held.clip, held.low, held.high), (2, 0.25, 0.75));

    // The playhead moving is no change to the list: still drawn as dropped.
    driveFromEngine(value(3, playing: 1, where: 0.1));
    await poll(tester);
    expect(drawn(tester).selecting, isNotNull);

    // The object took it: the list changed, and the row shows its own.
    driveFromEngine(value(3, serial: 2, clip2: '1000. 250. 750.'));
    await poll(tester);
    expect(drawn(tester).selecting, isNull);
    expect(drawn(tester).state.clips[1].start, 0.25);
  });

  testWidgets('a selection the list never takes is let go after a while', (
    tester,
  ) async {
    final node = addNode();
    driveFromEngine(value(3));
    await pumpBody(tester, node);

    await drag(tester, clipAt(tester, 0, 0.9), clipAt(tester, 0, 0.6));
    expect(sent(), ['selection 1 0.6000 0.9000']);
    expect(drawn(tester).selecting, isNotNull);
    await tester.pump(PlaylistNodeBody.holdFor);
    expect(drawn(tester).selecting, isNull);
  });

  testWidgets('a drag on a grip moves the clip to the row it is dropped on', (
    tester,
  ) async {
    final node = addNode();
    driveFromEngine(value(3));
    await pumpBody(tester, node);

    final g = await tester.startGesture(
      gripAt(tester, 2),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    await g.moveTo(gripAt(tester, 1));
    await tester.pump();
    await g.moveTo(gripAt(tester, 0));
    await tester.pump();
    expect(drawn(tester).moving!.place, 1, reason: 'drawn while dragged');
    await g.up();
    await tester.pump();
    expect(sent(), ['move 3 1']);

    // Dropped where it started, it moves nothing.
    gateway.calls.clear();
    await drag(
      tester,
      gripAt(tester, 1),
      gripAt(tester, 1) + const Offset(0, 6),
    );
    expect(sent(), isEmpty);
    await tester.pump(PlaylistNodeBody.holdFor);
  });

  testWidgets('the wheel scrolls a list longer than the panel', (tester) async {
    final node = addNode();
    driveFromEngine(value(8));
    await pumpBody(tester, node);
    expect(drawn(tester).first, 0);
    expect(find.text('clip8.wav'), findsNothing);

    final over = clipAt(tester, 1, 0.5);
    for (var i = 0; i < 5; i++) {
      await tester.sendEventToBinding(
        PointerScrollEvent(position: over, scrollDelta: const Offset(0, 20)),
      );
      await tester.pump();
    }
    expect(drawn(tester).first, 3, reason: 'as far as the last row');
    expect(find.text('clip8.wav'), findsOneWidget);

    // A row clicked is the clip it shows.
    await tester.tapAt(over);
    await tester.pump();
    expect(sent(), ['5']);

    // The list shrinks: the rows come back into view.
    driveFromEngine(value(2, serial: 2));
    await poll(tester);
    expect(drawn(tester).first, 0);
    expect(find.text('clip1.wav'), findsOneWidget);
  });

  group('a sound file dropped from the desktop (#654)', () {
    late FakePatchFileImporter importer;

    setUp(() {
      controller.dispose();
      gateway.fileFolder = '/project.phi/files';
      importer = FakePatchFileImporter('/project.phi/files');
      controller = PatcherController(
        gateway,
        fileImporter: (folder) {
          expect(folder, '/project.phi/files');
          return importer;
        },
      );
    });

    testWidgets('goes in before the clip it is dropped on, under the name '
        'the files folder has for it', (tester) async {
      final node = addNode();
      driveFromEngine(value(3));
      await pumpBody(tester, node);

      importer.names['/home/me/my kick.wav'] = 'my_kick.wav';
      await DesktopFileDrag.drop(tester, clipAt(tester, 1, 0.5), [
        '/home/me/my kick.wav',
      ]);
      expect(importer.imported, ['/home/me/my kick.wav']);
      expect(sent(), ['append my_kick.wav 2']);
      expect(drawn(tester).dropAt, isNull, reason: 'the line goes');
    });

    testWidgets('below the last clip, or on an empty list, goes at the end', (
      tester,
    ) async {
      final node = addNode();
      driveFromEngine(value(2));
      await pumpBody(tester, node);

      await DesktopFileDrag.drop(tester, clipAt(tester, 3, 0.5), ['/a.wav']);
      expect(sent(), ['append a.wav']);

      gateway.calls.clear();
      driveFromEngine('0 0 0 0 0.');
      await poll(tester);
      await DesktopFileDrag.drop(tester, clipAt(tester, 0, 0.5), ['/b.flac']);
      expect(sent(), ['append b.flac']);
    });

    testWidgets('several keep their order; only the sound files are taken, '
        'and one that cannot be copied is named', (tester) async {
      final node = addNode();
      driveFromEngine(value(3));
      await pumpBody(tester, node);

      importer.failing.add('/locked.ogg');
      await DesktopFileDrag.drop(tester, clipAt(tester, 0, 0.5), [
        '/x/a.WAV',
        '/x/notes.txt',
        '/locked.ogg',
        '/x/b.mp3',
      ]);
      expect(importer.imported, ['/x/a.WAV', '/locked.ogg', '/x/b.mp3']);
      expect(sent(), ['append a.WAV 1', 'append b.mp3 2']);
      expect(controller.notice.value, contains('locked.ogg'));
    });

    testWidgets('draws where the files would go while they are dragged over', (
      tester,
    ) async {
      final node = addNode();
      driveFromEngine(value(3));
      await pumpBody(tester, node);

      await DesktopFileDrag.hover(tester, clipAt(tester, 2, 0.5));
      expect(drawn(tester).dropAt, 3);
      expect(find.byKey(PatchPlaylist.dropKey), findsOneWidget);
      await DesktopFileDrag.hover(tester, clipAt(tester, 4, 0.5));
      expect(drawn(tester).dropAt, 4, reason: 'past the last clip: the end');
      await DesktopFileDrag.leave(tester);
      expect(drawn(tester).dropAt, isNull);
      expect(find.byKey(PatchPlaylist.dropKey), findsNothing);
      expect(sent(), isEmpty);
    });

    testWidgets('only sound files are taken', (tester) async {
      final node = addNode();
      driveFromEngine(value(1));
      await pumpBody(tester, node);

      await DesktopFileDrag.drop(tester, clipAt(tester, 0, 0.5), [
        '/x/notes.txt',
      ]);
      expect(controller.notice.value, PlaylistNodeBody.notSoundText);
      expect(importer.imported, isEmpty);
      expect(sent(), isEmpty);
    });

    testWidgets('a patch without a files folder takes none: the project is '
        'not saved yet', (tester) async {
      gateway.fileFolder = null;
      final node = addNode();
      driveFromEngine(value(1));
      await pumpBody(tester, node);

      await DesktopFileDrag.drop(tester, clipAt(tester, 0, 0.5), ['/a.wav']);
      expect(controller.notice.value, PlaylistNodeBody.noFolderText);
      expect(sent(), isEmpty);
    });

    testWidgets('in edit mode the body takes no files', (tester) async {
      final node = addNode();
      driveFromEngine(value(2));
      await pumpBody(tester, node, live: false);

      await DesktopFileDrag.hover(tester, clipAt(tester, 0, 0.5));
      expect(drawn(tester).dropAt, isNull);
      await DesktopFileDrag.drop(tester, clipAt(tester, 0, 0.5), ['/a.wav']);
      expect(importer.imported, isEmpty);
      expect(sent(), isEmpty);
      expect(controller.notice.value, isNull);
    });

    testWidgets('a drop beside the body is not its own', (tester) async {
      final node = addNode();
      driveFromEngine(value(2));
      await pumpBody(tester, node);

      final beside = panel(tester).topRight + const Offset(20, 10);
      await DesktopFileDrag.drop(tester, beside, ['/a.wav']);
      expect(drawn(tester).dropAt, isNull);
      expect(importer.imported, isEmpty);
      expect(sent(), isEmpty);
    });
  });
}
