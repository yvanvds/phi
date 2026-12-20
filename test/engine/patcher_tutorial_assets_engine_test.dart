import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:phi/domain/log/log_level.dart' as phi;
import 'package:phi/domain/patcher/display/patch_grid_meter_reading.dart';
import 'package:phi/domain/patcher/display/patch_plot_axis.dart';
import 'package:phi/domain/patcher/display/patch_plot_subplot.dart';
import 'package:phi/domain/patcher/display/patch_scope_trace.dart';
import 'package:phi/domain/patcher/display/patch_spectrum_frame.dart';
import 'package:phi/domain/patcher/display/patch_waveform_mode.dart';
import 'package:phi/domain/patcher/display/patch_waveform_view.dart';
import 'package:phi/domain/patcher/filter_editor/filter_band_mode.dart';
import 'package:phi/domain/patcher/filter_editor/filter_graph_edit.dart';
import 'package:phi/domain/patcher/filter_editor/filter_graph_state.dart';
import 'package:phi/domain/patcher/filter_editor/z_plane_edit.dart';
import 'package:phi/domain/patcher/filter_editor/z_plane_root.dart';
import 'package:phi/domain/patcher/filter_editor/z_plane_root_kind.dart';
import 'package:phi/domain/patcher/filter_editor/z_plane_state.dart';
import 'package:phi/domain/patcher/patch_containers.dart';
import 'package:phi/domain/patcher/patch_port_kind.dart';
import 'package:phi/domain/patcher/patch_type_name.dart';
import 'package:phi/domain/patcher/playlist_move_drag.dart';
import 'package:phi/domain/patcher/playlist_select_drag.dart';
import 'package:phi/domain/patcher/playlist_state.dart';
import 'package:phi/domain/patcher/tutorial/patch_tutorial.dart';
import 'package:phi/domain/patcher/tutorial/tutorial_catalog.dart';
import 'package:phi/domain/patcher/tutorial/tutorial_slug.dart';
import 'package:phi/engine/bridge/patch_file_scope.dart';
import 'package:phi/engine/bridge/patch_pin_compatibility.dart';
import 'package:phi/engine/bridge/patcher_graph_snapshot.dart';
import 'package:phi/engine/bridge/real_patcher_gateway.dart';
import 'package:phi/engine/state/tutorial/patch_tutorial_session.dart';
import 'package:phi/shell/diagnostics/engine_log_level.dart';
import 'package:yse/dsp.dart' show SampleBuffer;
import 'package:yse/yse.dart';

import '../surfaces/patcher/test_support/engine_file_dir.dart';
import '../surfaces/patcher/test_support/file_holds.dart';

import 'test_support/midi_capture.dart';
import 'test_support/midi_driver_unavailable.dart';
import 'test_support/midi_keyboard.dart';
import 'test_support/midi_loopback.dart';
import 'test_support/midi_port_hold.dart';
import 'test_support/pin_engine_log_file.dart';
import 'test_support/sound_file_frames.dart';
import 'test_support/wall_clock_wait.dart';

/// The **bundled tutorials** against the real engine, headless (issue #489):
/// every index entry points at a file that exists, every indexed and covered
/// type is in the engine's catalogue, and every tutorial's dump `parseJson`s
/// into a patch with objects in it. A non-failing report lists the object
/// types that still have no tutorial.
///
/// This is the test a content issue (#490–#510) leans on: add the file, add
/// the index lines, and this proves the tutorial loads on the engine Phi ships.

void main() {
  late RealPatcherGateway gateway;
  late Set<String> engineTypes;
  // The folder a tutorial's files go in (#566), made for this run so a
  // tutorial that writes a file leaves nothing behind.
  late Directory scratch;
  var engineUp = false;

  final index = TutorialCatalog.fromJson(
    (jsonDecode(File(TutorialCatalog.indexPath).readAsStringSync()) as Map)
        .cast<String, Object?>(),
  );

  PatchTutorial load(String slug) => PatchTutorial.fromJson(
    (jsonDecode(
      File(TutorialCatalog.assetPathFor(slug)).readAsStringSync(),
    ) as Map).cast<String, Object?>(),
  );

  // The files any tutorial's message boxes name (`write clip.wav`), and those
  // of them already in the working directory before this run: a tutorial
  // test must leave no more there (#641).
  final tutorialFiles = {
    for (final slug in index.slugs)
      for (final o in load(slug).payload.dump.values)
        if (o is Map && o['type'] == '.m')
          for (final word in (o['parms'] as String).split(' '))
            if (RegExp(r'^[\w.-]+\.(wav|aif|aiff|flac|sfz|txt|json)$')
                .hasMatch(word))
              word,
  };
  Set<String> tutorialFilesInWorkingDirectory() => {
    for (final name in tutorialFiles)
      if (File(name).existsSync()) name,
  };
  late Set<String> alreadyThere;

  setUpAll(() {
    alreadyThere = tutorialFilesInWorkingDirectory();
    System.instance
      ..requestedSampleRate = 48000
      ..initOffline();
    engineUp = true;
    scratch = Directory.systemTemp.createTempSync('phi-tutorial-files-');
    gateway = RealPatcherGateway(scratchFileFolder: scratch.path);
    engineTypes = {for (final d in gateway.objectTypes()) d.type};
  });

  tearDownAll(() {
    if (!engineUp) return;
    gateway.disposeAll();
    System.instance.close();
    scratch.deleteSync(recursive: true);
    // Every tutorial file goes to the scratch folder: a write that escaped
    // its resolver lands in the working directory, the repository (#641).
    expect(
      tutorialFilesInWorkingDirectory().difference(alreadyThere),
      isEmpty,
      reason: 'a tutorial test left files in ${Directory.current.path}',
    );
  });

  test('the index is not empty', () {
    expect(index.isEmpty, isFalse);
  });

  test('every index entry points at an existing tutorial file', () {
    for (final slug in index.slugs) {
      expect(
        File(TutorialCatalog.assetPathFor(slug)).existsSync(),
        isTrue,
        reason: 'index names "$slug" but its file is missing',
      );
    }
  });

  test('every tutorial file in the folder is indexed', () {
    final files = Directory(TutorialCatalog.assetDir)
        .listSync()
        .whereType<File>()
        .map((f) => f.uri.pathSegments.last)
        .where((n) => n.endsWith(TutorialCatalog.extension))
        .map((n) => n.substring(0, n.length - TutorialCatalog.extension.length))
        .toSet();
    expect(files, index.slugs);
  });

  test('every indexed and covered type exists in the engine catalogue', () {
    for (final type in index.types) {
      expect(engineTypes, contains(type), reason: 'index entry $type');
    }
    for (final slug in index.slugs) {
      final tutorial = load(slug);
      expect(tutorial.covers, isNotEmpty, reason: '$slug covers nothing');
      for (final type in tutorial.covers) {
        expect(engineTypes, contains(type), reason: '$slug covers $type');
        expect(
          index.tutorialFor(type),
          slug,
          reason: '$slug covers $type but the index does not point there',
        );
      }
    }
  });

  test('a single-type tutorial is named by the slug rule', () {
    for (final slug in index.slugs) {
      final types = index.typesFor(slug);
      if (types.length != 1) continue;
      expect(
        slug,
        TutorialSlug.of(types.single, knownTypes: engineTypes),
        reason: '${types.single} is stored as "$slug"',
      );
    }
  });

  // The walks below open every tutorial on the engine, those with MIDI port
  // objects too: a MIDI input object opens its device when it is made, and
  // a .midiout opens its own on the allnotesoff its loadbang sends. So the
  // group holds the machine's MIDI lock (#645).
  group('every tutorial', () {
    late MidiPortHold hold;
    setUpAll(() async => hold = await MidiPortHold.take());
    tearDownAll(
      () => hold.release(
        step: () => System.instance
          ..renderOffline(1)
          ..update(),
      ),
    );

    // The walks that open tutorials on the engine are a test per tutorial
    // (#655): each has its own time budget, however long the catalogue grows,
    // and a failure names the tutorial.
    group('parses on the real engine and has a title note', () {
      for (final slug in index.slugs) {
        test(slug, () {
          final tutorial = load(slug);
          // In the scratch folder, as the app opens one: a tutorial that
          // writes its sound file at load (#601) must not write into the
          // working directory.
          final inst = gateway.createInstance(files: PatchFileScope.scratch);
          addTearDown(() => gateway.disposeInstance(inst));
          // Every saved cable comes back: none closes a signal loop, and the
          // count a project patch's load notice rests on (#484) holds for
          // subpatches, ~poly and ~pfft boxes too.
          expect(
            gateway.parseJson(inst, jsonEncode(tutorial.payload.dump)),
            0,
            reason: '$slug loses a cable on load',
          );
          final graph = gateway.enumerate(inst);
          expect(graph.objects, isNotEmpty, reason: '$slug parsed to nothing');
          expect(
            graph.objects.any((o) => PatchTypeName.isNote(o.type)),
            isTrue,
            reason: '$slug has no note explaining it',
          );
        });
      }
    });

    // A file a tutorial writes as it opens is still being written when a test
    // that opens every tutorial disposes it, and a write still in flight when
    // its patcher goes is refused (#641, #611; up to yse 0.3.0 it fell back to
    // the working directory). So a tutorial writes a file only when the user
    // clicks: nothing that fires at load reaches a write message.
    test('no tutorial writes a file as it opens (#641)', () {
      final found = <String>[];
      for (final slug in index.slugs) {
        final objects = {
          for (final o in load(slug).payload.dump.values)
            if (o is Map) o['ID'] as int: o,
        };
        final reached = <int>{};
        final queue = [
          for (final o in objects.values)
            if (o['type'] == '.loadbang' || o['type'] == '.loadmess')
              o['ID'] as int,
        ];
        while (queue.isNotEmpty) {
          final id = queue.removeLast();
          if (!reached.add(id)) continue;
          final outputs = (objects[id]!['outputs'] as Map?) ?? const {};
          for (final cords
              in outputs.values.whereType<Map<String, Object?>>()) {
            for (var i = 0; i < (cords['Count'] as int); i++) {
              queue.add((cords['$i'] as Map)['Object'] as int);
            }
          }
        }
        for (final id in reached) {
          final o = objects[id]!;
          if (o['type'] != '.m' && o['type'] != '.loadmess') continue;
          final text = (o['parms'] as String).trim();
          if (text.startsWith('write')) found.add('$slug: $text');
        }
      }
      expect(found, isEmpty, reason: 'write when the user clicks, not at load');
    });

    // libYSE 3.1 sent only a message box's first word, so tutorials built a
    // fixed command or list by feeding a one-word box through prepend or pack
    // (#521). Since 3.2 a box sends its whole text, and the command is typed
    // into the box (#567, #575). A list builder fed by message boxes alone
    // builds a constant one box could hold; outside the tutorial that teaches
    // the builder, that is the old workaround. So is a pack or pak fed by
    // buttons alone: a bang sends the arguments, a constant list a message box
    // shows outright (#591). A number box feeding it is a fair use, so that is
    // not flagged.
    test('no tutorial builds a fixed message from message boxes or buttons '
        'through prepend, append or pack (#575, #591)', () {
      const builders = {'.prepend', '.append', '.pack', '.pak', '.join'};
      const argumentLists = {'.pack', '.pak'};
      final found = <String>[];
      for (final slug in index.slugs) {
        final tutorial = load(slug);
        final objects = {
          for (final o in tutorial.payload.dump.values)
            if (o is Map) o['ID'] as int: o,
        };
        final feeders = <int, List<String>>{};
        for (final o in objects.values) {
          final outputs = (o['outputs'] as Map?) ?? const {};
          for (final cords
              in outputs.values.whereType<Map<String, Object?>>()) {
            for (var i = 0; i < (cords['Count'] as int); i++) {
              final to = (cords['$i'] as Map)['Object'] as int;
              feeders.putIfAbsent(to, () => []).add(o['type'] as String);
            }
          }
        }
        for (final o in objects.values) {
          final type = o['type'] as String;
          if (!builders.contains(type) || tutorial.covers.contains(type)) {
            continue;
          }
          final from = feeders[o['ID']] ?? const [];
          if (from.isEmpty) continue;
          final constant =
              from.every((t) => t == '.m') ||
              (argumentLists.contains(type) && from.every((t) => t == '.b'));
          if (constant) found.add('$slug: $type ${o['parms']}');
        }
      }
      expect(found, isEmpty, reason: 'type the whole message into the box');
    });

    // A tutorial carries a container's contents the way a saved patch does
    // (#609): every object inside has the container's ID in the dump. Each one
    // must be where the editor would let it be made — no boundary object
    // directly in a ~pfft or ~poly, whose pins come from their arguments, no
    // ~dac inside one, no ~poly in a ~pfft — and must stay inside that box once
    // the engine has parsed the patch.
    group('every object a tutorial puts inside a box is where the editor '
        'would make it, and stays there on the engine (#609)', () {
      final withContainers = [
        for (final slug in index.slugs)
          if (load(slug).payload.dump.values
              .any((o) => o is Map && o['container'] != null))
            slug,
      ];
      for (final slug in withContainers) {
        test(slug, () {
          final objects = {
            for (final o in load(slug).payload.dump.values)
              if (o is Map) o['ID'] as int: o,
          };
          String where(Map<Object?, Object?> o) {
            final gui = o['gui']! as Map;
            return '${o['type']} at (${double.parse(gui['x'] as String)}, '
                '${double.parse(gui['y'] as String)})';
          }

          final misplaced = <String>[];
          final fromDump = <String>{};
          for (final o in objects.values) {
            if (o['container'] == null) continue;
            final enclosing = <String>[];
            var c = o['container'] as int?;
            while (c != null) {
              final box = objects[c];
              if (box == null) {
                misplaced.add('${where(o)} is in a missing box $c');
                break;
              }
              enclosing.add(box['type'] as String);
              c = box['container'] as int?;
            }
            if (!PatchContainers.isContainer(enclosing.first)) {
              misplaced.add('${where(o)} is in a ${enclosing.first}');
            }
            final problem = PatchContainers.placementProblem(
              o['type'] as String,
              enclosing,
            );
            if (problem != null) misplaced.add('${where(o)}: $problem');
            fromDump.add('${where(o)} in ${where(objects[o['container']]!)}');
          }
          expect(misplaced, isEmpty, reason: slug);
          final inst = gateway.createInstance(files: PatchFileScope.scratch);
          gateway.parseJson(inst, jsonEncode(load(slug).payload.dump));
          final graph = gateway.enumerate(inst);
          gateway.disposeInstance(inst);
          final byHandle = {for (final o in graph.objects) o.handleId: o};
          String placed(PatcherObjectSnapshot o) =>
              '${o.type} at (${o.position!.dx}, ${o.position!.dy})';
          expect(
            {
              for (final o in graph.objects)
                if (o.container != null)
                  '${placed(o)} in ${placed(byHandle[o.container]!)}',
            },
            fromDump,
            reason: '$slug: the engine keeps what the dump puts inside',
          );
        });
      }
    });

    // A cord into an inlet the engine does not have is refused with "Patcher:
    // Invalid Connection", an error the log badges (#539). Every tutorial is
    // opened through PatchTutorialSession, the path the app takes, and must
    // log no engine error at all.
    //
    // One exception, a fact about the host rather than the tutorial: on a
    // machine with no MIDI system (a CI runner without an ALSA sequencer), a
    // MIDI input object logs RtMidi's driver error when it opens, and so does a
    // .midiout when it opens its port in the background (#509). That line is
    // set apart only when it matches that message exactly and a tutorial
    // holding a MIDI port object has been opened: a .midiout's line can land
    // tutorials later (#649), in a later tutorial's test.
    group('opens the way the app opens it without an engine error (#539)', () {
      // One log listener for the whole walk: a test clears what the tutorial
      // before it left, then reads its own lines up to its marker.
      final lines = <String>[];
      late StreamSubscription<String> sub;
      final hostErrors = <String>[];
      // Whether a tutorial holding a MIDI port object has been opened in this
      // walk so far, in this test or an earlier one.
      var midiPortOpened = false;
      setUpAll(() => sub = Log.instance.messages.listen(lines.add));
      tearDownAll(() async {
        await sub.cancel();
        if (hostErrors.isNotEmpty) {
          // ignore: avoid_print
          print('no MIDI system on this host:\n  ${hostErrors.join('\n  ')}');
        }
      });

      for (final slug in index.slugs) {
        test(slug, () async {
          lines.clear();
          final tutorial = load(slug);
          midiPortOpened =
              midiPortOpened || holdsMidiPort(tutorial.payload.dump);
          final session = PatchTutorialSession.open(
            gateway,
            tutorial: tutorial,
            slug: slug,
          );
          // The engine's lines arrive through a port, in order: once this
          // marker is back, every line the open logged is in [lines].
          final marker = 'end of tutorial $slug (#539)';
          Log.instance.sendMessage(marker);
          final clock = Stopwatch()..start();
          while (!lines.any((l) => l.contains(marker)) &&
              clock.elapsed < const Duration(seconds: 10)) {
            await Future<void>.delayed(const Duration(milliseconds: 1));
          }
          session.dispose();
          expect(
            lines.any((l) => l.contains(marker)),
            isTrue,
            reason: 'the engine log reached the test after $slug',
          );
          final errors = <String>[];
          for (final line in lines) {
            if (line.contains(marker)) continue;
            if (engineLogLevel(line) != phi.LogLevel.error) continue;
            if (midiPortOpened && isMidiDriverUnavailable(line)) {
              hostErrors.add('$slug: $line');
            } else {
              errors.add(line);
            }
          }
          expect(errors, isEmpty, reason: slug);
        });
      }
    });
  });

  // A patch has a left and a right, and an inlet without a cord is silent
  // (#710): a ~dac wired on one side only would play in one ear.
  test('every ~dac in a tutorial has a signal in its left and right inlet', () {
    final oneSided = <String>[];
    for (final slug in index.slugs) {
      final objects = load(slug).payload.dump.values
          .whereType<Map<String, Object?>>()
          .where((o) => o.containsKey('ID'));
      final wired = <Object?, Set<Object?>>{};
      for (final from in objects) {
        if (!(from['type']! as String).startsWith('~')) continue;
        final outlets = from['outputs'] as Map<String, Object?>? ?? const {};
        for (final outlet in outlets.values.cast<Map<String, Object?>>()) {
          for (final cord in outlet.values.whereType<Map<String, Object?>>()) {
            wired.putIfAbsent(cord['Object'], () => {}).add(cord['Inlet']);
          }
        }
      }
      for (final dac in objects) {
        if (!const {'~dac', '~ezdac'}.contains(dac['type'])) continue;
        final inlets = wired[dac['ID']] ?? const {};
        if (!inlets.containsAll(const [0, 1])) {
          oneSided.add('$slug: ${dac['type']} ${dac['ID']} has $inlets');
        }
      }
    }
    expect(oneSided, isEmpty);
  });

  test('the metro tutorial sets itself up on load', () {
    final tutorial = load('metro');
    final inst = gateway.createInstance();
    gateway.parseJson(inst, jsonEncode(tutorial.payload.dump));
    final graph = gateway.enumerate(inst);
    final numbers = [
      for (final o in graph.objects)
        if (o.type == '.i') o.handleId,
    ];
    // `.loadmess 500` fills the interval box when the patch loads.
    expect(
      numbers.map((id) => gateway.guiValue(inst, id)),
      contains(startsWith('500')),
    );
    gateway.disposeInstance(inst);
  });

  test('every GUI basics type has a tutorial (#490)', () {
    for (final type in ['.b', '.t', '.slider', '.i', '.f', '.m', '.text']) {
      expect(index.hasTutorial(type), isTrue, reason: type);
    }
    expect(index.tutorialFor('.i'), index.tutorialFor('.f'));
  });

  group('GUI basics tutorials (#490) do what their notes say', () {
    late int inst;
    late PatcherGraphSnapshot graph;

    void open(String slug) {
      inst = gateway.createInstance();
      gateway.parseJson(inst, jsonEncode(load(slug).payload.dump));
      graph = gateway.enumerate(inst);
    }

    tearDown(() => gateway.disposeInstance(inst));

    // An object by type and its place on the canvas — tutorials repeat types.
    int at(String type, double x, double y) => graph.objects
        .firstWhere(
          (o) => o.type == type && o.position == Offset(x, y),
          orElse: () => throw StateError('no $type at ($x, $y)'),
        )
        .handleId;
    // A message box by its text.
    int msg(String text) => graph.objects
        .firstWhere((o) => o.type == '.m' && o.args == text)
        .handleId;
    void click(int id) => gateway.sendBang(inst, id, 0);
    String value(int id) => gateway.guiValue(inst, id);
    double number(int id) => double.parse(value(id));

    test('b: a click, a number and the metro all press the button', () {
      open('b');
      final count = at('.i', 60, 400);
      click(at('.b', 60, 260));
      expect(value(count), '1');
      click(msg('42'));
      expect(value(count), '2', reason: 'a number presses it like a bang');
      gateway.sendInt(inst, at('.t', 60, 130), 0, 1);
      expect(value(count), '3', reason: 'the metro presses it as it starts');
      gateway.sendInt(inst, at('.t', 60, 130), 0, 0);
    });

    test('t: an int sets it, a bang flips it, and it gates the metro', () {
      open('t');
      final toggle = at('.t', 60, 210);
      final state = at('.i', 60, 290);
      final ticks = at('.i', 180, 410);
      click(msg('7'));
      expect((value(toggle), value(state)), ('on', '1'));
      expect(value(ticks), '1', reason: 'the metro started and ticked');
      click(msg('0'));
      expect((value(toggle), value(state)), ('off', '0'));
      click(at('.b', 390, 130));
      expect(value(state), '1', reason: 'a bang flips it');
      click(at('.b', 390, 130));
      expect(value(state), '0');
    });

    test('slider: loads at 0.5, clamps, and scales to 200–2000 Hz', () {
      open('slider');
      final position = at('.f', 60, 360);
      final hz = at('.f', 170, 420);
      expect((number(position), number(hz)), (0.5, 1100.0));
      click(msg('0.25'));
      expect((number(position), number(hz)), (0.25, 650.0));
      click(msg('2'));
      expect((number(position), number(hz)), (1.0, 2000.0), reason: 'clamped');
      expect(
        graph.objects.map((o) => o.type),
        contains('~dac'),
        reason: 'audible, so it plays on master',
      );
    });

    test('number boxes: hot and cold inlets, resend, truncation', () {
      open('number-boxes');
      final box = at('.i', 60, 200);
      final below = at('.i', 60, 270);
      click(msg('7'));
      expect((value(box), value(below)), ('7', '7'));
      click(msg('99'));
      expect((value(box), value(below)), ('99', '7'), reason: 'cold inlet');
      click(at('.b', 280, 130));
      expect(value(below), '99', reason: 'a bang resends');
      final i = at('.i', 60, 420);
      final f = at('.f', 170, 420);
      click(msg('2.9'));
      expect((value(i), number(f)), ('2', 2.9));
      click(msg('-2.9'));
      expect((value(i), number(f)), ('-2', -2.9), reason: 'toward zero');
    });

    test('m: numbers, bang, a command, and replacement from the inlet', () {
      open('m');
      click(msg('440'));
      expect(value(at('.i', 60, 190)), '440');
      click(msg('0.5'));
      expect(number(at('.f', 170, 190)), 0.5);
      final count = at('.i', 60, 440);
      click(msg('bang'));
      expect(value(count), '1');
      click(msg('1'));
      expect(value(count), '2', reason: 'the metro started');
      click(msg('stop'));
      // Note 4: a box typed with several words sends them all as one list
      // (since libYSE 3.2; 3.1 kept only the first, #521), and a list on a
      // message box's inlet replaces what it holds without sending.
      final list = at('.l', 60, 690);
      final target = msg('0');
      List<String> cells(int id) => [
        for (var k = 0; k < gateway.guiValueCount(inst, id); k++)
          gateway.guiValueAt(inst, id, k),
      ];
      final before = cells(list);
      click(msg('1 2 3'));
      expect(cells(list), before, reason: 'replacing sends nothing');
      expect(cells(target).join(' '), '1 2 3', reason: 'the whole list stored');
      click(target);
      expect(cells(list).join(' '), '1 2 3', reason: 'it now sends 1 2 3');
    });

    test('text: notes have no ports', () {
      open('text');
      final notes = graph.objects.where((o) => PatchTypeName.isNote(o.type));
      expect(notes.length, greaterThanOrEqualTo(5));
      for (final n in notes) {
        expect((n.ports.inputs, n.ports.outputs), (0, 0));
      }
    });
  });

  test('every single-value control has a tutorial (#491)', () {
    for (final type in [
      '.dial',
      '.incdec',
      '.led',
      '.textbutton',
      '.textedit',
      '.l',
    ]) {
      expect(index.hasTutorial(type), isTrue, reason: type);
    }
  });

  group('single-value control tutorials (#491) do what their notes say', () {
    late int inst;
    late PatcherGraphSnapshot graph;

    void open(String slug) {
      inst = gateway.createInstance();
      gateway.parseJson(inst, jsonEncode(load(slug).payload.dump));
      graph = gateway.enumerate(inst);
    }

    tearDown(() => gateway.disposeInstance(inst));

    int at(String type, double x, double y) => graph.objects
        .firstWhere(
          (o) => o.type == type && o.position == Offset(x, y),
          orElse: () => throw StateError('no $type at ($x, $y)'),
        )
        .handleId;
    int msg(String text) => graph.objects
        .firstWhere((o) => o.type == '.m' && o.args == text)
        .handleId;
    void click(int id) => gateway.sendBang(inst, id, 0);
    String value(int id) => gateway.guiValue(inst, id);
    double number(int id) => double.parse(value(id));

    test('dial: a range, an exponent of 1 against 3, and intMode', () {
      open('dial');
      final linear = at('.f', 60, 290);
      final curved = at('.f', 170, 290);
      click(msg('0.5'));
      expect((number(linear), number(curved)), (500.0, 125.0));
      expect(number(at('.dial', 170, 200)), 0.5, reason: 'stores position');
      click(msg('1'));
      expect((number(linear), number(curved)), (1000.0, 1000.0));
      click(msg('0'));
      expect((number(linear), number(curved)), (0.0, 0.0));
      click(msg('0.75'));
      expect(value(at('.i', 60, 550)), '8', reason: 'a half rounds up');
      expect(number(at('.f', 170, 550)), 7.5);
    });

    test('incdec: inc/dec, nudge, step, silent set, clamp and wrap', () {
      open('incdec');
      final stepper = at('.incdec', 60, 270);
      final out = at('.i', 60, 340);
      // Two message boxes say inc: this one, and the wrap demo's below.
      final inc = at('.m', 60, 140);
      click(inc);
      expect(value(out), '1');
      click(msg('dec'));
      click(msg('dec'));
      expect(value(out), '0', reason: 'clamped at the minimum');
      click(msg('3'));
      expect(value(out), '3');
      click(msg('-3'));
      expect(value(out), '0');
      click(msg('5'));
      click(inc);
      expect(value(out), '5', reason: 'step 5');
      click(msg('1'));
      click(msg('7'));
      expect((value(stepper), value(out)), ('7', '5'), reason: 'silent set');
      click(at('.b', 170, 200));
      expect(value(out), '7', reason: 'a bang sends');
      for (var i = 0; i < 30; i++) {
        click(inc);
      }
      expect(value(out), '20', reason: 'clamped at the maximum');
      final wrapInc = at('.m', 60, 450);
      final clamped = at('.i', 60, 580);
      final wrapped = at('.i', 200, 580);
      for (var i = 0; i < 4; i++) {
        click(wrapInc);
      }
      expect((value(clamped), value(wrapped)), ('3', '0'));
    });

    test('led: latching, momentary presses, and labels', () {
      open('led');
      final state = at('.i', 60, 270);
      click(msg('1'));
      expect(value(state), '1');
      click(at('.b', 280, 140));
      expect(value(state), '0', reason: 'a bang flips it');
      gateway.sendInt(inst, at('.led', 60, 200), 0, 7);
      expect(value(state), '1', reason: 'any number but 0 is on');
      final presses = at('.i', 60, 590);
      gateway.sendBang(inst, at('.led', 60, 410), 0);
      click(at('.m', 60, 350));
      expect(value(presses), '2', reason: 'even 0 is a press');
      final field = at('.textedit', 60, 750);
      gateway.sendBang(inst, at('.led', 170, 680), 0);
      expect(value(field), 'green');
      gateway.sendBang(inst, at('.led', 280, 680), 0);
      expect(value(field), 'blue');
    });

    test('textbutton: latching mute, and a bank selecting through route', () {
      open('textbutton');
      final state = at('.i', 60, 270);
      gateway.sendInt(inst, at('.textbutton', 60, 200), 0, 1);
      expect(value(state), '1');
      click(at('.b', 280, 140));
      expect(value(state), '0');
      final speed = at('.i', 60, 580);
      gateway.sendInt(inst, at('.textbutton', 170, 370), 0, 1);
      expect(value(speed), '250');
      gateway.sendInt(inst, at('.textbutton', 280, 370), 0, 1);
      expect(value(speed), '125');
      gateway.sendInt(inst, at('.textbutton', 60, 370), 0, 1);
      expect(value(speed), '500');
    });

    test('textedit: typed text as a list, sprintf, resend and clear', () {
      open('textedit');
      final field = at('.textedit', 60, 210);
      final result = at('.l', 60, 350);
      final sends = at('.i', 230, 470);
      expect(value(field), 'world');
      gateway.sendList(inst, field, 0, 'Bob');
      expect(value(result), 'hello Bob');
      expect(value(sends), '1');
      click(msg('Ann'));
      expect((value(field), value(result)), ('Ann', 'hello Ann'));
      click(at('.b', 170, 140));
      expect(value(sends), '3', reason: 'a bang resends');
      click(at('.l', 220, 140));
      expect(value(field), '', reason: 'an empty list clears it');
    });

    test('l: takes a list silently, sends on demand', () {
      open('l');
      final box = at('.l', 60, 280);
      final a = at('.i', 60, 420);
      final b = at('.i', 170, 420);
      click(msg('60 7'));
      expect(value(box), '60 7');
      expect((value(a), value(b)), ('0', '0'), reason: 'stored silently');
      click(box);
      expect((value(a), value(b)), ('60', '7'));
      click(msg('64 7'));
      expect(value(box), '64 7');
      expect(value(a), '60', reason: 'still silent');
      click(at('.b', 200, 280));
      expect((value(a), value(b)), ('64', '7'));
    });
  });

  test('every selection and slider control has a tutorial (#492)', () {
    for (final type in [
      '.umenu',
      '.radiogroup',
      '.tab',
      '.rslider',
      '.xyslider',
      '.multislider',
    ]) {
      expect(index.hasTutorial(type), isTrue, reason: type);
    }
    expect(index.tutorialFor('.umenu'), 'menus');
    expect(index.tutorialFor('.radiogroup'), 'menus');
    expect(index.tutorialFor('.tab'), 'menus');
  });

  group('selection and slider control tutorials (#492) do what their notes '
      'say', () {
    late int inst;
    late PatcherGraphSnapshot graph;

    void open(String slug) {
      inst = gateway.createInstance();
      gateway.parseJson(inst, jsonEncode(load(slug).payload.dump));
      graph = gateway.enumerate(inst);
    }

    tearDown(() => gateway.disposeInstance(inst));

    int at(String type, double x, double y) => graph.objects
        .firstWhere(
          (o) => o.type == type && o.position == Offset(x, y),
          orElse: () => throw StateError('no $type at ($x, $y)'),
        )
        .handleId;
    // A message box by its text.
    int msg(String text) => graph.objects
        .firstWhere((o) => o.type == '.m' && o.args == text)
        .handleId;
    void click(int id) => gateway.sendBang(inst, id, 0);
    String value(int id) => gateway.guiValue(inst, id);
    double number(int id) => double.parse(value(id));
    // A multi-value control's state, or a list of numbers, as numbers.
    List<double> numbers(int id) => [
      for (final t in value(id).split(' ')) double.parse(t),
    ];

    test('menus: one protocol in three drawings, three outlets, multi', () {
      open('menus');
      final menu = at('.umenu', 60, 200);
      final radio = at('.radiogroup', 220, 200);
      final tabs = at('.tab', 360, 200);
      final index = at('.i', 60, 310);
      final name = at('.l', 150, 310);
      final state = at('.l', 270, 310);
      click(at('.m', 60, 140)); // 2
      expect([value(menu), value(radio), value(tabs)], ['2', '2', '2']);
      expect((value(index), value(name), value(state)), ('2', 'noise', '2'));
      click(at('.m', 170, 140)); // saw
      expect([value(menu), value(radio), value(tabs)], ['1', '1', '1']);
      expect((value(index), value(name), value(state)), ('1', 'saw', '1'));
      gateway.sendInt(inst, menu, 0, 7);
      gateway.sendList(inst, menu, 0, 'square');
      expect(value(menu), '1', reason: 'out of range and unknown: ignored');
      gateway.sendInt(inst, menu, 0, 0);
      expect((value(index), value(name)), ('0', 'sine'));
      expect(value(radio), '1', reason: 'separate objects');

      final multi = at('.radiogroup', 60, 460);
      final changed = at('.i', 200, 570);
      final flags = at('.l', 300, 570);
      click(at('.m', 60, 400)); // 1 toggles saw on
      expect((value(flags), value(changed)), ('0 1 0', '1'));
      click(at('.m', 60, 400));
      expect(value(flags), '0 0 0', reason: 'toggled off again');
      click(msg('1 0 1'));
      expect((value(flags), value(changed)), ('1 0 1', '0'));
      expect(value(multi), '1 0 1');
      expect(graph.objects.map((o) => o.type), contains('~dac'));
    });

    test('rslider: a silent end, sorted ends, set, and a random range', () {
      open('rslider');
      final low = at('.f', 60, 380);
      final high = at('.f', 150, 380);
      final both = at('.l', 240, 380);
      click(at('.m', 60, 140)); // 48 -> right inlet
      expect(value(both), '', reason: 'the right inlet is silent');
      click(at('.m', 170, 140)); // 84 -> left inlet
      expect((number(low), number(high)), (48.0, 84.0));
      click(msg('90 40'));
      expect((number(low), number(high)), (40.0, 90.0), reason: 'sorted');
      expect(numbers(both), [40, 90]);
      click(at('.m', 390, 140)); // set 0 60
      expect((number(low), number(high)), (60.0, 90.0));
      gateway.sendList(inst, at('.rslider', 60, 200), 0, '10 120');
      expect((number(low), number(high)), (36.0, 96.0), reason: 'clamped');
      gateway.sendList(inst, at('.rslider', 60, 200), 0, '70 72');
      final out = at('.f', 60, 650);
      for (var i = 0; i < 40; i++) {
        click(at('.b', 60, 470));
        expect(number(out), inInclusiveRange(70, 72));
      }
    });

    test('xyslider: x sends, y is silent, set per axis, the pair', () {
      open('xyslider');
      final pad = at('.xyslider', 60, 200);
      final x = at('.f', 60, 360);
      final y = at('.f', 150, 360);
      final pair = at('.l', 240, 360);
      click(at('.m', 60, 140)); // 300
      expect(number(x), 300.0);
      click(at('.m', 170, 140)); // 2000 -> right inlet
      expect(number(y), isNot(2000.0), reason: 'the right inlet is silent');
      click(at('.b', 280, 140));
      expect((number(x), number(y)), (300.0, 2000.0));
      expect(numbers(pair), [300, 2000]);
      click(at('.m', 330, 140)); // set 1 4000
      expect((number(x), number(y)), (300.0, 4000.0));
      gateway.sendFloat(inst, pad, 0, 5000);
      expect(number(x), 1000.0, reason: 'clamped to its own range');
      expect(graph.objects.map((o) => o.type), contains('~dac'));
    });

    test('multislider: loads a pattern, fetches steps, resizes, fills', () {
      open('multislider');
      final bank = at('.multislider', 60, 260);
      final note = at('.f', 170, 470);
      final count = at('.counter', 280, 380);
      expect(numbers(bank), [0, 3, 7, 10, 12, 10, 7, 3], reason: 'loadmess');
      final heard = <double>[];
      for (var i = 0; i < 8; i++) {
        click(count);
        heard.add(number(note));
      }
      expect(heard, [48, 51, 55, 58, 60, 58, 55, 51]);
      expect(value(at('.i', 400, 440)), '7');
      click(at('.m', 200, 140)); // 12
      expect(numbers(bank), [12, 12, 12, 12, 12, 12, 12, 12]);
      click(msg('0 4 7 12'));
      expect(numbers(bank), [0, 4, 7, 12], reason: 'resized');
      heard.clear();
      for (var i = 0; i < 8; i++) {
        click(count);
        heard.add(number(note));
      }
      expect(heard, [48, 52, 55, 60, 60, 60, 60, 60]);
      click(at('.b', 60, 140)); // loadmess again
      expect(numbers(bank), [0, 3, 7, 10, 12, 10, 7, 3]);
      expect(graph.objects.map((o) => o.type), contains('~dac'));
    });
  });

  test('every structured control has a tutorial (#493)', () {
    for (final type in [
      '.matrixctrl',
      '.function',
      '.nodes',
      '.preset',
      '.kslider',
      '.nslider',
    ]) {
      expect(index.hasTutorial(type), isTrue, reason: type);
    }
  });

  group('structured control tutorials (#493) do what their notes say', () {
    late int inst;
    late PatcherGraphSnapshot graph;

    void open(String slug) {
      inst = gateway.createInstance();
      gateway.parseJson(inst, jsonEncode(load(slug).payload.dump));
      graph = gateway.enumerate(inst);
    }

    tearDown(() => gateway.disposeInstance(inst));

    int at(String type, double x, double y) => graph.objects
        .firstWhere(
          (o) => o.type == type && o.position == Offset(x, y),
          orElse: () => throw StateError('no $type at ($x, $y)'),
        )
        .handleId;
    // A message box by its text.
    int msg(String text) => graph.objects
        .firstWhere((o) => o.type == '.m' && o.args == text)
        .handleId;
    void click(int id) => gateway.sendBang(inst, id, 0);
    String value(int id) => gateway.guiValue(inst, id);
    double number(int id) => double.parse(value(id));
    List<double> numbers(int id) => [
      for (final t in value(id).split(' '))
        if (t.isNotEmpty) double.parse(t),
    ];

    test('matrixctrl: a patchbay into router, a stepped column, clear', () {
      open('matrixctrl');
      // The patchbay: column 0 row 1 sends the first input to the second
      // output. The grid is wired straight into router (#522).
      final bay = at('.matrixctrl', 330, 140);
      expect(
        graph.connections.where(
          (c) =>
              c.fromHandleId == bay &&
              c.toHandleId == at('.router', 330, 300) &&
              c.inlet == 0,
        ),
        hasLength(1),
        reason: 'the grid wired straight into router',
      );
      final left = at('.i', 330, 360);
      final right = at('.i', 420, 360);
      gateway.sendList(inst, bay, 0, '0 1 1');
      expect(numbers(at('.l', 420, 140)), [0, 1, 1], reason: 'the cell form');
      click(at('.m', 450, 200)); // 100
      expect((value(left), value(right)), ('0', '100'));
      gateway.sendList(inst, bay, 0, '1 0 1');
      click(at('.m', 450, 250)); // 200
      expect((value(left), value(right)), ('200', '100'));
      gateway.sendList(inst, bay, 0, '0 0 1');
      click(at('.m', 450, 200));
      expect(value(left), '100', reason: 'both inputs share an output');

      // The sequencer: hits on step 3, rows 0 and 2.
      final grid = at('.matrixctrl', 60, 420);
      final column = at('.l', 200, 500);
      expect(gateway.guiValueCount(inst, grid), 64, reason: '16 by 4');
      gateway.sendList(inst, grid, 0, '3 0 1');
      gateway.sendList(inst, grid, 0, '3 2 1');
      expect(numbers(at('.l', 60, 500)), [3, 2, 1]);
      final counter = at('.counter', 60, 240);
      for (var i = 0; i < 4; i++) {
        click(counter);
      }
      expect(value(at('.i', 190, 290)), '3');
      expect(numbers(column), [1, 0, 1, 0], reason: 'getcolumn 3');
      click(at('.m', 190, 140)); // clear
      for (var i = 0; i < 16; i++) {
        click(counter);
      }
      expect(numbers(column), [0, 0, 0, 0]);
      expect(graph.objects.map((o) => o.type), contains('~dac'));
    });

    test('function: saved points, the ramp, y for x, a curve, dump', () {
      open('function');
      final fn = at('.function', 60, 200);
      expect(
        [
          for (var i = 0; i < gateway.guiValueCount(inst, fn); i++)
            gateway.guiValueAt(inst, fn, i),
        ],
        ['0. 0. 0.', '30. 1. 0.', '120. 0.5 0.', '600. 0. 0.'],
        reason: 'the points come back with the patch',
      );
      final ramp = at('.l', 150, 340);
      click(at('.b', 60, 140));
      expect(numbers(ramp), [0, 0, 1, 30, 0.5, 90, 0, 480]);
      final y = at('.f', 60, 340);
      click(at('.m', 150, 140)); // 15
      expect(number(y), closeTo(0.5, 1e-6));
      click(at('.m', 260, 140)); // 300
      expect(number(y), closeTo(0.3125, 1e-6));
      click(at('.m', 370, 200)); // setcurve 3 0.5
      click(at('.m', 260, 140));
      expect(number(y), closeTo(0.5 - 0.5 * 0.375 * 0.375 * 0.375, 1e-4));
      click(at('.b', 60, 140));
      expect(numbers(ramp), [
        0,
        0,
        1,
        30,
        0.5,
        90,
        0,
        480,
      ], reason: 'the ramp ignores curves');
      click(at('.m', 370, 140)); // dump
      expect(numbers(at('.l', 390, 340)), [3, 600, 0, 0.5]);
      expect(graph.objects.map((o) => o.type), contains('~dac'));
    });

    test('nodes: a layout on load, weights sum to 1 inside, 0 outside', () {
      open('nodes');
      final field = at('.nodes', 60, 250);
      expect(numbers(field), [
        0.25, 0.25, 0.3, 0.75, 0.25, 0.3, //
        0.25, 0.75, 0.3, 0.75, 0.75, 0.3,
      ], reason: 'loadmess');
      final weights = at('.l', 60, 440);
      click(msg('0.5 0.25'));
      expect(numbers(weights), [0.5, 0.5, 0, 0]);
      click(msg('0.5 0.5')); // the middle
      expect(numbers(weights), [0, 0, 0, 0], reason: 'inside no node');
      gateway.sendList(inst, field, 0, '0.48 0.25');
      final w = numbers(weights);
      expect(w[0], greaterThan(w[1]), reason: 'nearer the first node');
      expect(w[1], greaterThan(0));
      expect(w.reduce((a, b) => a + b), closeTo(1, 1e-5));
      expect(numbers(at('.l', 200, 440)), hasLength(4), reason: 'distances');
      expect(graph.objects.map((o) => o.type), contains('~dac'));
    });

    test('preset: shipped slots recall, empty sends nothing, store', () {
      open('preset');
      final bank = at('.preset', 60, 680);
      final note = at('.i', 250, 140);
      final recalled = at('.i', 60, 740);
      click(at('.m', 170, 560)); // 1
      expect(value(note), '57');
      expect(value(at('.t', 60, 140)), 'on');
      expect(number(at('.slider', 440, 140)), closeTo(0.6, 1e-6));
      expect(number(at('.f', 340, 200)), closeTo(220, 0.01), reason: 'sent on');
      expect(value(recalled), '1');
      click(at('.m', 280, 560)); // 2
      expect((value(note), value(recalled)), ('52', '2'));
      click(at('.m', 390, 560)); // 5: empty
      expect((value(note), value(recalled)), ('52', '2'));
      gateway.sendInt(inst, note, 0, 64);
      click(at('.m', 500, 560)); // store 3
      expect(value(at('.i', 190, 740)), '3');
      click(at('.m', 60, 560)); // 0
      expect(value(note), '45');
      gateway.sendInt(inst, bank, 0, 3);
      expect(value(note), '64');
      final slots = gateway.objectState(inst, bank)!['slots']! as List;
      expect([for (final s in slots) (s as Map)['slot']], [0, 1, 2, 3]);
    });

    test('kslider: a cable note lights its key, release, stored velocity', () {
      open('kslider');
      final keys = at('.kslider', 60, 250);
      final pitch = at('.i', 60, 350);
      final velocity = at('.i', 260, 350);
      click(at('.m', 60, 140)); // 60
      expect((value(pitch), value(velocity)), ('60', '100'));
      expect(gateway.guiValueAt(inst, keys, 60), '100', reason: 'key down');
      click(msg('60 0'));
      expect((value(pitch), value(velocity)), ('60', '0'));
      expect(gateway.guiValueAt(inst, keys, 60), '0', reason: 'released');
      click(msg('40')); // velocity inlet
      expect(value(velocity), '0', reason: 'the right inlet is silent');
      click(msg('64'));
      expect((value(pitch), value(velocity)), ('64', '40'));
      click(msg('67 110'));
      expect((value(pitch), value(velocity)), ('67', '110'));
      gateway.sendInt(inst, keys, 0, 72);
      expect(value(velocity), '110', reason: 'the list set the velocity');
      click(msg('60 0'));
      click(at('.m', 60, 140)); // 60 now plays at 0: a release
      expect((value(pitch), value(velocity)), ('60', '0'));
      expect(graph.objects.map((o) => o.type), contains('~dac'));
    });

    test('nslider: sharps against flats, a chosen spelling, the range', () {
      open('nslider');
      final sharpPitch = at('.i', 60, 420);
      final sharpSign = at('.i', 140, 420);
      final flatPitch = at('.i', 240, 420);
      final flatSign = at('.i', 320, 420);
      click(at('.m', 60, 140)); // 61
      expect((value(sharpPitch), value(sharpSign)), ('61', '1'));
      expect((value(flatPitch), value(flatSign)), ('61', '-1'));
      click(msg('61 -1'));
      expect((value(sharpPitch), value(sharpSign)), ('61', '-1'));
      click(at('.m', 390, 140)); // set 1 1
      expect(value(sharpSign), '1', reason: 'respelled in place');
      click(at('.m', 280, 140)); // 90
      expect(value(sharpPitch), '90');
      expect(value(flatPitch), '72', reason: 'the staff covers 48 to 72');
      gateway.sendInt(inst, at('.nslider', 60, 250), 0, 60);
      click(at('.m', 390, 140)); // set 1 1
      expect(value(sharpSign), '0', reason: 'a white key is natural');
      expect(graph.objects.map((o) => o.type), contains('~dac'));
    });
  });

  test('every audio basics type has a tutorial (#494)', () {
    for (final type in [
      '~sine',
      '~saw',
      '~noise',
      '~line',
      '~adc',
      '~dac',
      '~+',
      '~-',
      '~*',
      '~/',
      '~clip',
      '~lp',
      '~hp',
      '~bp',
      '~vcf',
    ]) {
      expect(index.hasTutorial(type), isTrue, reason: type);
    }
  });

  // The audio tutorials are played the way a tutorial plays in the app:
  // mounted on master. The offline session renders a block at a time, and the
  // master meter reports the peak of what reached it.
  group('audio basics tutorials (#494) sound the way their notes say', () {
    late int inst;
    late PatcherGraphSnapshot graph;

    // Renders [blocks] blocks and returns the loudest master peak among them.
    double loudness([int blocks = 60]) {
      var peak = 0.0;
      for (var i = 0; i < blocks; i++) {
        System.instance
          ..renderOffline(1)
          ..update();
        final p = Channel.master.peakLinearPost();
        if (p > peak) peak = p;
      }
      return peak;
    }

    // The master peak of each of the next [blocks] blocks.
    List<double> peaks(int blocks) => [
      for (var i = 0; i < blocks; i++) loudness(1),
    ];

    // The mean of the per-block master peaks over [blocks] blocks, after 20
    // blocks for a change to settle. A stable level for noise and filters,
    // where the single loudest block varies from run to run (#525).
    double level([int blocks = 400]) {
      loudness(20);
      final p = peaks(blocks);
      return p.reduce((a, b) => a + b) / p.length;
    }

    void open(String slug) {
      inst = gateway.createInstance();
      gateway.parseJson(inst, jsonEncode(load(slug).payload.dump));
      graph = gateway.enumerate(inst);
      gateway.mountAsSource(inst);
      // libyse sets a new sound up on a worker thread, in wall-clock time;
      // an offline render outruns it, so wait until the sound is in the mix
      // before measuring anything (#525).
      waitUntil(() => gateway.isSourceReady(inst), step: () => loudness(1));
      expect(gateway.isSourceReady(inst), isTrue, reason: '$slug mounted');
    }

    tearDown(() {
      gateway.disposeInstance(inst);
      loudness(20); // and drains
    });

    int at(String type, double x, double y) => graph.objects
        .firstWhere(
          (o) => o.type == type && o.position == Offset(x, y),
          orElse: () => throw StateError('no $type at ($x, $y)'),
        )
        .handleId;
    // A message box by its text.
    int msg(String text) => graph.objects
        .firstWhere((o) => o.type == '.m' && o.args == text)
        .handleId;
    void click(int id) => gateway.sendBang(inst, id, 0);
    void toggle(int id, bool on) => gateway.sendInt(inst, id, 0, on ? 1 : 0);
    double number(int id) => double.parse(gateway.guiValue(inst, id));

    test('sine: silent until switched on, a set frequency, beating', () {
      open('sine');
      expect(loudness(), lessThan(1e-4), reason: 'both toggles start off');
      final freq = at('.f', 60, 200);
      toggle(at('.t', 170, 260), true);
      final one = loudness();
      click(at('.m', 170, 140)); // 440.
      expect(number(freq), 440);
      gateway.sendFloat(inst, at('.slider', 300, 140), 0, 0.5);
      expect(number(freq), closeTo(495, 1e-3), reason: 'scale 0 1 110 880');
      click(at('.m', 60, 140)); // 220.
      toggle(at('.t', 410, 380), true);
      // 220 against 222 Hz: the sum swells and fades twice a second.
      final beat = peaks(400);
      expect(beat.reduce(math.max), greaterThan(1.8 * one));
      expect(beat.reduce(math.min), lessThan(0.3 * one));
      // Note 2: an int sets the frequency too. Both at 222 Hz, no beating.
      final sine = at('~sine', 60, 260);
      gateway.sendInt(inst, sine, 0, 222);
      final still = peaks(400);
      expect(
        still.reduce(math.max) - still.reduce(math.min),
        lessThan(0.1 * one),
      );
      gateway.sendInt(inst, sine, 0, 220);
      // Note 4: two cables into one signal inlet are added (libYSE 3.2), so
      // both ~* straight into ~* 0.1 beat the same way as through ~+.
      final mix = at('~+', 60, 500);
      final level = at('~*', 60, 560);
      final left = at('~*', 60, 320);
      final right = at('~*', 300, 440);
      gateway
        ..disconnect(
          inst,
          fromHandleId: left,
          outlet: 0,
          toHandleId: mix,
          inlet: 0,
        )
        ..disconnect(
          inst,
          fromHandleId: right,
          outlet: 0,
          toHandleId: mix,
          inlet: 1,
        );
      expect(loudness(), lessThan(1e-4), reason: 'nothing reaches ~+');
      for (final from in [left, right]) {
        gateway.connect(
          inst,
          fromHandleId: from,
          outlet: 0,
          toHandleId: level,
          inlet: 0,
        );
      }
      final summed = peaks(400);
      expect(summed.reduce(math.max), greaterThan(1.8 * one));
      expect(summed.reduce(math.min), lessThan(0.3 * one));
    });

    test('saw: bipolar, brighter than the sine, the filter darkens it', () {
      open('saw');
      // The title note: a second inlet for the sync signal (libYSE 3.2).
      expect(gateway.inspect(inst, at('~saw', 60, 200)).inputKinds, [
        PatchPortKind.audio,
        PatchPortKind.audio,
      ]);
      final cutoff = at('.f', 340, 360);
      expect(number(cutoff), closeTo(4050, 1e-3), reason: 'loadmess 0.5');
      toggle(at('.t', 60, 140), true);
      final open8000 = (() {
        gateway.sendFloat(inst, at('.slider', 340, 140), 0, 1);
        return loudness(200);
      })();
      expect(open8000, greaterThan(0.1));
      gateway.sendFloat(inst, cutoff, 0, 2);
      // Centred on 0, a saw filtered at 2 Hz leaves almost nothing; a saw
      // from 0 to 1 would leave half its level as an offset.
      loudness(400);
      expect(loudness(), lessThan(0.05 * open8000), reason: 'bipolar');
      toggle(at('.t', 60, 140), false);
      toggle(at('.t', 200, 140), true);
      gateway.sendFloat(inst, cutoff, 0, 8000);
      final sine8000 = loudness(200);
      gateway.sendFloat(inst, cutoff, 0, 1000);
      final sine1000 = loudness(200);
      expect(sine1000, greaterThan(0.9 * sine8000), reason: 'barely changes');
    });

    test('noise: a level slider, raw against lowpass and bandpass', () {
      open('noise');
      expect(number(at('.slider', 480, 190)), closeTo(0.5, 1e-6));
      expect(loudness(), lessThan(1e-4));
      final raw = at('.t', 60, 140);
      toggle(raw, true);
      final full = level();
      expect(full, greaterThan(0.01));
      gateway.sendFloat(inst, at('.slider', 480, 190), 0, 0);
      expect(loudness(), lessThan(1e-4), reason: 'level 0');
      gateway.sendFloat(inst, at('.slider', 480, 190), 0, 0.5);
      toggle(raw, false);
      toggle(at('.t', 200, 140), true);
      final low = level();
      toggle(at('.t', 200, 140), false);
      toggle(at('.t', 340, 140), true);
      final band = level();
      expect(low, inExclusiveRange(0, 0.5 * full), reason: 'lp 500');
      expect(band, inExclusiveRange(0, 0.5 * full), reason: 'bp 1000 5');
    });

    test('line: fades, a held ramp, a list with its own time, an int', () {
      open('sig-line');
      final line = at('~line', 60, 220);
      expect(loudness(), lessThan(1e-4), reason: 'starts at 0');
      click(at('.m', 60, 140)); // 1. over 2000 ms
      final early = loudness(40);
      expect(early, greaterThan(0));
      final full = loudness(1200);
      expect(early, lessThan(0.3 * full), reason: 'a ramp, not a jump');
      click(at('.m', 170, 140)); // 0.
      loudness(300);
      click(at('.m', 280, 140)); // stop
      final held = loudness(5);
      expect(held, inExclusiveRange(0.1 * full, 0.95 * full));
      expect(loudness(300), closeTo(held, 0.02 * full), reason: 'held');
      click(at('.m', 410, 250)); // 10.
      click(at('.m', 170, 140)); // 0.
      loudness(40);
      expect(loudness(5), lessThan(0.01 * full), reason: 'a quick fade');
      // Note 4: the list's 500 ms, not the 10 waiting in the right inlet.
      click(msg('0.25 500'));
      expect(loudness(5), lessThan(0.1 * full), reason: 'a ramp, not 10 ms');
      loudness(400);
      expect(loudness(), closeTo(0.25 * full, 0.02 * full));
      // An int is a target too (since libYSE 3.2), over the 10 ms.
      gateway.sendInt(inst, line, 0, 1);
      loudness(40);
      expect(loudness(20), closeTo(full, 0.05 * full), reason: 'an int');
    });

    test(
      'adc and dac: two dacs sum, unconnected noise and adc stay silent',
      () {
        open('adc-dac');
        expect(
          number(at('.slider', 180, 470)),
          closeTo(1, 1e-6),
          reason: 'loadmess',
        );
        expect(
          loudness(),
          lessThan(1e-4),
          reason: 'the noise reaches no dac, and adc is silent as a source',
        );
        toggle(at('.t', 60, 140), true);
        final one = loudness(400);
        expect(one, greaterThan(0.05));
        toggle(at('.t', 300, 140), true);
        expect(loudness(400), greaterThan(1.5 * one), reason: 'the dacs sum');
        // The title note: 0 or stop to any ~dac switches the patch's audio
        // off, start or another number back on (libYSE 3.2).
        final dac = at('~dac', 300, 320);
        gateway.sendInt(inst, dac, 0, 0);
        loudness(20);
        expect(loudness(), lessThan(1e-4), reason: '0 switches it off');
        gateway.sendMessage(inst, dac, 0, 'start');
        expect(loudness(400), greaterThan(1.5 * one), reason: 'start');
        gateway.sendMessage(inst, at('~dac', 60, 320), 0, 'stop');
        loudness(20);
        expect(loudness(), lessThan(1e-4), reason: 'stop');
        gateway.sendInt(inst, dac, 0, 1);
        expect(loudness(400), greaterThan(1.5 * one), reason: 'a number');
      },
    );

    test(
      'signal math: gain, clip limits by float and int, ring modulation',
      () {
        open('signal-math');
        expect(loudness(), lessThan(1e-4));
        final slider = at('.slider', 440, 140);
        gateway.sendFloat(inst, slider, 0, 1);
        // A sine at full scale, through the bare ~- and ~clip -1 1, divided by
        // 8.
        final unit = loudness(200);
        expect(unit, greaterThan(0.05));
        click(at('.m', 360, 500)); // 0.2
        expect(loudness(200), closeTo(0.2 * unit, 0.01 * unit));
        click(at('.m', 250, 500)); // 1, an int
        expect(loudness(200), closeTo(unit, 0.01 * unit));
        gateway.sendFloat(inst, slider, 0, 0);
        toggle(at('.t', 330, 200), true);
        click(at('.m', 280, 140)); // 300.
        final ring = loudness(400);
        expect(ring, closeTo(unit, 0.05 * unit), reason: 'sine times sine');
        gateway.sendFloat(inst, slider, 0, 1);
        expect(loudness(400), lessThan(1.01 * unit), reason: 'clipped at 1');
        // Note 3: dividing by 0 sends 0 (libYSE 3.2).
        gateway.sendFloat(inst, at('~/', 60, 620), 1, 0);
        expect(loudness(200), lessThan(1e-4), reason: 'divided by 0');
      },
    );

    test('lp and hp: the cutoff from the slider, the two halves', () {
      open('lp-hp');
      final cutoff = at('.f', 340, 360);
      final slider = at('.slider', 340, 140);
      expect(number(cutoff), closeTo(1000, 1e-3), reason: 'loadmess 0.2');
      final low = at('.t', 60, 140);
      final high = at('.t', 200, 140);
      toggle(low, true);
      final lp1000 = level();
      gateway.sendFloat(inst, slider, 0, 1);
      expect(number(cutoff), closeTo(5000, 1e-3));
      final lp5000 = level();
      expect(lp5000, greaterThan(lp1000), reason: 'more of the hiss');
      toggle(low, false);
      toggle(high, true);
      gateway.sendFloat(inst, slider, 0, 0.02); // 100 Hz
      final hp100 = level();
      toggle(high, false);
      toggle(low, true);
      final lp100 = level();
      expect(lp100, lessThan(0.5 * lp1000), reason: 'a rumble');
      expect(hp100, greaterThan(3 * lp100), reason: 'hp keeps the rest');
    });

    test('bp and vcf: a band over noise, a resonant sweep over a saw', () {
      open('bp-vcf');
      expect(loudness(), lessThan(1e-4));
      toggle(at('.t', 60, 140), true);
      final wide = level();
      expect(wide, greaterThan(0.01));
      click(at('.m', 280, 140)); // Q 10.
      final narrow = level();
      expect(narrow, inExclusiveRange(0, wide), reason: 'a narrower band');
      click(at('.m', 170, 140)); // Q 1.
      toggle(at('.t', 60, 140), false);
      toggle(at('.t', 60, 400), true);
      // Each level spans one 4 s cycle of the 0.25 Hz sweep, so where the
      // sweep stands does not matter.
      final sweep = (4 * 48000 / System.blockSize).ceil();
      final soft = level(sweep);
      expect(soft, greaterThan(0.01), reason: 'the vcf sweeps');
      click(at('.m', 280, 400)); // 20.
      expect(level(sweep), inExclusiveRange(0, soft), reason: 'narrower');
      // Sharpness 0 passes the saw through unfiltered, at full level.
      gateway.sendFloat(inst, at('~vcf', 250, 580), 2, 0);
      expect(level(sweep), greaterThan(soft));
    });
  });

  test('every control math type has a tutorial (#495)', () {
    for (final type in [
      '.+', '.-', '.*', './', '.%', '.!-', '.!/', //
      '.==', '.!=', '.<', '.<=', '.>', '.>=', //
      '.&&', '.||', '.&', '.|', '.<<', '.>>', //
      '.abs', '.round', '.clip', '.scale', '.zmap', //
      '.sin', '.cos', '.tan', '.asin', '.acos', '.atan', '.atan2', //
      '.sinh', '.cosh', '.tanh', '.asinh', '.acosh', '.atanh', //
      '.pow', '.sqrt', '.expr', '.vexpr', //
      '.mtof', '.ftom', '.atodb', '.dbtoa',
    ]) {
      expect(index.hasTutorial(type), isTrue, reason: type);
    }
  });

  group('control math tutorials (#495) do what their notes say', () {
    late int inst;
    late PatcherGraphSnapshot graph;

    double loudness([int blocks = 200]) {
      var peak = 0.0;
      for (var i = 0; i < blocks; i++) {
        System.instance
          ..renderOffline(1)
          ..update();
        final p = Channel.master.peakLinearPost();
        if (p > peak) peak = p;
      }
      return peak;
    }

    void open(String slug, {bool mount = false}) {
      inst = gateway.createInstance();
      gateway.parseJson(inst, jsonEncode(load(slug).payload.dump));
      graph = gateway.enumerate(inst);
      if (!mount) return;
      gateway.mountAsSource(inst);
      // Wait for the sound to join the mix before measuring (#525).
      waitUntil(() => gateway.isSourceReady(inst), step: () => loudness(1));
      expect(gateway.isSourceReady(inst), isTrue, reason: '$slug mounted');
      loudness(20);
    }

    tearDown(() {
      gateway.disposeInstance(inst);
      loudness(20);
    });

    int at(String type, double x, double y) => graph.objects
        .firstWhere(
          (o) => o.type == type && o.position == Offset(x, y),
          orElse: () => throw StateError('no $type at ($x, $y)'),
        )
        .handleId;
    // A message box by its text: each tutorial's are unique.
    int msg(String text) => graph.objects
        .singleWhere((o) => o.type == '.m' && o.args == text)
        .handleId;
    void click(int id) => gateway.sendBang(inst, id, 0);
    String value(int id) => gateway.guiValue(inst, id);
    double number(int id) => double.parse(value(id));
    List<double> numbers(int id) => [
      for (final t in value(id).split(' '))
        if (t.isNotEmpty) double.parse(t),
    ];
    List<double> row(String type, double y, List<double> xs) => [
      for (final x in xs) number(at(type, x, y)),
    ];
    const six = [60.0, 150.0, 240.0, 330.0, 420.0, 510.0];

    test('arithmetic: hot and cold, trigger b f, swapped, by zero', () {
      open('arithmetic');
      final sum = at('.f', 60, 270);
      click(msg('3'));
      expect(number(sum), 13, reason: 'the argument is the right operand');
      click(msg('100'));
      expect(number(sum), 13, reason: 'cold');
      gateway.sendBang(inst, at('.+', 60, 220), 0);
      expect(number(sum), 13, reason: 'a bang on the left sends nothing');
      click(msg('7'));
      expect(number(sum), 107);
      click(msg('2'));
      click(msg('5'));
      expect(number(at('.f', 60, 550)), 7);
      click(msg('8'));
      expect(number(at('.f', 60, 550)), 10, reason: 'both inlets hot');
      click(msg('10'));
      final r = row('.f', 790, six);
      expect(r.sublist(0, 5), [6, 40, 2.5, 2, -6]);
      expect(r[5], closeTo(0.4, 1e-6));
      click(msg('-7'));
      expect(number(at('.f', 330, 790)), -3, reason: 'the sign of the left');
      expect(value(at('.f', 330, 790)), isNot(contains('.5')));
      click(msg('0'));
      click(msg('10'));
      expect(row('.f', 790, six), [10, 0, 0, 0, -10, 0]);
      gateway.sendInt(inst, at('.!/', 510, 740), 1, 4);
      gateway.sendInt(inst, at('.!/', 510, 740), 0, 0);
      expect(number(at('.f', 510, 790)), 0, reason: '!/ by a left 0');
    });

    test('comparison: 0 or 1, a threshold crossing once, a gate', () {
      open('comparison');
      click(msg('3'));
      expect(row('.i', 330, six), [0, 1, 1, 1, 0, 0]);
      click(msg('5'));
      expect(row('.i', 330, six), [1, 0, 0, 1, 0, 1]);
      click(msg('5.5'));
      expect(row('.i', 330, six), [0, 1, 0, 0, 1, 1], reason: 'not truncated');
      click(msg('8'));
      expect(row('.i', 330, six), [0, 1, 0, 0, 1, 1]);
      final slider = at('.slider', 60, 410);
      final passed = at('.i', 330, 750);
      click(msg('42'));
      expect(value(passed), '0', reason: 'closed');
      // >= answers on every move; change lets each crossing through once.
      // Count what reaches the two buttons.
      final sel = at('.sel', 60, 750);
      int counter(int outlet) {
        final c = gateway.createObject(inst, '.counter');
        gateway.connect(
          inst,
          fromHandleId: sel,
          outlet: outlet,
          toHandleId: c,
          inlet: 0,
        );
        final shown = gateway.createObject(inst, '.i');
        gateway.connect(
          inst,
          fromHandleId: c,
          outlet: 0,
          toHandleId: shown,
          inlet: 0,
        );
        return shown;
      }

      final rises = counter(0);
      final falls = counter(1);
      final answers = <String>[];
      for (final v in [0.2, 0.6, 0.7, 0.9, 0.4, 0.3, 0.8]) {
        gateway.sendFloat(inst, slider, 0, v);
        answers.add(value(at('.i', 60, 630)));
      }
      expect(answers, ['0', '1', '1', '1', '0', '0', '1']);
      expect((value(rises), value(falls)), ('2', '1'), reason: 'crossings');
      click(msg('42'));
      expect(value(passed), '42', reason: 'opened by the comparison');
    });

    test('logic: toggles, bits, shifts, packing and unpacking', () {
      open('logic');
      final and = at('.i', 60, 320);
      final or = at('.i', 170, 320);
      gateway.sendInt(inst, at('.t', 60, 160), 0, 1);
      expect((value(and), value(or)), ('0', '1'));
      gateway.sendInt(inst, at('.t', 200, 160), 0, 1);
      expect((value(and), value(or)), ('1', '1'), reason: 'both answer');
      gateway.sendInt(inst, at('.i', 60, 210), 0, 7);
      expect(value(and), '1', reason: 'any non-zero number is true');
      gateway.sendInt(inst, at('.t', 200, 160), 0, 0);
      expect(value(and), '0');
      gateway.sendBang(inst, at('.&&', 60, 270), 0);
      expect(value(and), '0', reason: 'a bang works nothing out');
      click(msg('12'));
      expect(
        (value(at('.i', 60, 500)), value(at('.i', 170, 500))),
        ('8', '14'),
      );
      click(msg('6'));
      expect(
        (value(at('.i', 300, 500)), value(at('.i', 410, 500))),
        ('12', '3'),
      );
      click(msg('-8'));
      expect(
        (value(at('.i', 300, 500)), value(at('.i', 410, 500))),
        ('-16', '-4'),
      );
      click(msg('2'));
      click(msg('5'));
      expect(value(at('.i', 60, 790)), '37');
      expect((value(at('.i', 60, 900)), value(at('.i', 200, 900))), ('2', '5'));
      click(msg('9'));
      click(msg('15'));
      expect(value(at('.i', 60, 790)), '159');
      expect(
        (value(at('.i', 60, 900)), value(at('.i', 200, 900))),
        ('9', '15'),
      );
    });

    test('range: abs, a grid, limits, scale past the range, zmap, a curve', () {
      open('range');
      const xs = [60.0, 170.0, 300.0];
      click(msg('-3.5'));
      expect(row('.f', 330, xs), [3.5, -3.5, 0]);
      click(msg('0.37'));
      expect(row('.f', 330, xs)[1], 0.25);
      click(msg('150'));
      expect(row('.f', 330, xs), [150, 150, 100]);
      click(msg('0.5'));
      click(msg('0.37'));
      expect(number(at('.f', 170, 330)), 0.5, reason: 'a grid of halves');
      gateway.sendFloat(inst, at('.clip', 300, 280), 2, 0.2);
      click(msg('0.37'));
      expect(number(at('.f', 300, 330)), closeTo(0.2, 1e-6), reason: 'high');
      click(msg('64'));
      expect(number(at('.f', 60, 570)), closeTo(0.5, 0.01));
      click(msg('160'));
      expect(number(at('.f', 60, 570)), closeTo(1.26, 0.005));
      expect(number(at('.f', 300, 570)), 1);
      final slider = at('.slider', 60, 650);
      gateway.sendFloat(inst, slider, 0, 0.5);
      expect(number(at('.f', 140, 700)), closeTo(1650, 1e-3));
      expect(number(at('.f', 140, 810)), closeTo(875, 1e-3));
    });

    test('math functions: twelve answers, finite, the LFO, pow, atan2', () {
      open('math-functions', mount: true);
      click(msg('0.5'));
      final top = row('.f', 330, six);
      final bottom = row('.f', 440, six);
      final want = [
        math.sin(0.5), math.cos(0.5), math.tan(0.5), //
        math.asin(0.5), math.acos(0.5), math.atan(0.5),
      ];
      for (var i = 0; i < 6; i++) {
        expect(top[i], closeTo(want[i], 1e-5), reason: 'row 1 #$i');
      }
      expect(bottom[2], closeTo(0.462117, 1e-5), reason: 'tanh');
      expect(bottom[4], 0, reason: 'acosh below 1');
      click(msg('2.'));
      expect([row('.f', 330, six)[3], row('.f', 330, six)[4]], [0, 0]);
      expect(row('.f', 440, six)[5], 0, reason: 'atanh outside -1 to 1');
      expect(row('.f', 440, six)[4], closeTo(1.316958, 1e-5), reason: 'acosh');
      click(msg('-3'));
      expect(row('.f', 440, six)[4], 0);
      expect(row('.f', 440, six)[2], closeTo(-0.995055, 1e-5));
      // The LFO, stepped by hand: 10 steps is a quarter circle, the top.
      expect(loudness(), lessThan(1e-4), reason: 'silent until switched on');
      final counter = at('.counter', 60, 620);
      for (var i = 0; i < 10; i++) {
        click(counter);
      }
      expect(number(at('.f', 200, 780)), closeTo(1, 1e-4), reason: 'sin');
      expect(number(at('.f', 60, 890)), closeTo(600, 0.01), reason: 'Hz');
      for (var i = 0; i < 30; i++) {
        click(counter);
      }
      expect(number(at('.f', 60, 890)), closeTo(450, 0.01), reason: 'wrapped');
      gateway.sendInt(inst, at('.t', 60, 520), 0, 1);
      expect(loudness(), greaterThan(0.05), reason: 'the sine on master');
      gateway.sendInt(inst, at('.t', 60, 520), 0, 0);
      gateway.sendFloat(inst, at('.slider', 330, 520), 0, 0.5);
      expect(number(at('.f', 420, 570)), 0.125);
      expect(number(at('.f', 520, 570)), closeTo(0.707107, 1e-5));
      click(msg('1.'));
      expect(number(at('.f', 330, 940)), closeTo(math.pi / 2, 1e-5));
      expect(number(at('.f', 330, 1050)), closeTo(90, 1e-3));
      click(msg('-1.'));
      expect(number(at('.f', 330, 1050)), closeTo(135, 1e-3));
    });

    test('expr: two inlets, int and float, a list, vexpr item by item', () {
      open('expr');
      final out = at('.f', 60, 270);
      click(msg('1'));
      expect(number(out), 0, reason: 'only stored');
      click(msg('3'));
      expect(number(out), 7);
      gateway.sendInt(inst, at('.expr', 60, 220), 1, 4);
      gateway.sendBang(inst, at('.expr', 60, 220), 0);
      expect(number(out), 10, reason: 'a bang works it out again');
      click(msg('7'));
      expect((number(at('.f', 60, 450)), number(at('.f', 250, 450))), (3, 3.5));
      click(msg('3 4'));
      expect(number(at('.f', 60, 680)), 5);
      final list = at('.l', 60, 920);
      click(msg('10 20 30'));
      click(msg('1 2 3'));
      expect(numbers(list), [10, 40, 90]);
      click(msg('2'));
      click(msg('1 2 3'));
      expect(numbers(list), [2, 4, 6]);
      // What the title note promises about expressions the engine can't read.
      final probe = gateway.createObject(
        inst,
        '.expr',
        args: r'$f1 > 2 ? 10 : 20',
      );
      final seen = gateway.createObject(inst, '.f', args: '5');
      gateway.connect(
        inst,
        fromHandleId: probe,
        outlet: 0,
        toHandleId: seen,
        inlet: 0,
      );
      gateway.sendInt(inst, probe, 0, 4);
      expect(number(seen), 0, reason: '?: sends 0 on libYSE 3.1.0');
    });

    test('conversions: keys to Hz, a decibel fader, back again', () {
      open('conversions', mount: true);
      expect(loudness(), lessThan(1e-4), reason: 'the fader starts down');
      final keys = at('.kslider', 60, 160);
      final hz = at('.f', 60, 310);
      gateway.sendInt(inst, keys, 0, 69);
      expect(number(hz), closeTo(440, 1e-3));
      gateway.sendInt(inst, keys, 0, 81);
      expect(number(hz), closeTo(880, 1e-3));
      final fader = at('.slider', 400, 160);
      gateway.sendFloat(inst, fader, 0, 1);
      expect(number(at('.f', 400, 380)), closeTo(100, 1e-4));
      expect(number(at('.f', 400, 480)), closeTo(1, 1e-4));
      final full = loudness();
      expect(full, greaterThan(0.1));
      gateway.sendFloat(inst, fader, 0, 0.5);
      expect(number(at('.f', 400, 480)), closeTo(0.1, 1e-4), reason: '80 dB');
      expect(loudness(), closeTo(0.1 * full, 0.02 * full));
      gateway.sendFloat(inst, fader, 0, 0);
      expect(number(at('.f', 400, 480)), closeTo(0.01, 1e-5), reason: '-40');
      click(msg('440.'));
      expect(number(at('.f', 60, 750)), closeTo(69, 1e-4));
      click(msg('452.89'));
      expect(number(at('.f', 60, 750)), closeTo(69.5, 1e-3));
      click(msg('0.'));
      expect(number(at('.f', 60, 750)), -1500);
      final db = at('.f', 60, 940);
      final dbfs = at('.f', 60, 1050);
      click(msg('1'));
      expect((number(db), number(dbfs)), (100, 0));
      click(msg('0.5'));
      expect(number(dbfs), closeTo(-6.02, 0.01));
      click(msg('0.01'));
      expect(number(dbfs), closeTo(-40, 1e-3));
      gateway.sendInt(inst, at('.atodb', 60, 890), 0, 0);
      expect(number(db), 0, reason: 'finite: 0 dB, not minus infinity');
    });
  });

  test('every stateful math type has a tutorial (#496)', () {
    for (final type in [
      '.counter', '.accum', '.change', '.togedge', //
      '.past', '.peak', '.trough', '.maximum', '.minimum', //
      '.mean', '.histo', '.anal', '.slide', '.linedrive', //
      '.div', '.swap', '.pong', '.cartopol', '.poltocar',
    ]) {
      expect(index.hasTutorial(type), isTrue, reason: type);
    }
  });

  group('stateful math tutorials (#496) do what their notes say', () {
    late int inst;
    late PatcherGraphSnapshot graph;

    double loudness([int blocks = 200]) {
      var peak = 0.0;
      for (var i = 0; i < blocks; i++) {
        System.instance
          ..renderOffline(1)
          ..update();
        final p = Channel.master.peakLinearPost();
        if (p > peak) peak = p;
      }
      return peak;
    }

    void open(String slug, {bool mount = false}) {
      inst = gateway.createInstance();
      gateway.parseJson(inst, jsonEncode(load(slug).payload.dump));
      graph = gateway.enumerate(inst);
      if (!mount) return;
      gateway.mountAsSource(inst);
      // Wait for the sound to join the mix before measuring (#525).
      waitUntil(() => gateway.isSourceReady(inst), step: () => loudness(1));
      expect(gateway.isSourceReady(inst), isTrue, reason: '$slug mounted');
      loudness(20);
    }

    tearDown(() {
      gateway.disposeInstance(inst);
      loudness(20);
    });

    int at(String type, double x, double y) => graph.objects
        .firstWhere(
          (o) => o.type == type && o.position == Offset(x, y),
          orElse: () => throw StateError('no $type at ($x, $y)'),
        )
        .handleId;
    // A message box by its text: each tutorial's are unique.
    int msg(String text) => graph.objects
        .singleWhere((o) => o.type == '.m' && o.args == text)
        .handleId;
    void click(int id) => gateway.sendBang(inst, id, 0);
    String value(int id) => gateway.guiValue(inst, id);
    double number(int id) => double.parse(value(id));
    List<double> numbers(int id) => [
      for (final t in value(id).split(' '))
        if (t.isNotEmpty) double.parse(t),
    ];
    // A counter wired to [outlet] of [from], counting what leaves it.
    int tally(int from, int outlet) {
      final c = gateway.createObject(inst, '.counter');
      final t = gateway.createObject(inst, '.trigger', args: 'b');
      gateway
        ..connect(
          inst,
          fromHandleId: from,
          outlet: outlet,
          toHandleId: t,
          inlet: 0,
        )
        ..connect(inst, fromHandleId: t, outlet: 0, toHandleId: c, inlet: 0);
      return c;
    }

    test('counter: bangs, a set count, the step, reset, wrap, fold, steps', () {
      open('counter', mount: true);
      final count = at('.i', 60, 270);
      final button = at('.b', 60, 160);
      final seen = <String>[];
      for (var i = 0; i < 3; i++) {
        click(button);
        seen.add(value(count));
      }
      expect(seen, ['1', '2', '3'], reason: 'start 0 plus the step');
      click(msg('20'));
      expect(value(count), '20');
      click(button);
      expect(value(count), '21');
      click(msg('3'));
      click(button);
      expect(value(count), '24', reason: 'step 3');
      click(msg('-1'));
      click(button);
      expect(value(count), '23', reason: 'counting down');
      click(msg('reset'));
      expect(value(count), '23', reason: 'reset sends nothing');
      click(button);
      expect(value(count), '-1', reason: 'the start value plus the step');
      final wrapped = <String>[];
      final folded = <String>[];
      for (var i = 0; i < 7; i++) {
        click(at('.b', 60, 350));
        wrapped.add(value(at('.i', 60, 510)));
        folded.add(value(at('.i', 170, 510)));
      }
      expect(wrapped, ['1', '2', '3', '0', '1', '2', '3']);
      expect(folded, ['1', '2', '3', '2', '1', '0', '1']);
      // The sequencer, stepped by hand: metro runs in real time.
      expect(loudness(), lessThan(1e-4), reason: 'silent until switched on');
      final clock = at('.counter', 60, 690);
      final steps = <String>[];
      final hz = <double>[];
      for (var i = 0; i < 8; i++) {
        click(clock);
        steps.add(value(at('.i', 200, 740)));
        hz.add(number(at('.f', 170, 920)));
      }
      expect(steps, ['1', '2', '3', '0', '1', '2', '3', '0']);
      final want = [
        64,
        67,
        72,
        60,
      ].map((n) => 440 * math.pow(2, (n - 69) / 12));
      for (var i = 0; i < 8; i++) {
        expect(hz[i], closeTo(want.elementAt(i % 4), 0.01), reason: 'step $i');
      }
      expect(value(at('.i', 500, 910)), '2', reason: 'two bars: the carry');
      gateway.sendInt(inst, at('.t', 60, 590), 0, 1);
      expect(loudness(), greaterThan(0.05), reason: 'the sequence on master');
      gateway.sendInt(inst, at('.t', 60, 590), 0, 0);
    });

    test('accum: add, multiply, replace, reset, a running sum, a fade', () {
      open('accum');
      final out = at('.f', 60, 330);
      final button = at('.b', 60, 220);
      click(button);
      expect(number(out), 10, reason: 'the argument');
      click(msg('5'));
      expect(number(out), 10, reason: 'adds without sending');
      click(button);
      expect(number(out), 15);
      click(msg('1'));
      click(msg('1'));
      click(button);
      expect(number(out), 17);
      click(msg('2'));
      click(button);
      expect(number(out), 34, reason: 'multiplied');
      click(msg('0.5'));
      click(button);
      expect(number(out), 17);
      click(msg('100'));
      expect(number(out), 100, reason: 'replaced and sent');
      click(msg('reset'));
      expect(number(out), 100, reason: 'reset sends nothing');
      click(button);
      expect(number(out), 10);
      final sum = at('.f', 60, 580);
      final sums = <double>[];
      for (final m in ['3', '4', '10']) {
        click(msg(m));
        sums.add(number(sum));
      }
      expect(sums, [3, 7, 17]);
      click(msg('0'));
      click(msg('4'));
      expect(number(sum), 4, reason: 'started again');
      final fade = at('.f', 60, 820);
      final fades = <double>[];
      for (var i = 0; i < 3; i++) {
        click(at('.b', 60, 660));
        fades.add(number(fade));
      }
      expect(fades[0], closeTo(0.8, 1e-6));
      expect(fades[1], closeTo(0.64, 1e-6));
      expect(fades[2], closeTo(0.512, 1e-6));
      click(msg('1.'));
      click(at('.b', 60, 660));
      expect(number(fade), closeTo(0.8, 1e-6), reason: 'from 1 again');
    });

    test('change togedge: repeats filtered, leaving and returning to 0', () {
      open('change-togedge');
      final slider = at('.slider', 60, 160);
      for (final v in [0.0, 0.05, 0.1, 0.2, 0.3, 0.35, 0.4, 0.6, 0.7]) {
        gateway.sendFloat(inst, slider, 0, v);
      }
      expect(value(at('.i', 300, 380)), '9', reason: 'every move arrives');
      // 0 0 0 1 1 1 2 2 3, against a starting 0: 1, 2 and 3 pass.
      expect(value(at('.i', 420, 380)), '3', reason: 'only the changes pass');
      expect(number(at('.f', 140, 330)), 3);
      final change = at('.change', 60, 540);
      final rises = at('.i', 150, 700);
      final falls = at('.i', 250, 700);
      final passed = tally(change, 0);
      click(msg('1'));
      expect((value(passed), value(rises), value(falls)), ('1', '1', '0'));
      click(msg('2'));
      expect((value(passed), value(rises), value(falls)), ('2', '1', '0'));
      click(msg('0'));
      expect((value(passed), value(rises), value(falls)), ('3', '1', '1'));
      click(msg('0'));
      expect((value(passed), value(rises), value(falls)), ('3', '1', '1'));
      final on = at('.i', 360, 650);
      final off = at('.i', 470, 650);
      expect((value(on), value(off)), ('1', '1'), reason: '1 2 is one on');
      click(msg('0.5'));
      expect((value(on), value(off)), ('2', '1'), reason: '0.5 counts as on');
      click(at('.b', 500, 480));
      expect((value(on), value(off)), ('2', '2'), reason: 'a bang flips off');
      click(at('.b', 500, 480));
      expect((value(on), value(off)), ('3', '2'), reason: 'and on again');
    });

    test('extremes: a threshold once, records, larger and smaller', () {
      open('extremes');
      final slider = at('.slider', 60, 160);
      final crossings = at('.i', 140, 330);
      for (final v in [0.2, 0.5, 0.6, 0.8, 0.55, 0.3, 0.7]) {
        gateway.sendFloat(inst, slider, 0, v);
      }
      expect(value(crossings), '2', reason: 'at 50, and again after 30');
      click(msg('clear'));
      gateway.sendFloat(inst, slider, 0, 0.75);
      expect(value(crossings), '3', reason: 'clear re-arms above 50');
      final peaks = <String>[];
      final troughs = <String>[];
      final newPeak = <String>[];
      final newTrough = <String>[];
      for (final m in ['5', '3', '9', '1']) {
        click(msg(m));
        peaks.add(value(at('.f', 60, 540)));
        newPeak.add(value(at('.i', 150, 540)));
        troughs.add(value(at('.f', 300, 540)));
        newTrough.add(value(at('.i', 390, 540)));
      }
      expect(peaks.map(double.parse), [5, 5, 9, 9]);
      expect(newPeak, ['1', '0', '1', '0']);
      expect(troughs.map(double.parse), [5, 3, 3, 1]);
      expect(newTrough, ['1', '1', '0', '1']);
      click(msg('reset'));
      gateway.sendBang(inst, at('.peak', 60, 480), 0);
      gateway.sendBang(inst, at('.trough', 300, 480), 0);
      expect(
        (number(at('.f', 60, 540)), number(at('.f', 300, 540))),
        (0, 128),
        reason: 'reset goes back to 0 and 128',
      );
      final mx = at('.f', 60, 800);
      final mn = at('.f', 200, 800);
      click(msg('4'));
      expect((number(mx), number(mn)), (6, 4));
      click(msg('12'));
      expect((number(mx), number(mn)), (12, 6));
      click(msg('20'));
      click(msg('12'));
      expect((number(mx), number(mn)), (20, 12));
      click(msg('4 17 8 2'));
      expect((number(mx), number(mn)), (17, 2), reason: 'a list');
      click(msg('4'));
      expect((number(mx), number(mn)), (8, 4), reason: 'second largest');
    });

    test('statistics: an average, a histogram, pairs into prob', () {
      open('statistics');
      final mean = at('.f', 60, 270);
      final count = at('.i', 150, 270);
      final means = <double>[];
      for (final m in ['2', '4', '9']) {
        click(msg(m));
        means.add(number(mean));
      }
      expect(means, [2, 3, 5]);
      expect(value(count), '3');
      click(msg('reset'));
      click(msg('4'));
      expect((number(mean), value(count)), (4, '1'), reason: 'reset');
      click(msg('1 2 3 10'));
      expect((number(mean), value(count)), (4, '4'), reason: 'a list');
      click(msg('9'));
      expect(number(mean), 5, reason: '(1+2+3+10+9)/5');
      final histo = at('.l', 60, 470);
      final rejects = at('.i', 200, 520);
      final counts = <String>[];
      for (final m in ['1', '3', '3', '6']) {
        click(msg(m));
        counts.add(value(histo));
      }
      expect(counts, ['1 1', '3 1', '3 2', '6 1']);
      click(msg('12'));
      expect(value(rejects), '1', reason: 'outside 0 to 7');
      expect(value(histo), '6 1');
      click(msg('clear'));
      click(msg('3'));
      expect(value(histo), '3 1', reason: 'cleared');
      final pairs = <String>[];
      for (final m in ['60', '62', '60', '62', '64']) {
        click(msg(m));
        pairs.add(value(at('.l', 60, 670)));
      }
      expect(pairs, ['', '60 62 1', '62 60 1', '60 62 2', '62 64 1']);
      final prob = at('.prob', 300, 680);
      final stuck = tally(prob, 1);
      final jumps = tally(prob, 0);
      // Follow the chain bang by bang: what may come next from where it is.
      // From 64 nothing ever followed, so that bang sends nothing, bangs the
      // stuck outlet, and the chain is back at 60.
      var state = '60';
      final seen = <String>{};
      var dead = 0;
      for (var i = 0; i < 60; i++) {
        final before = value(jumps);
        click(at('.b', 390, 620));
        final now = value(at('.i', 300, 730));
        if (state == '64') {
          expect(value(jumps), before, reason: 'a dead end sends nothing');
          dead++;
          expect(value(stuck), '$dead');
          state = '60';
          continue;
        }
        final allowed = state == '60' ? {'62'} : {'60', '64'};
        expect(allowed, contains(now), reason: 'from $state');
        seen.add(now);
        state = now;
      }
      expect(seen, {'60', '62', '64'});
      expect(dead, greaterThan(0));
    });

    test('slide linedrive: slides, jitter, the curve, line to a sine', () {
      open('slide-linedrive', mount: true);
      final out = at('.f', 60, 270);
      click(msg('100'));
      expect(number(out), closeTo(33.333, 1e-3));
      click(msg('100'));
      expect(number(out), closeTo(55.556, 1e-3));
      click(at('.b', 280, 160));
      expect(number(out), closeTo(70.370, 1e-3), reason: 'the button');
      click(msg('0'));
      expect(number(out), closeTo(70.370 * 11 / 12, 1e-3), reason: 'a 12th');
      // Jitter: random stepped by hand, metro runs in real time.
      final random = at('.random', 60, 450);
      final raw = <double>[];
      final smooth = <double>[];
      for (var i = 0; i < 200; i++) {
        click(random);
        raw.add(number(at('.f', 200, 450)));
        smooth.add(number(at('.f', 60, 560)));
      }
      double spread(List<double> xs) {
        final tail = xs.sublist(100);
        return tail.reduce(math.max) - tail.reduce(math.min);
      }

      for (final r in raw) {
        expect(r, inInclusiveRange(0, 99));
      }
      expect(spread(smooth), lessThan(0.6 * spread(raw)), reason: 'smoothed');
      final slider = at('.slider', 60, 650);
      gateway.sendFloat(inst, slider, 0, 1);
      expect(number(at('.f', 140, 760)), closeTo(2000, 1e-2));
      expect(numbers(at('.l', 300, 820)), [closeTo(2000, 1e-2), 300]);
      gateway.sendFloat(inst, slider, 0, 0.5);
      expect(
        number(at('.f', 140, 760)),
        closeTo(2000 * math.pow(1.06, -63.5), 0.01),
      );
      expect(number(at('.f', 140, 760)), closeTo(49, 0.5), reason: 'about 49');
      gateway.sendFloat(inst, slider, 0, (127 - 12) / 127);
      expect(
        number(at('.f', 140, 760)),
        closeTo(2000 / math.pow(1.06, 12), 0.01),
      );
      expect(number(at('.f', 140, 760)), closeTo(1000, 10), reason: '12 halve');
      // line glides on the audio clock: render, and watch it arrive.
      final glide = at('.f', 140, 930);
      loudness(400);
      expect(number(glide), closeTo(2000 / math.pow(1.06, 12), 0.01));
      gateway.sendFloat(inst, slider, 0, 1);
      final path = <double>[];
      for (var i = 0; i < 40; i++) {
        loudness(10);
        path.add(number(glide));
      }
      expect(path.last, closeTo(2000, 1e-3), reason: 'arrives in 300 ms');
      expect(path.where((v) => v > 1000 && v < 1990), isNotEmpty);
      expect(loudness(), lessThan(1e-4), reason: 'silent until switched on');
      gateway.sendInt(inst, at('.t', 300, 880), 0, 1);
      expect(loudness(), greaterThan(0.1), reason: 'the sine on master');
      gateway.sendInt(inst, at('.t', 300, 880), 0, 0);
    });

    test('div swap pong: whole parts, a crossed pair, fold wrap clip', () {
      open('div-swap-pong');
      final q = at('.i', 60, 270);
      final r = at('.i', 170, 270);
      click(msg('17'));
      expect((value(q), value(r)), ('3', '2'));
      click(msg('-17'));
      expect((value(q), value(r)), ('-3', '-2'));
      click(msg('0'));
      click(msg('17'));
      expect(value(q), '0', reason: 'divided by 0');
      click(msg('7'));
      expect(value(at('.l', 60, 570)), isEmpty, reason: 'stored only');
      click(msg('3'));
      expect((number(at('.f', 60, 460)), number(at('.f', 170, 460))), (7, 3));
      expect(numbers(at('.l', 60, 570)), [7, 3]);
      List<double> pongs() => [
        for (final x in [60.0, 200.0, 340.0]) number(at('.f', x, 810)),
      ];
      click(msg('13'));
      expect(pongs(), [7, 3, 10]);
      click(msg('-3'));
      expect(pongs(), [3, 7, 0]);
      click(msg('25'));
      expect(pongs(), [5, 5, 10]);
    });

    test('cartopol poltocar: the pad in polar form, back, and a circle', () {
      open('cartopol-poltocar');
      final pad = at('.xyslider', 60, 160);
      final amp = at('.f', 60, 430);
      final angle = at('.f', 170, 430);
      final degrees = at('.f', 170, 540);
      gateway.sendList(inst, pad, 0, '0.6 0.8');
      expect(number(amp), closeTo(1, 1e-5));
      expect(number(angle), closeTo(math.atan2(0.8, 0.6), 1e-5));
      expect(number(at('.f', 60, 650)), closeTo(0.6, 1e-5), reason: 'x back');
      expect(number(at('.f', 170, 650)), closeTo(0.8, 1e-5), reason: 'y back');
      gateway.sendList(inst, pad, 0, '-1 0');
      expect(number(angle), closeTo(math.pi, 1e-5), reason: 'straight left');
      expect(number(degrees), closeTo(180, 1e-3));
      gateway.sendList(inst, pad, 0, '0 -0.5');
      expect(number(degrees), closeTo(-90, 1e-3), reason: 'below: negative');
      expect(number(amp), closeTo(0.5, 1e-5));
      final clock = at('.counter', 330, 260);
      final angles = <double>[];
      for (var i = 0; i < 40; i++) {
        click(clock);
        expect(number(amp), closeTo(0.8, 1e-4), reason: 'on the circle');
        angles.add(number(angle));
      }
      final xy = numbers(pad);
      expect(xy[0], closeTo(0.8, 1e-4), reason: 'step 40: angle 0');
      expect(xy[1], closeTo(0, 1e-4));
      expect(angles[9], closeTo(math.pi / 2, 1e-4), reason: 'step 10: up');
      expect(angles.reduce(math.min), lessThan(-3));
      expect(angles.reduce(math.max), greaterThan(2.9));
    });
  });

  test('every clock, delay and ramp type has a tutorial (#497)', () {
    for (final type in [
      '.metro', '.delay', '.pipe', '.line', '.bline', '.speedlim', //
      '.qlim', '.timer', '.clocker', '.thresh', '.quickthresh',
    ]) {
      expect(index.hasTutorial(type), isTrue, reason: type);
    }
    expect(index.tutorialFor('.line'), index.tutorialFor('.bline'));
    expect(index.tutorialFor('.speedlim'), index.tutorialFor('.qlim'));
    expect(index.tutorialFor('.timer'), index.tutorialFor('.clocker'));
    expect(index.tutorialFor('.thresh'), index.tutorialFor('.quickthresh'));
  });

  group('clock, delay and ramp tutorials (#497) do what their notes say', () {
    late int inst;
    late PatcherGraphSnapshot graph;

    // One block is 128 frames at 48 kHz: about 2.67 ms of audio.
    const blockMs = 128 / 48;
    void render(int blocks) {
      for (var i = 0; i < blocks; i++) {
        System.instance
          ..renderOffline(1)
          ..update();
      }
    }

    // [ms] milliseconds of audio time: delay, pipe, line, speedlim, qlim and
    // thresh count it, and run only in a mounted patcher (#528).
    void audio(double ms) => render((ms / blockMs).ceil());

    // Every tutorial is mounted while open (#528); so is this copy.
    void open(String slug) {
      inst = gateway.createInstance();
      gateway.parseJson(inst, jsonEncode(load(slug).payload.dump));
      graph = gateway.enumerate(inst);
      gateway.mountAsSource(inst);
      // Wait for the sound to join the mix before counting audio (#525).
      waitUntil(() => gateway.isSourceReady(inst), step: () => render(1));
      expect(gateway.isSourceReady(inst), isTrue, reason: '$slug mounted');
      render(20);
    }

    tearDown(() {
      gateway.disposeInstance(inst);
      render(20);
    });

    int at(String type, double x, double y) => graph.objects
        .firstWhere(
          (o) => o.type == type && o.position == Offset(x, y),
          orElse: () => throw StateError('no $type at ($x, $y)'),
        )
        .handleId;
    // A message box by its text: each tutorial's are unique.
    int msg(String text) => graph.objects
        .singleWhere((o) => o.type == '.m' && o.args == text)
        .handleId;
    void click(int id) => gateway.sendBang(inst, id, 0);
    String value(int id) => gateway.guiValue(inst, id);
    double number(int id) => double.parse(value(id));
    int whole(int id) => int.parse(value(id));
    // metro, timer and clocker run on wall-clock time.
    void wait(int ms) => sleep(Duration(milliseconds: ms));

    // Their readings depend on how much real time the test takes, and a
    // sleep can overshoot on a busy or coarse-timed runner (#532). So each
    // reading is bounded by real time measured on this stopwatch, not by a
    // fixed window: at least the time from the end of one action to the
    // start of the next, at most the time from the start of the first to
    // the end of the second.
    final clock = Stopwatch()..start();
    double now() => clock.elapsedMicroseconds / 1000;
    // Runs [act] and returns when, on [clock], it started and ended.
    ({double start, double end}) timed(void Function() act) {
      final start = now();
      act();
      return (start: start, end: now());
    }

    // Scheduling jitter of a wall-clock object, in ms.
    const slack = 50.0;
    // How far the engine's clock and this stopwatch may disagree, in ms.
    const margin = 5.0;
    // The ticks of a metro of [period] ms switched on by [on] and read (or
    // switched off) at [off]: one at once, then one per period.
    Matcher ticksBetween(
      ({double start, double end}) on,
      ({double start, double end}) off,
      double period,
    ) => inInclusiveRange(
      1 + math.max(0, ((off.start - on.end - slack) / period).floor()),
      1 + ((off.end - on.start + slack) / period).floor(),
    );
    // The same, read now.
    Matcher ticksSince(({double start, double end}) on, double period) {
      final t = now();
      return ticksBetween(on, (start: t, end: t), period);
    }

    // What a timer bounded by [from] and [to] can have measured.
    Matcher spanning(
      ({double start, double end}) from,
      ({double start, double end}) to,
    ) => inInclusiveRange(
      to.start - from.end - margin,
      to.end - from.start + margin,
    );

    test('metro: on and off, the interval while running, bang and stop', () {
      open('metro');
      final toggle = at('.t', 60, 160);
      final ticks = at('.i', 60, 400);
      expect(value(at('.i', 360, 230)), '500', reason: 'loadmess on load');
      final on = timed(() => gateway.sendInt(inst, toggle, 0, 1));
      expect(whole(ticks), ticksSince(on, 500), reason: 'a tick at once');
      wait(1120);
      expect(whole(ticks), ticksSince(on, 500), reason: 'one every 500 ms');
      expect(whole(ticks), greaterThanOrEqualTo(3));
      final before = whole(ticks);
      final faster = timed(() => click(msg('125')));
      wait(1030);
      // The new interval takes over from the next tick of the old one,
      // which is at most 500 ms away; after it, one tick every 125 ms. At
      // 500 ms no more than three ticks fit in this wait.
      final t = now();
      expect(
        whole(ticks) - before,
        inInclusiveRange(
          math.max(4, 1 + ((t - faster.end - 500 - slack) / 125).floor()),
          1 + ((t - faster.start + slack) / 125).floor(),
        ),
        reason: 'four times as fast, without stopping',
      );
      gateway.sendInt(inst, toggle, 0, 0);
      final stopped = whole(ticks);
      wait(300);
      expect(whole(ticks), stopped, reason: '0 stops it');
      final banged = timed(() => click(msg('bang')));
      expect(
        whole(ticks) - stopped,
        ticksSince(banged, 125),
        reason: 'bang starts it, at once',
      );
      wait(80);
      final readAt = now();
      final mid = whole(ticks);
      final again = timed(() => click(msg('bang')));
      expect(
        whole(ticks) - mid,
        ticksSince((start: readAt, end: again.end), 125),
        reason: 'and restarts it from now, with a tick',
      );
      click(msg('stop'));
      final last = whole(ticks);
      wait(300);
      expect(whole(ticks), last, reason: 'stop stops it');
      click(msg('1000'));
      expect(value(at('.i', 360, 230)), '1000');
    });

    test('delay: later, restarted, cancelled, either inlet, chained', () {
      open('delay');
      final button = at('.b', 60, 160);
      final arrived = at('.i', 60, 340);
      final clicks = at('.i', 220, 340);
      click(button);
      expect((value(clicks), value(arrived)), ('1', '0'));
      audio(900);
      expect(value(arrived), '0', reason: 'not yet');
      audio(150);
      expect(value(arrived), '1', reason: 'a second later');
      for (var i = 0; i < 3; i++) {
        click(button);
        audio(400);
      }
      expect(value(arrived), '1', reason: 'each bang starts the wait again');
      audio(700);
      expect(value(arrived), '2', reason: 'one bang, after the last click');
      click(button);
      audio(500);
      click(msg('stop'));
      audio(1000);
      expect(value(arrived), '2', reason: 'stop cancels');
      click(msg('250'));
      expect(value(arrived), '2', reason: 'the right inlet does not start');
      click(button);
      audio(300);
      expect(value(arrived), '3', reason: '250 ms');
      click(msg('2000'));
      audio(1900);
      expect(value(arrived), '3');
      audio(200);
      expect(value(arrived), '4', reason: '2000 sets the time and starts');
      click(msg('1000'));
      click(at('.b', 60, 440));
      audio(400);
      expect(
        (value(at('.i', 340, 490)), value(at('.i', 340, 560))),
        ('0', '0'),
      );
      audio(200);
      expect(
        (value(at('.i', 340, 490)), value(at('.i', 340, 560))),
        ('1', '0'),
      );
      audio(500);
      expect(
        (value(at('.i', 340, 490)), value(at('.i', 340, 560))),
        ('1', '1'),
      );
    });

    test('pipe: every value kept, its own delay, flush, clear, a list', () {
      open('pipe');
      final out = at('.f', 60, 340);
      final arrived = at('.i', 170, 440);
      click(msg('1'));
      audio(100);
      click(msg('2'));
      audio(100);
      click(msg('3.5'));
      audio(750);
      expect(value(arrived), '0', reason: 'nothing yet');
      final seen = <double>[];
      for (var i = 0; i < 3; i++) {
        audio(100);
        seen.add(number(out));
      }
      expect(seen, [1, 2, 3.5], reason: 'all three, in order and spacing');
      expect(value(arrived), '3');
      click(msg('1000'));
      click(msg('1'));
      audio(200);
      click(msg('250'));
      click(msg('2'));
      audio(300);
      expect(number(out), 2, reason: '2 overtakes 1');
      audio(600);
      expect(number(out), 1, reason: '1 keeps its second');
      click(msg('1'));
      click(msg('flush'));
      expect(number(out), 1);
      expect(value(arrived), '6', reason: 'flushed at once');
      click(msg('2'));
      click(msg('clear'));
      audio(500);
      expect(value(arrived), '6', reason: 'cleared, never arrives');
      click(msg('60 64 67'));
      final list = at('.l', 60, 690);
      audio(400);
      expect(value(list), isEmpty);
      audio(150);
      expect(value(list), '60 64 67', reason: 'the list, half a second later');
    });

    test('line bline: a glide, the grain, a function stepped by bangs', () {
      open('line-bline');
      final smooth = at('.f', 110, 340);
      final steps = at('.f', 270, 340);
      final arrivals = at('.i', 400, 380);
      click(msg('1 1000'));
      final path = <double>[];
      final coarse = <double>[];
      for (var i = 0; i < 22; i++) {
        audio(50);
        path.add(number(smooth));
        coarse.add(number(steps));
      }
      expect(path.last, 1, reason: 'arrives in a second');
      expect(coarse.last, 1);
      expect(path.where((v) => v > 0 && v < 1).length, greaterThan(15));
      expect(
        coarse.where((v) => v > 0 && v < 1).toSet(),
        hasLength(3),
        reason: 'steps of 250 ms: 0.25 0.5 0.75',
      );
      expect(number(at('.slider', 60, 340)), 1, reason: 'the slider rose');
      expect(value(arrivals), '1');
      click(msg('0.3 1000'));
      audio(1100);
      expect(number(smooth), closeTo(0.3, 1e-6));
      expect(value(arrivals), '2');
      // bline: the function's shape as bang counts.
      click(at('.b', 60, 560));
      final out = at('.f', 300, 740);
      final done = at('.i', 440, 780);
      final walk = <double>[];
      for (var i = 0; i < 11; i++) {
        click(at('.b', 300, 560));
        walk.add(number(out));
      }
      expect(walk, [0, 0.25, 0.5, 0.75, 1, 0.75, 0.5, 0.375, 0.25, 0.125, 0]);
      expect(value(done), '1', reason: 'at the end');
      click(at('.b', 60, 560));
      gateway.sendInt(inst, at('.t', 400, 560), 0, 1);
      wait(1300);
      gateway.sendInt(inst, at('.t', 400, 560), 0, 0);
      expect(value(done), '2', reason: 'the metro played it through');
    });

    test('speedlim qlim: one per interval, the last value held by qlim', () {
      open('speedlim-qlim');
      final slider = at('.slider', 60, 160);
      final raw = at('.i', 60, 440);
      final sp = at('.i', 320, 390);
      final ql = at('.i', 510, 390);
      // A drag: a move every 20 ms for two seconds.
      for (var i = 1; i <= 100; i++) {
        gateway.sendFloat(inst, slider, 0, i / 100);
        audio(20);
      }
      expect(whole(raw), 100);
      expect(whole(sp), inInclusiveRange(4, 5), reason: 'twice a second');
      expect(whole(ql), inInclusiveRange(4, 5));
      audio(600);
      expect(number(at('.f', 430, 290)), closeTo(100, 1e-3), reason: 'held');
      expect(number(at('.f', 240, 290)), lessThan(100), reason: 'dropped');
      expect(whole(ql), whole(sp) + 1, reason: 'qlim sent the last one');
      click(msg('0'));
      expect((value(raw), value(sp), value(ql)), ('0', '0', '0'));
      click(msg('100'));
      for (var i = 1; i <= 50; i++) {
        gateway.sendFloat(inst, slider, 0, i / 50);
        audio(20);
      }
      expect(whole(sp), inInclusiveRange(9, 11), reason: 'every 100 ms');
    });

    test('timer clocker: a tap tempo, a stopwatch, an elapsed count', () {
      open('timer-clocker');
      final tap = at('.b', 60, 160);
      final ms = at('.f', 60, 340);
      final tap1 = timed(() => click(tap));
      wait(500);
      final tap2 = timed(() => click(tap));
      final between = number(ms);
      expect(between, greaterThanOrEqualTo(500), reason: 'the wait at least');
      expect(between, spanning(tap1, tap2), reason: 'between the taps');
      expect(number(at('.f', 60, 450)), closeTo(60000 / between, 1e-3));
      final on = timed(() => gateway.sendInt(inst, at('.t', 200, 160), 0, 1));
      wait(1120);
      final off = timed(() => gateway.sendInt(inst, at('.t', 200, 160), 0, 0));
      expect(
        whole(at('.i', 200, 500)),
        ticksBetween(on, off, between),
        reason: 'the metro at the tempo',
      );
      final lap = at('.f', 360, 280);
      final start = timed(() => click(at('.b', 360, 160)));
      wait(200);
      final lap1 = timed(() => click(at('.b', 460, 160)));
      expect(number(lap), greaterThanOrEqualTo(200));
      expect(number(lap), spanning(start, lap1), reason: 'the stopwatch');
      final first = number(lap);
      wait(200);
      final lap2 = timed(() => click(at('.b', 460, 160)));
      expect(number(lap), spanning(start, lap2), reason: 'lap keeps the start');
      expect(number(lap) - first, spanning(lap1, lap2));
      final elapsed = at('.i', 60, 700);
      final started = timed(
        () => gateway.sendInt(inst, at('.t', 60, 580), 0, 1),
      );
      wait(450);
      // Every 100 ms clocker sends the whole milliseconds since its start:
      // within jitter of a multiple of 100, at most one interval old.
      final readAt = now();
      final so = whole(elapsed);
      expect(
        so,
        inInclusiveRange(
          readAt - started.end - 100 - slack,
          now() - started.start + margin,
        ),
        reason: 'every 100 ms, the time so far',
      );
      expect(so, greaterThanOrEqualTo(450 - 100), reason: 'the wait');
      expect(so % 100, lessThanOrEqualTo(slack), reason: 'on the interval');
      final restart = timed(() => click(at('.b', 170, 580)));
      // Long enough for a report (100 ms plus jitter) to arrive.
      wait(250);
      expect(
        whole(elapsed),
        lessThanOrEqualTo(now() - restart.start + margin),
        reason: 'the button restarts',
      );
      final slower = timed(() => click(msg('1000')));
      wait(400);
      final held = whole(elapsed);
      wait(300);
      // The next report comes a second after the last one, which was at
      // most 100 ms before the click: none can land sooner than that.
      if (whole(elapsed) != held) {
        expect(
          now() - slower.start,
          greaterThan(900 - slack),
          reason: 'once a second now',
        );
      }
      gateway.sendInt(inst, at('.t', 60, 580), 0, 0);
      click(msg('100'));
    });

    test('thresh quickthresh: a chord, a pause, a trickle', () {
      open('thresh-quickthresh');
      final tl = at('.l', 60, 490);
      final ql = at('.l', 300, 340);
      final tn = at('.i', 180, 440);
      final qn = at('.i', 540, 440);
      click(at('.b', 400, 160));
      audio(350);
      expect((value(tl), value(ql)), ('60 64 67', '60 64 67'));
      expect((value(tn), value(qn)), ('1', '1'));
      // By hand: a click every 200 ms.
      for (final m in ['60', '64', '67']) {
        click(msg(m));
        audio(200);
      }
      audio(400);
      expect(value(tl), '60 64 67', reason: 'never a 300 ms pause');
      expect(value(tn), '2');
      expect(value(ql), '60 64', reason: 'closed 300 ms after the first');
      expect(value(qn), '3', reason: '67 alone is a group of its own');
      // The trickle: the counter stepped every 150 ms.
      final counter = at('.counter', 60, 640);
      for (var i = 0; i < 12; i++) {
        click(counter);
        audio(150);
      }
      expect(value(tn), '2', reason: 'thresh holds on');
      expect(whole(qn), inInclusiveRange(6, 9), reason: 'two or three each');
      audio(300);
      expect(value(tl), '1 2 3 4 5 6 7 8 9 10 11 12', reason: 'one long list');
    });
  });

  test(
    'every transport, tempo and domain clock type has a tutorial (#498)',
    () {
      for (final type in [
        '.transport', '.tempo', '.timepoint', '.setclock', '.when', //
        '.translate',
      ]) {
        expect(index.hasTutorial(type), isTrue, reason: type);
      }
    },
  );

  group('transport, tempo and domain clock tutorials (#498) do what their '
      'notes say', () {
    late int inst;
    late PatcherGraphSnapshot graph;

    // One block is 128 frames at 48 kHz: about 2.67 ms of audio.
    const blockMs = 128 / 48;
    void render(int blocks) {
      for (var i = 0; i < blocks; i++) {
        System.instance
          ..renderOffline(1)
          ..update();
      }
    }

    // [ms] milliseconds of audio time. Domain clocks advance with the audio
    // blocks, and a tempo write lands on the next block.
    void audio(double ms) => render((ms / blockMs).ceil());

    // Every tutorial is mounted while open (#528); so is this copy.
    void open(String slug) {
      inst = gateway.createInstance();
      gateway.parseJson(inst, jsonEncode(load(slug).payload.dump));
      graph = gateway.enumerate(inst);
      gateway.mountAsSource(inst);
      waitUntil(() => gateway.isSourceReady(inst), step: () => render(1));
      expect(gateway.isSourceReady(inst), isTrue, reason: '$slug mounted');
      render(20);
    }

    tearDown(() {
      gateway.disposeInstance(inst);
      render(20);
    });

    int at(String type, double x, double y) => graph.objects
        .firstWhere(
          (o) => o.type == type && o.position == Offset(x, y),
          orElse: () => throw StateError('no $type at ($x, $y)'),
        )
        .handleId;
    // A message box by its text: each tutorial's are unique.
    int msg(String text) => graph.objects
        .singleWhere((o) => o.type == '.m' && o.args == text)
        .handleId;
    // A click, and the block a tempo write takes to land on its clock.
    void click(int id) {
      gateway.sendBang(inst, id, 0);
      render(1);
    }

    void toggle(int id, int on) {
      gateway.sendInt(inst, id, 0, on);
      render(1);
    }

    String value(int id) => gateway.guiValue(inst, id);
    double number(int id) => double.parse(value(id));
    int whole(int id) => int.parse(value(id));
    // metro keeps wall-clock time.
    void wait(int ms) => sleep(Duration(milliseconds: ms));

    test('transport: start, stop, the tempo, a glide, the beat on a bang', () {
      // Phi's drum domain clock, as the engine publishes it for a new
      // project (#529).
      final drum = gateway.publishClock('domain.drum', tempo: 124)!;
      addTearDown(drum.dispose);
      open('transport');
      final beat = at('.f', 60, 440);
      final bpm = at('.f', 220, 440);
      // The button above transport asks where the clock is.
      void ask() => gateway.sendBang(inst, at('.b', 260, 320), 0);
      ask();
      expect(number(bpm), 0, reason: 'loadmess 0: stopped on load');
      final start = number(beat);
      click(msg('start'));
      audio(1000);
      ask();
      expect(number(bpm), 120);
      expect(number(beat), closeTo(start + 2, 0.02), reason: '2 a second');
      click(msg('stop'));
      ask();
      final held = number(beat);
      audio(500);
      ask();
      expect((number(beat), number(bpm)), (held, 0), reason: 'a pause');
      toggle(at('.t', 60, 160), 1);
      audio(500);
      ask();
      expect(number(beat), closeTo(held + 1, 0.02), reason: 'carries on');
      click(msg('60'));
      final slow = number(beat);
      audio(1000);
      ask();
      expect(number(bpm), 60, reason: 'at once while running');
      expect(number(beat), closeTo(slow + 1, 0.02));
      toggle(at('.t', 60, 160), 0);
      click(msg('120'));
      ask();
      expect(number(bpm), 0, reason: 'kept for the next start');
      click(msg('start'));
      audio(100);
      ask();
      expect(number(bpm), 120);
      expect(
        whole(at('.i', 60, 550)),
        (number(beat) / 4).floor(),
        reason: 'the bar in 4/4',
      );
      click(msg('tempo 240 4'));
      audio(2000);
      ask();
      expect(number(bpm), closeTo(180, 2), reason: 'half way to 240');
      audio(2100);
      ask();
      expect(number(bpm), 240, reason: 'over 4 seconds');
      // The watch toggle: metro asks ten times a second.
      final before = number(beat);
      toggle(at('.t', 540, 250), 1);
      audio(500);
      wait(250);
      expect(number(beat), greaterThan(before + 1.5), reason: 'followed');
      toggle(at('.t', 540, 250), 0);
      click(msg('stop'));
      // when domain.drum reads Phi's drum domain clock (#529).
      final drumBeat = at('.f', 300, 680);
      final drumBpm = at('.f', 440, 680);
      void askDrum() => click(at('.b', 300, 560));
      askDrum();
      expect(number(drumBpm), 124, reason: 'the drum domain\'s tempo');
      final from = number(drumBeat);
      audio(1000);
      askDrum();
      expect(number(drumBeat), closeTo(from + 124 / 60, 0.02));
      // Phi re-tempos the clock when the domain's tempo changes.
      drum.setTempo(62);
      render(1);
      final slower = number(drumBeat);
      askDrum();
      final at62 = number(drumBeat);
      expect(number(drumBpm), 62);
      expect(at62, closeTo(slower, 0.02));
      audio(1000);
      askDrum();
      expect(number(drumBeat), closeTo(at62 + 62 / 60, 0.02));
    });

    test('tempo: quarter notes round a bar, the tempo, the division', () {
      open('tempo');
      final count = at('.i', 60, 360);
      final bars = at('.i', 200, 460);
      final steps = at('.i', 340, 460);
      toggle(at('.t', 60, 160), 1);
      expect((value(count), value(bars), value(steps)), ('0', '1', '1'));
      final seen = <int>[];
      for (var i = 0; i < 16; i++) {
        audio(125);
        if (seen.isEmpty || seen.last != whole(count)) seen.add(whole(count));
      }
      expect(seen, [0, 1, 2, 3, 0], reason: 'a quarter note is 500 ms');
      expect((value(bars), value(steps)), ('2', '5'));
      click(msg('60'));
      audio(900);
      expect(value(steps), '5', reason: 'a beat is a second now');
      audio(200);
      expect(value(steps), '6');
      click(msg('180'));
      click(msg('16'));
      final from = whole(steps);
      audio(1000);
      expect(
        whole(steps) - from,
        inInclusiveRange(11, 13),
        reason: '12 sixteenths a second at 180',
      );
      final shown = <int>{};
      for (var i = 0; i < 40; i++) {
        audio(1000 / 12);
        shown.add(whole(count));
      }
      expect(shown.reduce(math.max), 15, reason: 'a cycle of 16');
      toggle(at('.t', 60, 160), 0);
      final stopped = whole(steps);
      audio(500);
      expect(whole(steps), stopped, reason: 'off stops the count');
    });

    test('timepoint: a bang four beats from now, a passed beat, active', () {
      open('timepoint');
      final now = at('.f', 60, 320);
      final target = at('.f', 220, 320);
      final fired = at('.i', 220, 490);
      final firedAt = at('.f', 360, 490);
      double ask() {
        gateway.sendBang(inst, at('.when', 60, 260), 0);
        return number(now);
      }

      final start = ask();
      audio(500);
      expect(ask(), closeTo(start + 0.5, 0.02), reason: '60 BPM');
      click(at('.b', 220, 160));
      expect(number(target), closeTo(ask() + 4, 0.02), reason: 'now + 4');
      audio(3800);
      expect(value(fired), '0', reason: 'not yet');
      audio(400);
      expect(value(fired), '1', reason: 'four beats later');
      expect(number(firedAt), closeTo(number(target), 0.02));
      // A beat already passed never bangs.
      gateway.sendFloat(inst, target, 0, ask() - 1);
      audio(1500);
      expect(value(fired), '1', reason: 'spent');
      // active 0 lets the beat go by; active 1 arms it again.
      gateway.sendFloat(inst, target, 0, ask() + 1);
      click(msg('active 0'));
      audio(1500);
      expect(value(fired), '1', reason: 'active 0');
      gateway.sendFloat(inst, target, 0, ask() + 2);
      click(msg('active 0'));
      audio(500);
      click(msg('active 1'));
      audio(2000);
      expect(value(fired), '2', reason: 'active 1, still ahead');
      // The watch: metro asks four times a second.
      toggle(at('.t', 60, 160), 1);
      final watched = number(now);
      audio(1000);
      wait(400);
      expect(number(now), greaterThan(watched + 0.9));
      toggle(at('.t', 60, 160), 0);
    });

    test('setclock: two clocks, a metro on each, a delay in beats', () {
      final drum = gateway.publishClock('domain.drum', tempo: 124)!;
      addTearDown(drum.dispose);
      open('setclock');
      final left = at('.i', 60, 470);
      final right = at('.i', 300, 470);
      toggle(at('.t', 60, 300), 1);
      expect((value(left), value(right)), ('1', '1'), reason: 'at once');
      audio(1020);
      expect((value(left), value(right)), ('2', '5'), reason: '60 and 240');
      click(msg('120'));
      audio(1020);
      expect(whole(left), 4, reason: 'twice as fast at 120');
      click(msg('0'));
      audio(2000);
      expect(whole(left), 4, reason: 'a stopped clock');
      expect(whole(right), greaterThan(12), reason: 'fast runs on');
      click(msg('60'));
      toggle(at('.t', 60, 300), 0);
      final arrived = at('.i', 60, 730);
      click(at('.b', 60, 560));
      audio(3800);
      expect(value(arrived), '0', reason: 'four beats at 60');
      audio(400);
      expect(value(arrived), '1');
      click(msg('120'));
      click(at('.b', 60, 560));
      audio(1800);
      expect(value(arrived), '1', reason: 'four beats at 120');
      audio(400);
      expect(value(arrived), '2');
      click(msg('0'));
      click(at('.b', 60, 560));
      audio(3000);
      expect(value(arrived), '2', reason: 'not while slow is at 0');
      click(msg('60'));
      audio(4200);
      expect(value(arrived), '3', reason: 'and on again');
      // A metro on Phi's drum domain clock (#529): once a beat at 124 BPM,
      // and at the new tempo once Phi changes it.
      final ticks = at('.i', 360, 790);
      toggle(at('.t', 360, 620), 1);
      expect(value(ticks), '1', reason: 'at once');
      audio(2000);
      expect(whole(ticks), 5, reason: '4.1 beats in 2 s at 124');
      drum.setTempo(248);
      render(1);
      final before = whole(ticks);
      audio(1000);
      expect(whole(ticks) - before, inInclusiveRange(4, 5), reason: 'at 248');
      toggle(at('.t', 360, 620), 0);
    });

    test('when: beat and tempo on any input; asking makes no clock', () {
      open('when');
      final beat = at('.f', 300, 340);
      final bpm = at('.f', 440, 340);
      click(at('.b', 300, 160));
      expect(number(bpm), 0, reason: 'loadmess 0');
      final start = number(beat);
      toggle(at('.t', 60, 160), 1);
      audio(1000);
      click(at('.b', 300, 160));
      expect(number(beat), closeTo(start + 2, 0.02), reason: '2 a second');
      expect(number(bpm), 120);
      audio(500);
      click(msg('42'));
      expect(number(beat), closeTo(start + 3, 0.02), reason: 'any input');
      toggle(at('.t', 500, 160), 1);
      audio(1000);
      wait(600);
      expect(number(beat), greaterThan(start + 4.4), reason: 'the metro');
      toggle(at('.t', 500, 160), 0);
      toggle(at('.t', 60, 160), 0);
      click(at('.b', 300, 160));
      expect(number(bpm), 0, reason: 'paused');
      click(at('.b', 300, 440));
      expect(value(at('.i', 300, 660)), '0', reason: 'no answer at all');
    });

    test('translate: ms to beats, ticks and Hz, again, note values', () {
      open('translate');
      final beats = at('.f', 60, 480);
      final ticks = at('.f', 270, 480);
      final hz = at('.f', 480, 480);
      final ms = at('.f', 60, 680);
      click(msg('500'));
      expect((number(beats), number(ticks), number(hz)), (1, 480, 2));
      click(msg('250'));
      expect((number(beats), number(ticks), number(hz)), (0.5, 240, 4));
      click(msg('1000'));
      click(msg('240'));
      expect(number(beats), 2, reason: 'not followed by itself');
      click(at('.b', 420, 300));
      expect((number(beats), number(ticks), number(hz)), (4, 1920, 1));
      click(msg('4n'));
      expect(number(ms), 250, reason: 'a quarter note at 240');
      click(msg('120'));
      click(msg('4n'));
      expect(number(ms), 500);
      click(msg('8n'));
      expect(number(ms), 250);
      click(msg('8nt'));
      expect(number(ms), closeTo(1000 / 6, 1e-3));
      click(msg('4nd'));
      expect(number(ms), 750);
      click(msg('2'));
      expect(number(ms), 1000);
    });
  });

  test('every control flow and ordering type has a tutorial (#499)', () {
    for (final type in [
      '.trigger', '.bangbang', '.uzi', '.if', '.loadbang', '.loadmess', //
      '.onebang', '.buddy', '.bondo', '.next', '.match',
    ]) {
      expect(index.hasTutorial(type), isTrue, reason: type);
    }
    expect(index.tutorialFor('.loadbang'), index.tutorialFor('.loadmess'));
    expect(index.tutorialFor('.buddy'), index.tutorialFor('.bondo'));
    expect(index.tutorialFor('.next'), index.tutorialFor('.match'));
  });

  group('control flow and ordering tutorials (#499) do what their notes '
      'say', () {
    late int inst;
    late PatcherGraphSnapshot graph;

    void render(int blocks) {
      for (var i = 0; i < blocks; i++) {
        System.instance
          ..renderOffline(1)
          ..update();
      }
    }

    // The loudest master peak over the next [blocks] blocks.
    double loudness([int blocks = 60]) {
      var peak = 0.0;
      for (var i = 0; i < blocks; i++) {
        System.instance
          ..renderOffline(1)
          ..update();
        final p = Channel.master.peakLinearPost();
        if (p > peak) peak = p;
      }
      return peak;
    }

    // Every tutorial is mounted while open (#528); so is this copy.
    void open(String slug) {
      inst = gateway.createInstance();
      gateway.parseJson(inst, jsonEncode(load(slug).payload.dump));
      graph = gateway.enumerate(inst);
      gateway.mountAsSource(inst);
      waitUntil(() => gateway.isSourceReady(inst), step: () => render(1));
      expect(gateway.isSourceReady(inst), isTrue, reason: '$slug mounted');
      render(20);
    }

    tearDown(() {
      gateway.disposeInstance(inst);
      render(20);
    });

    int at(String type, double x, double y) => graph.objects
        .firstWhere(
          (o) => o.type == type && o.position == Offset(x, y),
          orElse: () => throw StateError('no $type at ($x, $y)'),
        )
        .handleId;
    // A message box by its text: each tutorial's are unique.
    int msg(String text) => graph.objects
        .singleWhere((o) => o.type == '.m' && o.args == text)
        .handleId;
    void click(int id) => gateway.sendBang(inst, id, 0);
    // Typing a number into a box sends it on.
    void type(int id, num v) => v is int
        ? gateway.sendInt(inst, id, 0, v)
        : gateway.sendFloat(inst, id, 0, v.toDouble());
    String value(int id) => gateway.guiValue(inst, id);
    double number(int id) => double.parse(value(id));
    // metro keeps wall-clock time.
    void wait(int ms) => sleep(Duration(milliseconds: ms));

    test('trigger: five conversions, right to left, broken vs fixed', () {
      open('trigger');
      final bangs = at('.i', 60, 380);
      final i = at('.i', 160, 380);
      final f = at('.f', 250, 380);
      final l = at('.l', 340, 380);
      final constant = at('.i', 460, 380);
      type(at('.f', 60, 160), 2.7);
      expect(value(bangs), '1', reason: 'b bangs the counter');
      expect(value(i), '2', reason: 'i truncates');
      expect(number(f), closeTo(2.7, 1e-6), reason: 'f keeps it');
      expect(value(constant), '7', reason: 'a constant');
      click(msg('5 6'));
      expect(value(l), '5 6', reason: 'l passes the list on');
      expect((value(i), number(f)), ('0', 0), reason: 'no list in i or f');
      expect(value(bangs), '2');
      click(at('.b', 480, 160));
      expect(value(at('.l', 480, 320)), '3 2 1', reason: 'right to left');
      final x = at('.i', 60, 480);
      final broken = at('.i', 60, 610);
      final fixed = at('.i', 240, 670);
      type(x, 5);
      expect((value(broken), value(fixed)), ('5', '10'));
      type(x, 7);
      expect((value(broken), value(fixed)), ('12', '14'));
    });

    test('bangbang: right to left, and store then fire', () {
      open('bangbang');
      click(at('.b', 60, 160));
      expect(value(at('.l', 60, 390)), '3 2 1');
      click(msg('42'));
      expect(value(at('.l', 60, 390)), '3 2 1', reason: 'a number bangs');
      final box = at('.i', 60, 650);
      final out = at('.i', 60, 770);
      for (var n = 1; n <= 3; n++) {
        click(at('.b', 60, 480));
        expect(value(box), '$n');
        expect(value(out), '${n * 10}', reason: 'the right branch first');
      }
    });

    test('uzi: four bangs, a carry, the count, a table in one click', () {
      open('uzi');
      final bangs = at('.i', 60, 330);
      final carry = at('.i', 200, 330);
      final index = at('.i', 340, 330);
      click(at('.b', 60, 160));
      expect((value(bangs), value(carry), value(index)), ('4', '1', '4'));
      click(msg('5'));
      expect((value(bangs), value(carry), value(index)), ('9', '2', '5'));
      click(msg('2'));
      expect(value(bangs), '9', reason: 'the right inlet only sets');
      click(at('.b', 60, 160));
      expect((value(bangs), value(carry), value(index)), ('11', '3', '2'));
      final out = at('.i', 60, 770);
      click(at('.b', 60, 430));
      for (final a in [0, 3, 7]) {
        type(at('.i', 420, 650), a);
        expect(value(out), '${a * 12}', reason: 'address $a');
      }
      click(msg('sum'));
      expect(value(out), '336');
      click(msg('clear'));
      click(msg('sum'));
      expect(value(out), '0');
    });

    test('if: then and else, two inlets, a filter', () {
      open('if');
      final above = at('.i', 60, 490);
      final below = at('.i', 360, 440);
      final box = at('.i', 60, 320);
      type(box, 100);
      expect(value(above), '1');
      type(box, 65);
      expect(value(above), '2');
      type(box, 64);
      expect((value(above), value(below)), ('2', '64'));
      type(box, 10);
      expect((value(above), value(below)), ('2', '10'));
      // The slider drives the box.
      gateway.sendFloat(inst, at('.slider', 60, 160), 0, 0.75);
      expect((value(box), value(above)), ('95', '3'), reason: '0.75 * 127');
      final larger = at('.i', 60, 700);
      type(at('.i', 200, 580), 30);
      expect(value(larger), '0', reason: 'the right inlet only stores');
      type(at('.i', 60, 580), 20);
      expect(value(larger), '30');
      type(at('.i', 60, 580), 50);
      expect(value(larger), '50');
      final even = at('.i', 400, 700);
      type(at('.i', 400, 580), 4);
      expect(value(even), '4');
      type(at('.i', 400, 580), 3);
      expect(value(even), '4', reason: 'odd: nothing');
      type(at('.i', 400, 580), 8);
      expect(value(even), '8');
    });

    test('loadbang and loadmess: a gain and a metro set up on open', () {
      open('loadbang-loadmess');
      final gain = at('.f', 60, 220);
      expect(number(gain), closeTo(0.1, 1e-6), reason: 'loadmess 0.1');
      // A tutorial is one channel, centred on master: each side 3 dB down.
      final level = loudness();
      expect(level, closeTo(0.1 / math.sqrt2, 0.01), reason: 'the sine at 0.1');
      final ticks = at('.i', 60, 720);
      expect(value(at('.t', 60, 500)), 'on', reason: 'loadbang');
      final first = int.parse(value(ticks));
      expect(first, greaterThanOrEqualTo(1));
      wait(1100);
      expect(int.parse(value(ticks)), greaterThanOrEqualTo(first + 2));
      gateway.sendInt(inst, at('.t', 60, 500), 0, 0);
      click(msg('0'));
      expect(loudness(), 0, reason: 'silenced');
      click(at('.b', 300, 560));
      expect(number(gain), closeTo(0.1, 1e-6), reason: 'sent again');
      gateway.sendFloat(inst, at('.loadmess', 60, 160), 0, 0.5);
      expect(number(gain), closeTo(0.1, 1e-6), reason: 'a number: ignored');
      click(msg('set 0.02'));
      expect(number(gain), closeTo(0.1, 1e-6), reason: 'set does not send');
      click(at('.b', 300, 560));
      expect(number(gain), closeTo(0.02, 1e-6));
      expect(loudness(), closeTo(level / 5, 0.005), reason: 'a fifth as loud');
      click(msg('0'));
    });

    test('onebang: once, then the other way, armed again, stop', () {
      open('onebang');
      final passed = at('.i', 60, 350);
      final held = at('.i', 220, 350);
      final trigger = at('.b', 60, 160);
      final arm = at('.b', 400, 160);
      click(trigger);
      expect((value(passed), value(held)), ('1', '0'), reason: 'armed');
      click(trigger);
      click(trigger);
      expect((value(passed), value(held)), ('1', '2'));
      click(arm);
      click(arm);
      click(msg('0'));
      click(trigger);
      expect((value(passed), value(held)), ('2', '3'), reason: 'once');
      click(arm);
      click(msg('stop'));
      expect((value(passed), value(held)), ('2', '3'), reason: 'silent');
      click(trigger);
      expect((value(passed), value(held)), ('2', '4'), reason: 'called off');
    });

    test('buddy and bondo: wait for all, or send on any change', () {
      open('buddy-bondo');
      final o0 = at('.i', 60, 280);
      final o1 = at('.i', 200, 280);
      final sends = at('.i', 340, 380);
      type(at('.i', 200, 160), 60);
      expect(value(sends), '0', reason: 'waiting for the left');
      type(at('.i', 60, 160), 100);
      expect((value(o0), value(o1), value(sends)), ('100', '60', '1'));
      type(at('.i', 60, 160), 72);
      expect(value(sends), '1', reason: 'empty again');
      click(msg('clear'));
      type(at('.i', 200, 160), 61);
      expect(value(sends), '1', reason: 'clear forgot the 72');
      type(at('.i', 60, 160), 73);
      expect((value(o0), value(o1), value(sends)), ('73', '61', '2'));
      final q0 = at('.i', 60, 600);
      final q1 = at('.i', 200, 600);
      final sends2 = at('.i', 340, 700);
      type(at('.i', 200, 480), 60);
      expect((value(q0), value(q1), value(sends2)), ('0', '60', '1'));
      type(at('.i', 60, 480), 100);
      expect((value(q0), value(q1), value(sends2)), ('100', '60', '2'));
      click(at('.b', 340, 480));
      expect((value(q0), value(q1), value(sends2)), ('100', '60', '3'));
    });

    test('next and match: one event per click, a pattern with nn', () {
      open('next-match');
      final first = at('.i', 60, 420);
      final rest = at('.i', 200, 420);
      click(at('.b', 60, 160));
      expect((value(first), value(rest)), ('1', '0'));
      click(msg('42'));
      expect((value(first), value(rest)), ('2', '0'), reason: 'a click');
      click(at('.b', 300, 160));
      expect((value(first), value(rest)), ('3', '2'), reason: 'uzi 3');
      final found = at('.i', 240, 740);
      final list = at('.l', 60, 640);
      for (final n in ['60', '64', '67']) {
        click(msg(n));
      }
      expect((value(list), value(found)), ('60 64 67', '1'));
      for (final n in ['60', '62', '67']) {
        click(msg(n));
      }
      expect((value(list), value(found)), ('60 62 67', '2'));
      click(msg('60'));
      click(msg('67'));
      expect(value(found), '2', reason: '67 took the nn place');
      click(msg('64'));
      expect(value(found), '2', reason: '60 67 64 is no match');
      click(msg('clear'));
      for (final n in ['60', '64', '67']) {
        click(msg(n));
      }
      expect(value(found), '3');
    });
  });

  test('every routing type has a tutorial (#500)', () {
    for (final type in [
      '.route', '.routepass', '.sel', '.gate', '.switch', '.router', //
      '.matrix', '.split', '.spray', '.funnel', '.cycle', '.bucket', '.decode',
    ]) {
      expect(index.hasTutorial(type), isTrue, reason: type);
    }
    expect(index.tutorialFor('.route'), index.tutorialFor('.routepass'));
    expect(index.tutorialFor('.gate'), index.tutorialFor('.switch'));
    expect(index.tutorialFor('.router'), index.tutorialFor('.matrix'));
    expect(index.tutorialFor('.spray'), index.tutorialFor('.funnel'));
    expect(index.tutorialFor('.spray'), index.tutorialFor('.cycle'));
    expect(index.tutorialFor('.bucket'), index.tutorialFor('.decode'));
  });

  group('routing tutorials (#500) do what their notes say', () {
    late int inst;
    late PatcherGraphSnapshot graph;

    void render(int blocks) {
      for (var i = 0; i < blocks; i++) {
        System.instance
          ..renderOffline(1)
          ..update();
      }
    }

    // Every tutorial is mounted while open (#528); so is this copy.
    void open(String slug) {
      inst = gateway.createInstance();
      gateway.parseJson(inst, jsonEncode(load(slug).payload.dump));
      graph = gateway.enumerate(inst);
      gateway.mountAsSource(inst);
      waitUntil(() => gateway.isSourceReady(inst), step: () => render(1));
      expect(gateway.isSourceReady(inst), isTrue, reason: '$slug mounted');
      render(20);
    }

    tearDown(() {
      gateway.disposeInstance(inst);
      render(20);
    });

    int at(String type, double x, double y) => graph.objects
        .firstWhere(
          (o) => o.type == type && o.position == Offset(x, y),
          orElse: () => throw StateError('no $type at ($x, $y)'),
        )
        .handleId;
    // A message box by its text: each tutorial's are unique.
    int msg(String text) => graph.objects
        .singleWhere((o) => o.type == '.m' && o.args == text)
        .handleId;
    void click(int id) => gateway.sendBang(inst, id, 0);
    // Typing a number into a box sends it on.
    void type(int id, num v) => v is int
        ? gateway.sendInt(inst, id, 0, v)
        : gateway.sendFloat(inst, id, 0, v.toDouble());
    String value(int id) => gateway.guiValue(inst, id);
    double number(int id) => double.parse(value(id));

    test('route and routepass: stripped, matched by value, the rest', () {
      open('route-routepass');
      final note = at('.l', 60, 360);
      final ctl = at('.l', 170, 360);
      final fives = at('.i', 280, 410);
      final halves = at('.i', 390, 410);
      final rest = at('.i', 500, 360);
      click(msg('note 60 100'));
      expect(value(note), '60 100', reason: 'the word taken off');
      expect(value(at('.l', 60, 560)), 'note 60 100', reason: 'routepass');
      click(msg('ctl 7 64'));
      expect(value(ctl), '7 64');
      expect(value(at('.l', 200, 560)), 'ctl 7 64');
      click(msg('5'));
      expect(value(fives), '1', reason: 'nothing left: a bang');
      click(msg('5.0'));
      expect(value(fives), '2', reason: '5.0 is the number 5');
      click(msg('0.5'));
      expect(value(halves), '1');
      gateway.sendFloat(inst, at('.route', 60, 280), 0, 0.50001);
      expect(value(halves), '1', reason: 'exact: 0.50001 is not 0.5');
      click(msg('7'));
      expect(value(rest), '7', reason: 'unmatched, out the right');
      expect(value(at('.i', 340, 560)), '7', reason: 'routepass: the right');
      expect((value(note), value(fives)), ('60 100', '2'));
    });

    test('sel: C E G named, the rest passed on, words', () {
      open('sel');
      final name = at('.l', 60, 400);
      final other = at('.i', 400, 290);
      for (final (n, c) in [('60', 'C'), ('64', 'E'), ('67', 'G')]) {
        click(msg(n));
        expect(value(name), c, reason: n);
      }
      click(msg('61'));
      expect((value(name), value(other)), ('G', '61'));
      type(at('.i', 500, 160), 72);
      expect(value(other), '72', reason: 'the typed note passes on');
      type(at('.i', 500, 160), 60);
      expect((value(name), value(other)), ('C', '72'));
      gateway.sendFloat(inst, at('.sel', 60, 230), 0, 64.5);
      expect(value(name), 'C', reason: '64.5 is not 64');
      expect(value(other), '64', reason: 'it passed on (the box truncates)');
      final toggle = at('.t', 60, 680);
      click(msg('start'));
      expect(value(toggle), 'on');
      click(msg('stop'));
      expect(value(toggle), 'off');
      click(msg('pause'));
      expect((value(toggle), value(at('.l', 280, 620))), ('off', 'pause'));
    });

    test('gate and switch: closed at first, chosen from 1, 0 closes', () {
      open('gate-switch');
      final data = at('.i', 500, 160);
      final outs = [
        for (final x in [60.0, 170.0, 280.0]) at('.i', x, 290),
      ];
      List<String> shown() => [for (final o in outs) value(o)];
      type(data, 5);
      expect(shown(), ['0', '0', '0'], reason: 'starts closed');
      click(msg('2'));
      expect(shown(), ['0', '0', '0'], reason: 'choosing sends nothing');
      type(data, 6);
      expect(shown(), ['0', '6', '0']);
      click(msg('3'));
      type(data, 7);
      expect(shown(), ['0', '6', '7']);
      click(msg('1'));
      type(data, 8);
      expect(shown(), ['8', '6', '7']);
      click(msg('0'));
      type(data, 9);
      expect(shown(), ['8', '6', '7'], reason: '0 closes');
      gateway.sendInt(inst, at('.gate', 60, 230), 0, 2);
      gateway.sendInt(inst, at('.gate', 60, 230), 0, 4);
      type(data, 10);
      expect(shown(), ['8', '6', '7'], reason: 'no outlet 4: closed');
      final out = at('.i', 60, 550);
      final choose = at('.i', 60, 420);
      click(msg('10'));
      expect(value(out), '0', reason: 'switch starts closed');
      type(choose, 2);
      click(msg('10'));
      click(msg('30'));
      expect(value(out), '0', reason: 'only inlet 2 passes');
      click(msg('20'));
      expect(value(out), '20');
      type(choose, 3);
      click(msg('30'));
      expect(value(out), '30');
      type(choose, 0);
      click(msg('20'));
      expect(value(out), '30', reason: '0 closes');
    });

    test('router and matrix: a patchbay from the grid, scaled gains', () {
      open('router-matrix');
      final grid = at('.matrixctrl', 60, 160);
      final out0 = at('.i', 60, 340);
      final out1 = at('.i', 170, 340);
      gateway.sendList(inst, grid, 0, '0 0 1');
      expect(
        value(at('.l', 170, 220)),
        '0 0 1.',
        reason: 'a decimal, which router reads (#522)',
      );
      expect(
        graph.connections.where(
          (c) =>
              c.fromHandleId == grid &&
              c.toHandleId == at('.router', 60, 280) &&
              c.inlet == 0,
        ),
        hasLength(1),
        reason: 'no pack between grid and router (#522)',
      );
      expect(graph.objects.map((o) => o.type), isNot(contains('.pack')));
      click(msg('10'));
      expect((value(out0), value(out1)), ('10', '0'));
      gateway.sendList(inst, grid, 0, '0 1 1');
      click(msg('10'));
      expect((value(out0), value(out1)), ('10', '10'), reason: 'both');
      click(msg('20'));
      expect((value(out0), value(out1)), ('10', '10'), reason: 'unconnected');
      gateway.sendList(inst, grid, 0, '1 1 1');
      click(msg('20'));
      expect((value(out0), value(out1)), ('10', '20'), reason: 'shared out1');
      gateway.sendList(inst, grid, 0, '0 1 0');
      click(msg('10'));
      click(msg('20'));
      expect((value(out0), value(out1)), ('10', '20'));
      gateway.sendList(inst, grid, 0, '0 0 0');
      click(msg('clear'));
      click(msg('10'));
      gateway.sendList(inst, grid, 0, '0 1 1');
      click(msg('clear'));
      click(msg('10'));
      expect((value(out0), value(out1)), ('10', '20'), reason: 'cleared');
      final left = at('.f', 60, 610);
      final right = at('.f', 170, 610);
      click(msg('8'));
      expect((number(left), number(right)), (0, 0), reason: 'unconnected');
      type(at('.f', 60, 440), 1);
      click(msg('8'));
      expect((number(left), number(right)), (8, 0), reason: 'gain 1');
      type(at('.f', 200, 440), 0.5);
      click(msg('8'));
      expect((number(left), number(right)), (8, 4), reason: 'gain 0.5');
      type(at('.f', 60, 440), 0);
      type(at('.f', 200, 440), 2);
      click(msg('8'));
      expect((number(left), number(right)), (8, 16), reason: 'left cut');
    });

    test('split: inclusive limits, a three-way velocity split', () {
      open('split');
      final soft = at('.f', 60, 290);
      final medium = at('.f', 200, 350);
      final loud = at('.f', 340, 350);
      List<double> shown() => [number(soft), number(medium), number(loud)];
      click(msg('30'));
      expect(shown(), [30, 0, 0]);
      click(msg('63'));
      expect(shown(), [63, 0, 0], reason: 'the limit is inside');
      click(msg('64'));
      expect(shown(), [63, 64, 0]);
      click(msg('110'));
      expect(shown(), [63, 64, 110]);
      type(at('.i', 500, 160), -5);
      expect(shown(), [63, 64, -5], reason: 'outside both');
      type(at('.i', 500, 160), 100);
      expect(shown(), [63, 100, -5]);
      // Limits from the inlets, the wrong way round.
      final split = at('.split', 60, 230);
      gateway.sendInt(inst, split, 1, 20);
      gateway.sendInt(inst, split, 2, 10);
      click(msg('30'));
      expect(shown(), [63, 100, 30], reason: '30 is out of 10 to 20 now');
      gateway.sendInt(inst, split, 0, 15);
      expect(shown(), [15, 100, 30], reason: 'the lower is the low limit');
    });

    test('spray funnel cycle: by index, tagged, round the outlets', () {
      open('spray-funnel-cycle');
      final index = at('.i', 60, 160);
      final outs = [
        for (final x in [60.0, 150.0, 240.0]) at('.i', x, 320),
      ];
      List<String> shown(List<int> ids) => [for (final o in ids) value(o)];
      type(index, 0);
      expect(shown(outs), ['60', '64', '0']);
      type(index, 1);
      expect(shown(outs), ['60', '60', '64']);
      type(index, 2);
      expect(shown(outs), ['60', '60', '60'], reason: '64 dropped');
      type(index, 0);
      type(index, -1);
      expect(shown(outs), ['60', '64', '60'], reason: 'repeated across');
      final tagged = at('.l', 200, 530);
      final streams = [
        for (final x in [60.0, 150.0, 240.0]) at('.i', x, 590),
      ];
      for (final (k, x, v) in [(0, 60.0, 5), (1, 150.0, 6), (2, 240.0, 7)]) {
        type(at('.i', x, 410), v);
        expect(value(tagged), '$k $v');
      }
      expect(shown(streams), ['5', '6', '7'], reason: 'one cord, 3 streams');
      final dealt = [
        for (final x in [60.0, 150.0, 240.0]) at('.i', x, 780),
      ];
      click(msg('60'));
      click(msg('64'));
      click(msg('67'));
      expect(shown(dealt), ['60', '64', '67']);
      click(msg('64'));
      expect(shown(dealt), ['64', '64', '67'], reason: 'back to outlet 0');
      click(msg('60'));
      click(msg('60'));
      expect(shown(dealt), ['64', '60', '60'], reason: 'whatever the value');
    });

    test('bucket decode: one step behind, echo, roll, clear, one-hot', () {
      open('bucket-decode');
      final input = at('.i', 60, 160);
      final behind = [
        for (final x in [60.0, 150.0, 240.0]) at('.i', x, 280),
      ];
      final echo = [
        for (final x in [340.0, 430.0, 520.0]) at('.i', x, 280),
      ];
      List<String> shown(List<int> ids) => [for (final o in ids) value(o)];
      type(input, 1);
      expect(
        [...shown(behind), ...shown(echo)],
        ['0', '0', '0', '1', '0', '0'],
      );
      type(input, 2);
      expect(
        [...shown(behind), ...shown(echo)],
        ['1', '0', '0', '2', '1', '0'],
      );
      type(input, 3);
      expect(
        [...shown(behind), ...shown(echo)],
        ['2', '1', '0', '3', '2', '1'],
      );
      click(at('.b', 170, 160));
      expect(
        [...shown(behind), ...shown(echo)],
        ['3', '2', '1', '3', '2', '1'],
      );
      click(msg('roll'));
      expect(shown(echo), ['1', '3', '2'], reason: 'rotated, nothing lost');
      click(msg('clear'));
      expect(shown(echo), ['1', '3', '2'], reason: 'clear sends nothing');
      click(at('.b', 170, 160));
      expect(
        [...shown(behind), ...shown(echo)],
        ['0', '0', '0', '0', '0', '0'],
      );
      final select = at('.i', 60, 420);
      final bank = [
        for (final x in [60.0, 110.0, 160.0, 210.0]) at('.t', x, 540),
      ];
      type(select, 2);
      expect(shown(bank), ['off', 'off', 'on', 'off']);
      type(select, 0);
      expect(shown(bank), ['on', 'off', 'off', 'off']);
      type(select, 7);
      expect(shown(bank), ['on', 'off', 'off', 'off'], reason: 'ignored');
      type(select, 3);
      final allOn = at('.t', 200, 420);
      final mute = at('.t', 260, 420);
      gateway.sendInt(inst, allOn, 0, 1);
      expect(shown(bank), ['on', 'on', 'on', 'on']);
      gateway.sendInt(inst, mute, 0, 1);
      expect(shown(bank), ['off', 'off', 'off', 'off']);
      gateway.sendInt(inst, mute, 0, 0);
      gateway.sendInt(inst, allOn, 0, 0);
      expect(shown(bank), ['off', 'off', 'off', 'on'], reason: 'back to 3');
    });
  });

  test('every randomness type has a tutorial (#501)', () {
    for (final type in ['.random', '.drunk', '.urn', '.prob', '.decide']) {
      expect(index.hasTutorial(type), isTrue, reason: type);
    }
  });

  // Randomness is checked by range and distribution, and exactly only where a
  // seed makes it replayable, so none of these can flake.
  group('randomness tutorials (#501) do what their notes say', () {
    late int inst;
    late PatcherGraphSnapshot graph;

    void render(int blocks) {
      for (var i = 0; i < blocks; i++) {
        System.instance
          ..renderOffline(1)
          ..update();
      }
    }

    // Every tutorial is mounted while open (#528); so is this copy.
    void open(String slug) {
      inst = gateway.createInstance();
      gateway.parseJson(inst, jsonEncode(load(slug).payload.dump));
      graph = gateway.enumerate(inst);
      gateway.mountAsSource(inst);
      waitUntil(() => gateway.isSourceReady(inst), step: () => render(1));
      expect(gateway.isSourceReady(inst), isTrue, reason: '$slug mounted');
      render(20);
    }

    tearDown(() {
      gateway.disposeInstance(inst);
      render(20);
    });

    int at(String type, double x, double y) => graph.objects
        .firstWhere(
          (o) => o.type == type && o.position == Offset(x, y),
          orElse: () => throw StateError('no $type at ($x, $y)'),
        )
        .handleId;
    // A message box by its text: each tutorial's are unique.
    int msg(String text) => graph.objects
        .singleWhere((o) => o.type == '.m' && o.args == text)
        .handleId;
    void click(int id) => gateway.sendBang(inst, id, 0);
    // Typing a number into a box sends it on.
    void type(int id, int v) => gateway.sendInt(inst, id, 0, v);
    String value(int id) => gateway.guiValue(inst, id);
    int integer(int id) => int.parse(value(id));

    // Clicks [button] [n] times and reads the box [out] after each click.
    List<int> clicks(int button, int out, int n) {
      final read = <int>[];
      for (var i = 0; i < n; i++) {
        click(button);
        read.add(integer(out));
      }
      return read;
    }

    // How often each value turned up in [xs].
    Map<int, int> tally(Iterable<int> xs) {
      final counts = <int, int>{};
      for (final x in xs) {
        counts[x] = (counts[x] ?? 0) + 1;
      }
      return counts;
    }

    // The loudest master peak over [blocks] blocks.
    double loudness(int blocks) {
      var peak = 0.0;
      for (var i = 0; i < blocks; i++) {
        render(1);
        final p = Channel.master.peakLinearPost();
        if (p > peak) peak = p;
      }
      return peak;
    }

    test('random: 0 to N-1 evenly, a die, the range inlet, the seed', () {
      open('random');
      final out = at('.i', 60, 290);
      final button = at('.b', 60, 160);
      final six = clicks(button, out, 1200);
      // 200 of each expected; 120 or 280 is more than six deviations out.
      expect(tally(six).keys.toSet(), {0, 1, 2, 3, 4, 5});
      for (final c in tally(six).values) {
        expect(c, inInclusiveRange(120, 280));
      }
      expect(integer(at('.i', 170, 340)), integer(out) + 1, reason: 'a die');
      var repeats = 0;
      for (var i = 1; i < six.length; i++) {
        if (six[i] == six[i - 1]) repeats++;
      }
      expect(repeats, greaterThan(100), reason: 'twice in a row happens');
      final before = value(out);
      click(msg('2'));
      expect(value(out), before, reason: 'setting the range sends nothing');
      expect(tally(clicks(button, out, 400)).keys.toSet(), {0, 1});
      click(msg('100'));
      final hundred = clicks(button, out, 2000);
      expect(hundred.reduce(math.min), greaterThanOrEqualTo(0));
      expect(hundred.reduce(math.max), lessThanOrEqualTo(99));
      expect(tally(hundred).length, greaterThan(90), reason: '0 to 99');
      final random = at('.random', 60, 230);
      gateway.sendFloat(inst, random, 1, 2.9);
      expect(tally(clicks(button, out, 200)).keys.toSet(), {0, 1});
      for (final r in [1, 0]) {
        gateway.sendInt(inst, random, 1, r);
        expect(tally(clicks(button, out, 50)).keys, [0], reason: 'range $r');
      }
      // Note 4: a seed through the box and prepend restarts the numbers and
      // sends nothing; the same seed replays them (since libYSE 3.2).
      gateway.sendInt(inst, random, 1, 6);
      final seedBox = at('.i', 500, 160);
      final held = value(out);
      gateway.sendInt(inst, seedBox, 0, 5);
      expect(value(out), held, reason: 'a seed sends nothing');
      final first = clicks(button, out, 20);
      clicks(button, out, 7);
      gateway.sendInt(inst, seedBox, 0, 5);
      expect(clicks(button, out, 20), first, reason: 'the same seed');
      gateway.sendInt(inst, seedBox, 0, 6);
      expect(clicks(button, out, 20), isNot(first), reason: 'another seed');
      final params = gateway
          .objectTypes()
          .singleWhere((d) => d.type == '.random')
          .params;
      expect([for (final p in params) p.name], ['range', 'seed']);
    });

    test('drunk: small steps, clipped edges, step size, the seed', () {
      open('drunk');
      final pos = at('.i', 60, 350);
      final button = at('.b', 170, 160);
      List<int> walk(int n) => clicks(button, pos, n);
      // Checks every step of [steps], from [start], against [ok].
      void steps(int start, List<int> steps, bool Function(int, int) ok) {
        var prev = start;
        for (final p in steps) {
          expect(p, inInclusiveRange(0, 24));
          expect(ok(prev, p), isTrue, reason: '$prev to $p');
          prev = p;
        }
      }

      expect(value(pos), '0', reason: 'nothing sent yet');
      final first = walk(400);
      steps(0, first, (a, b) => (b - a).abs() <= 2);
      expect(tally(first).length, greaterThan(10), reason: 'it wanders');
      click(msg('12'));
      expect(integer(pos), 12, reason: 'moved there and sent');
      click(msg('8'));
      final leaps = walk(400);
      steps(12, leaps, (a, b) => (b - a).abs() <= 7);
      var big = 0;
      for (var i = 1; i < leaps.length; i++) {
        if ((leaps[i] - leaps[i - 1]).abs() > 2) big++;
      }
      expect(big, greaterThan(50), reason: 'leaps of up to 7');
      click(msg('-2'));
      click(msg('12'));
      // Never a step of 0, except where an edge clips the step away.
      steps(
        12,
        walk(400),
        (a, b) => (b - a).abs() == 1 || a == b && {0, 24}.contains(a),
      );
      click(msg('3'));
      final seed = at('.i', 390, 160);
      type(seed, 5);
      click(msg('12'));
      final a = walk(30);
      type(seed, 5);
      click(msg('12'));
      expect(walk(30), a, reason: 'seed 5 and 12 again: the same steps');
      type(seed, 6);
      click(msg('12'));
      expect(walk(30), isNot(a), reason: 'another seed, another walk');
    });

    test('drunk: seed 7 replays the same walk every time it opens', () {
      List<int> firstSteps() {
        open('drunk');
        final steps = clicks(at('.b', 170, 160), at('.i', 60, 350), 40);
        gateway.disposeInstance(inst);
        return steps;
      }

      final a = firstSteps();
      expect(firstSteps(), a);
      open('drunk'); // for the tearDown
    });

    test('drunk: the toggle plays the walk on master', () {
      open('drunk');
      expect(loudness(100), 0, reason: 'silent until the toggle');
      final toggle = at('.t', 60, 160);
      gateway.sendInt(inst, toggle, 0, 1);
      expect(loudness(200), greaterThan(0.05), reason: 'a sine on master');
      gateway.sendInt(inst, toggle, 0, 0);
      loudness(20);
      expect(loudness(100), 0, reason: 'off again');
    });

    test('urn: every number once, the empty bang, clear, auto-refill', () {
      open('urn');
      final dealt = at('.i', 60, 350);
      final empties = at('.i', 200, 400);
      final button = at('.b', 60, 160);
      final clear = at('.m', 170, 160);
      List<int> deal(int n) => clicks(button, dealt, n);
      const all = {0, 1, 2, 3, 4, 5};
      final round = deal(6);
      expect(round.toSet(), all, reason: 'each once');
      expect(value(empties), '0');
      click(button);
      expect(integer(dealt), round.last, reason: 'nothing new');
      expect(integer(empties), 1, reason: 'the right outlet');
      click(button);
      expect(integer(empties), 2, reason: 'every bang says so');
      click(clear);
      final orders = <String>{};
      for (var r = 0; r < 10; r++) {
        final again = deal(6);
        expect(again.toSet(), all, reason: 'all back');
        orders.add(again.join());
        click(clear);
      }
      expect(orders.length, greaterThan(1), reason: 'a new order');
      click(msg('3'));
      expect(deal(3).toSet(), {0, 1, 2}, reason: 'limit 3, refilled');
      click(msg('6'));
      // The toggle opens the gate: the empty bang reaches clear.
      final toggle = at('.t', 340, 290);
      gateway.sendInt(inst, toggle, 0, 1);
      final forever = deal(70);
      final counted = integer(empties);
      // Every seventh bang meets the empty urn, which refills it.
      for (var r = 0; r < 10; r++) {
        final chunk = forever.sublist(r * 7, r * 7 + 6);
        expect(chunk.toSet(), all, reason: 'round $r');
      }
      expect(counted, greaterThanOrEqualTo(10 + 2), reason: 'counted');
      gateway.sendInt(inst, toggle, 0, 0);
      click(clear);
      // A seed reshuffles the rest; what was dealt stays dealt.
      final two = deal(2);
      type(at('.i', 280, 160), 9);
      expect({...two, ...deal(4)}, all, reason: 'no repeats');
    });

    test('urn: seed 3 deals the same first round every time it opens', () {
      List<int> firstRound() {
        open('urn');
        final round = clicks(at('.b', 60, 160), at('.i', 60, 350), 6);
        gateway.disposeInstance(inst);
        return round;
      }

      final a = firstRound();
      expect(firstRound(), a);
      open('urn');
    });

    test('prob: loaded transitions, weights, dump, add, dead end', () {
      open('prob');
      final state = at('.i', 60, 410);
      final stuck = at('.i', 170, 460);
      final prob = at('.prob', 60, 350);
      final button = at('.b', 60, 160);
      expect(value(state), '0');
      final pairs = <(int, int)>[];
      var from = 0;
      for (final to in clicks(button, state, 3000)) {
        pairs.add((from, to));
        from = to;
      }
      expect(pairs.toSet(), {(0, 1), (0, 2), (1, 0), (1, 2), (2, 0)});
      double share((int, int) p) =>
          pairs.where((q) => q == p).length /
          pairs.where((q) => q.$1 == p.$1).length;
      expect(share((0, 1)), closeTo(0.75, 0.06), reason: '3 out of 4');
      expect(share((1, 0)), closeTo(0.5, 0.07), reason: 'alike');
      expect(share((2, 0)), 1, reason: 'always back to 0');
      final dump = at('.l', 300, 410);
      click(msg('dump'));
      expect(value(dump), '2 0 1', reason: 'the last one');
      // 0 2 4: the right boxes first, the left one sends.
      type(at('.i', 280, 560), 4);
      type(at('.i', 170, 560), 2);
      type(at('.i', 60, 560), 0);
      expect(value(at('.l', 60, 680)), '0 2 4');
      final next = <int>[];
      for (var i = 0; i < 1400; i++) {
        type(prob, 0);
        click(button);
        next.add(integer(state));
      }
      expect(
        next.where((n) => n == 2).length / next.length,
        closeTo(4 / 7, 0.06),
        reason: 'from 0 now 3 to 4 for state 2',
      );
      // A weight of 0 switches it off.
      gateway.sendList(inst, prob, 0, '0 2 0');
      for (var i = 0; i < 100; i++) {
        type(prob, 0);
        click(button);
        expect(integer(state), 1, reason: 'only 1 is left from 0');
      }
      // Dead end: 3 sets the state without sending; the bang reports it.
      final shown = value(state);
      click(msg('3'));
      expect(value(state), shown, reason: 'nothing sent');
      expect(value(stuck), '0');
      click(button);
      expect((value(state), integer(stuck)), (shown, 1), reason: 'stuck');
      click(button);
      expect(integer(state), 1, reason: 'back at 0, which goes to 1 now');
      // The seed: the same seed and start, the same chain.
      gateway.sendList(inst, prob, 0, '0 2 1');
      final seed = at('.i', 500, 160);
      List<int> chain() {
        type(prob, 0);
        return clicks(button, state, 30);
      }

      type(seed, 11);
      final a = chain();
      type(seed, 11);
      expect(chain(), a);
      click(msg('clear'));
      click(button);
      expect(integer(stuck), 2, reason: 'cleared: no way out of anything');
    });

    test('prob: seed 5 replays the same chain every time it opens', () {
      List<int> chain() {
        open('prob');
        final c = clicks(at('.b', 60, 160), at('.i', 60, 410), 40);
        gateway.disposeInstance(inst);
        return c;
      }

      final a = chain();
      expect(chain(), a);
      open('prob');
    });

    test('decide: 0 or 1, either way through the gate, the seed', () {
      open('decide');
      final flip = at('.i', 340, 350);
      final left = at('.i', 60, 630);
      final right = at('.i', 200, 630);
      final button = at('.b', 170, 160);
      final flips = clicks(button, flip, 1000);
      expect(flips.toSet(), {0, 1});
      final ones = flips.where((f) => f == 1).length;
      expect(ones, inInclusiveRange(400, 600), reason: 'a fair coin');
      expect(
        (integer(left), integer(right)),
        (1000 - ones, ones),
        reason: '0 goes left, 1 right, every bang counted once',
      );
      var longest = 1;
      var run = 1;
      for (var i = 1; i < flips.length; i++) {
        run = flips[i] == flips[i - 1] ? run + 1 : 1;
        longest = math.max(longest, run);
      }
      expect(longest, greaterThanOrEqualTo(4), reason: 'runs happen');
      final seed = at('.i', 280, 160);
      type(seed, 7);
      final a = clicks(button, flip, 40);
      type(seed, 7);
      expect(clicks(button, flip, 40), a, reason: 'seed 7 replays');
      // An int flips too, its value ignored.
      final decide = at('.decide', 200, 350);
      final counted = integer(left) + integer(right);
      gateway.sendInt(inst, decide, 0, 42);
      expect(value(flip), anyOf('0', '1'));
      expect(integer(left) + integer(right), counted, reason: 'no bang');
    });

    test('decide: seed 7 flips the same way every time it opens', () {
      List<int> flips() {
        open('decide');
        final f = clicks(at('.b', 170, 160), at('.i', 340, 350), 40);
        gateway.disposeInstance(inst);
        return f;
      }

      final a = flips();
      expect(flips(), a);
      open('decide');
    });

    test('decide: the toggle flips five times a second', () {
      open('decide');
      final toggle = at('.t', 60, 160);
      // metro keeps wall-clock time: bound the count by the time it ran.
      final clock = Stopwatch()..start();
      gateway.sendInt(inst, toggle, 0, 1);
      while (clock.elapsedMilliseconds < 1100) {
        render(4);
        sleep(const Duration(milliseconds: 5));
      }
      gateway.sendInt(inst, toggle, 0, 0);
      final ran = clock.elapsedMilliseconds;
      final n = integer(at('.i', 60, 630)) + integer(at('.i', 200, 630));
      expect(n, greaterThanOrEqualTo(3), reason: 'a tick at once, then more');
      expect(n, lessThanOrEqualTo(ran ~/ 200 + 1), reason: 'every 200 ms');
    });
  });

  test('every list type has a tutorial (#502)', () {
    for (final type in [
      '.pack', '.pak', '.unpack', '.iter', '.join', '.unjoin', '.append', //
      '.prepend', '.zl', '.listfunnel', '.substitute',
    ]) {
      expect(index.hasTutorial(type), isTrue, reason: type);
    }
    expect(index.tutorialFor('.pack'), index.tutorialFor('.pak'));
    expect(index.tutorialFor('.join'), index.tutorialFor('.unjoin'));
    expect(index.tutorialFor('.append'), index.tutorialFor('.prepend'));
    expect(index.tutorialFor('.listfunnel'), index.tutorialFor('.substitute'));
  });

  group('list tutorials (#502) do what their notes say', () {
    late int inst;
    late PatcherGraphSnapshot graph;

    void render(int blocks) {
      for (var i = 0; i < blocks; i++) {
        System.instance
          ..renderOffline(1)
          ..update();
      }
    }

    // Every tutorial is mounted while open (#528); so is this copy.
    void open(String slug) {
      inst = gateway.createInstance();
      gateway.parseJson(inst, jsonEncode(load(slug).payload.dump));
      graph = gateway.enumerate(inst);
      gateway.mountAsSource(inst);
      waitUntil(() => gateway.isSourceReady(inst), step: () => render(1));
      expect(gateway.isSourceReady(inst), isTrue, reason: '$slug mounted');
      render(20);
    }

    tearDown(() {
      gateway.disposeInstance(inst);
      render(20);
    });

    int at(String type, double x, double y) => graph.objects
        .firstWhere(
          (o) => o.type == type && o.position == Offset(x, y),
          orElse: () => throw StateError('no $type at ($x, $y)'),
        )
        .handleId;
    // A message box by its text: each tutorial's are unique.
    int msg(String text) => graph.objects
        .singleWhere((o) => o.type == '.m' && o.args == text)
        .handleId;
    void click(int id) => gateway.sendBang(inst, id, 0);
    // Typing a number into a box sends it on.
    void type(int id, num v) => v is int
        ? gateway.sendInt(inst, id, 0, v)
        : gateway.sendFloat(inst, id, 0, v.toDouble());
    String value(int id) => gateway.guiValue(inst, id);
    double number(int id) => double.parse(value(id));

    test('pack and pak: typed elements, cold inlets, pak sends from all', () {
      open('pack-pak');
      final out = at('.l', 60, 290);
      type(at('.i', 170, 160), 3);
      click(msg('bar'));
      expect(value(out), '', reason: 'the right inlets only store');
      type(at('.f', 60, 160), 1.7);
      expect(value(out), '1 3. bar', reason: 'int cut, float made, word kept');
      type(at('.f', 60, 160), 4);
      expect(value(out), '4 3. bar');
      click(at('.b', 390, 160));
      expect(value(out), '4 3. bar', reason: 'a bang sends as it stands');
      // A word at an int or float element is refused.
      gateway.sendMessage(inst, at('.pack', 60, 230), 1, 'word');
      click(at('.b', 390, 160));
      expect(value(out), '4 3. bar');
      final pk = at('.i', 60, 700);
      final pa = at('.i', 240, 700);
      type(at('.i', 240, 420), 5);
      expect((value(at('.l', 60, 540)), value(pk)), ('', '0'));
      expect((value(at('.l', 240, 540)), value(pa)), ('0 5', '1'));
      type(at('.i', 60, 420), 2);
      expect((value(at('.l', 60, 540)), value(pk)), ('2 5', '1'));
      expect((value(at('.l', 240, 540)), value(pa)), ('2 5', '2'));
      // pak takes a bang at any inlet.
      gateway.sendBang(inst, at('.pak', 240, 480), 1);
      expect(value(pa), '3');
    });

    test('unpack: right to left, typed outlets, only those reached', () {
      open('unpack');
      final o0 = at('.i', 60, 340);
      final o1 = at('.f', 170, 340);
      final o2 = at('.l', 280, 340);
      click(msg('1.7 2 foo'));
      expect((value(o0), number(o1), value(o2)), ('1', 2.0, 'foo'));
      click(msg('5 6'));
      expect((value(o0), number(o1), value(o2)), ('5', 6.0, 'foo'));
      // Items past the last outlet are dropped; a word at a number outlet
      // is refused and that outlet sends what it had.
      gateway.sendList(inst, at('.unpack', 60, 280), 0, 'bar 7 baz qux');
      expect((value(o0), number(o1), value(o2)), ('5', 7.0, 'baz'));
      click(at('.b', 340, 160));
      expect((value(o0), number(o1), value(o2)), ('5', 7.0, 'baz'));
      click(msg('10 3'));
      expect(number(at('.f', 60, 690)), 7, reason: '10 - 3, right first');
    });

    test('iter: one item at a time, the bang repeats, a number is one', () {
      open('iter');
      final last = at('.i', 60, 340);
      final count = at('.i', 180, 440);
      final up = at('.f', 300, 390);
      click(at('.b', 280, 160));
      expect(value(count), '0', reason: 'nothing to repeat yet');
      click(msg('60 64 67'));
      expect((value(last), value(count), number(up)), ('67', '3', 79.0));
      click(at('.b', 280, 160));
      expect(value(count), '6');
      click(msg('5'));
      expect((value(last), value(count), number(up)), ('5', '7', 17.0));
      gateway.sendList(inst, at('.+', 300, 340), 0, '60 64 67');
      expect(number(up), 17, reason: '+ ignores a list (note 2)');
    });

    test('join and unjoin: whole pieces, groups, the rest', () {
      open('join-unjoin');
      final join = at('.l', 60, 340);
      final pack = at('.l', 200, 340);
      click(msg('3 4'));
      expect((value(join), value(pack)), ('', ''), reason: 'right is cold');
      click(msg('1 2'));
      expect((value(join), value(pack)), ('1 2 3 4', '1 2'));
      click(at('.b', 320, 160));
      expect((value(join), value(pack)), ('1 2 3 4', '1 2'));
      // join 3 -1, from the note: every inlet sends.
      final j3 = gateway.createObject(inst, '.join', args: '3 -1');
      final j3l = gateway.createObject(inst, '.l');
      gateway.connect(
        inst,
        fromHandleId: j3,
        outlet: 0,
        toHandleId: j3l,
        inlet: 0,
      );
      gateway.sendInt(inst, j3, 2, 5);
      expect(value(j3l), '0 0 5');
      final g0 = at('.l', 60, 630);
      final g1 = at('.l', 170, 630);
      final rest = at('.l', 280, 690);
      click(msg('1 2 3 4 5'));
      expect((value(g0), value(g1), value(rest)), ('1 2', '3 4', 'rest 5'));
      click(msg('6 7 8'));
      expect((value(g0), value(g1), value(rest)), ('6 7', '3 4', 'rest 8'));
    });

    test('append and prepend: before, after, replaced, set', () {
      open('append-prepend');
      final pre = at('.l', 60, 290);
      final app = at('.l', 240, 350);
      type(at('.i', 60, 160), 60);
      expect((value(pre), value(app)), ('note 60', 'note 60 100'));
      click(msg('ctl'));
      expect(value(pre), 'note 60', reason: 'the right inlet sends nothing');
      type(at('.i', 60, 160), 61);
      expect((value(pre), value(app)), ('ctl 61', 'ctl 61 100'));
      click(msg('1'));
      type(at('.i', 60, 160), 62);
      expect(value(app), 'ctl 62 1');
      final packed = at('.l', 60, 640);
      final count = at('.i', 200, 740);
      type(at('.i', 60, 460), 5);
      expect((value(packed), value(count)), ('', '0'), reason: 'set: kept');
      click(at('.b', 200, 460));
      expect((value(packed), value(count)), ('5 0', '1'));
      // The title note: set at the left inlet is put in front like any word.
      gateway.sendMessage(inst, at('.prepend', 60, 230), 0, 'set ctl');
      expect(value(pre), 'ctl set ctl');
      // Note 4: a message box takes a list that arrives as its whole text.
      final m = gateway.createObject(inst, '.m', args: 'x');
      gateway.sendMessage(inst, m, 0, 'set 9');
      expect(value(m), 'set 9');
    });

    test('zl: len, rev, nth, rot, slice, sort, group, stream', () {
      open('zl');
      final left = at('.l', 60, 380);
      final leftN = at('.i', 200, 380);
      final right = at('.l', 330, 380);
      final btn = at('.b', 400, 160);
      click(msg('5 3 8 1'));
      expect(value(leftN), '4', reason: 'len of 5 3 8 1');
      click(msg('mode rev'));
      expect(value(left), '', reason: 'a mode switch sends nothing');
      click(btn);
      expect(value(left), '1 8 3 5');
      type(at('.i', 480, 260), 2);
      click(msg('mode nth'));
      click(btn);
      expect((value(leftN), value(right)), ('3', '5 8 1'));
      click(msg('mode rot'));
      click(btn);
      expect(value(left), '8 1 5 3');
      click(msg('mode slice'));
      click(btn);
      expect((value(left), value(right)), ('5 3', '8 1'));
      click(msg('mode sort'));
      click(btn);
      expect(value(left), '1 3 5 8');
      type(at('.i', 480, 260), -1);
      click(btn);
      expect((value(left), value(right)), ('8 5 3 1', '3 1 2 4'));
      click(msg('mode len'));
      click(btn);
      expect(value(leftN), '4');
      final input = at('.i', 60, 500);
      final group = at('.l', 60, 620);
      final stream = at('.l', 240, 620);
      final missing = at('.i', 400, 620);
      type(input, 1);
      type(input, 2);
      expect((value(group), value(stream), value(missing)), ('', '', '1'));
      type(input, 3);
      expect(
        (value(group), value(stream), value(missing)),
        ('1 2 3', '1 2 3', '0'),
      );
      type(input, 4);
      expect((value(group), value(stream)), ('1 2 3', '2 3 4'));
      type(input, 5);
      type(input, 6);
      expect((value(group), value(stream)), ('4 5 6', '4 5 6'));
    });

    test('listfunnel and substitute: index pairs, spray, replace', () {
      open('listfunnel-substitute');
      click(msg('60 64 67'));
      expect(value(at('.l', 60, 330)), '2 67', reason: 'the last pair');
      expect(
        [
          for (final x in [200.0, 300.0, 400.0]) value(at('.i', x, 390)),
        ],
        ['60', '64', '67'],
      );
      final lf = gateway.createObject(inst, '.listfunnel', args: '1');
      final lfl = gateway.createObject(inst, '.l');
      gateway.connect(
        inst,
        fromHandleId: lf,
        outlet: 0,
        toHandleId: lfl,
        inlet: 0,
      );
      gateway.sendList(inst, lf, 0, '60 64');
      expect(value(lfl), '2 64', reason: 'listfunnel 1 starts at 1');
      final left = at('.l', 60, 680);
      final right = at('.l', 200, 680);
      final first = at('.l', 330, 680);
      click(msg('60 64 60'));
      expect(
        (value(left), value(right), value(first)),
        ('72 64 72', '', '72 64 60'),
      );
      click(msg('62 64'));
      expect((value(left), value(right)), ('72 64 72', '62 64'));
      type(at('.i', 330, 500), 64);
      click(msg('60 64 60'));
      expect(value(left), '60 72 60', reason: 'now 64 is the match');
      gateway.sendInt(inst, at('.substitute', 60, 620), 2, 0);
      click(msg('60 64 60'));
      expect(value(left), '60 0 60', reason: 'the right inlet: replacement');
    });
  });

  test('every string type has a tutorial (#503)', () {
    for (final type in [
      '.sprintf', '.regexp', '.tosymbol', '.fromsymbol', '.atoi', '.itoa', //
      '.combine', '.spell', '.tolower', '.toupper',
    ]) {
      expect(index.hasTutorial(type), isTrue, reason: type);
    }
    expect(index.tutorialFor('.tosymbol'), index.tutorialFor('.fromsymbol'));
    expect(index.tutorialFor('.atoi'), index.tutorialFor('.itoa'));
    expect(index.tutorialFor('.tolower'), index.tutorialFor('.toupper'));
  });

  group('string tutorials (#503) do what their notes say', () {
    late int inst;
    late PatcherGraphSnapshot graph;

    void render(int blocks) {
      for (var i = 0; i < blocks; i++) {
        System.instance
          ..renderOffline(1)
          ..update();
      }
    }

    // Every tutorial is mounted while open (#528); so is this copy.
    void open(String slug) {
      inst = gateway.createInstance();
      gateway.parseJson(inst, jsonEncode(load(slug).payload.dump));
      graph = gateway.enumerate(inst);
      gateway.mountAsSource(inst);
      waitUntil(() => gateway.isSourceReady(inst), step: () => render(1));
      expect(gateway.isSourceReady(inst), isTrue, reason: '$slug mounted');
      render(20);
    }

    tearDown(() {
      gateway.disposeInstance(inst);
      render(20);
    });

    int at(String type, double x, double y) => graph.objects
        .firstWhere(
          (o) => o.type == type && o.position == Offset(x, y),
          orElse: () => throw StateError('no $type at ($x, $y)'),
        )
        .handleId;
    // A message box by its text: each tutorial's are unique.
    int msg(String text) => graph.objects
        .singleWhere((o) => o.type == '.m' && o.args == text)
        .handleId;
    void click(int id) => gateway.sendBang(inst, id, 0);
    // Typing a number into a box sends it on.
    void type(int id, num v) => v is int
        ? gateway.sendInt(inst, id, 0, v)
        : gateway.sendFloat(inst, id, 0, v.toDouble());
    // Typing into a text field and pressing Enter stores and sends the text.
    void enter(int field, String text) =>
        gateway.sendList(inst, field, 0, text);
    String value(int id) => gateway.guiValue(inst, id);
    // A fresh object wired to a fresh list box, to check what a note says
    // about a case the patch does not wire up.
    (int, int) probe(String t, String args, [int outlet = 0]) {
      final o = gateway.createObject(inst, t, args: args);
      final l = gateway.createObject(inst, '.l');
      gateway.connect(
        inst,
        fromHandleId: o,
        outlet: outlet,
        toHandleId: l,
        inlet: 0,
      );
      return (o, l);
    }

    test('sprintf: a unit, two inlets, width, precision, as text', () {
      open('sprintf');
      final freq = at('.l', 60, 320);
      type(at('.i', 60, 200), 440);
      expect(value(freq), '440 Hz');
      type(at('.sprintf', 60, 260), 440.7);
      expect(value(freq), '440 Hz', reason: 'a float is cut to an int');
      final note = at('.l', 300, 320);
      click(msg('90'));
      expect(value(note), '', reason: 'the right inlet only stores');
      click(msg('60'));
      expect(value(note), 'note 60 90');
      type(at('.i', 60, 420), 7);
      expect(value(at('.l', 60, 540)), '007.wav');
      type(at('.f', 300, 420), 0.5);
      expect(value(at('.l', 300, 540)), 'gain 0.50');
      // Note 2: a %d never set writes 0.
      final (fresh, freshOut) = probe('.sprintf', 'note %d %d');
      gateway.sendInt(inst, fresh, 0, 60);
      expect(value(freshOut), 'note 60 0');
      // Note 4: a list fills from the left; a bang formats again.
      final sp = at('.sprintf', 300, 260);
      gateway.sendList(inst, sp, 0, '61 90');
      expect(value(note), 'note 61 90');
      gateway.sendInt(inst, sp, 1, 80);
      click(sp);
      expect(value(note), 'note 61 80');
      // The title note: %x and %g are copied through; symout is dropped.
      final (other, otherOut) = probe('.sprintf', '%x|%g');
      gateway.sendList(inst, other, 0, '255 1.5');
      expect(value(otherOut), '%x|%g');
      final (sym, symOut) = probe('.sprintf', 'symout freq %d');
      gateway.sendInt(inst, sym, 0, 3);
      expect(value(symOut), 'freq 3');
    });

    test('regexp: matches, groups, substitution, no match', () {
      open('regexp');
      final sub = at('.l', 60, 420);
      final groups = at('.l', 170, 420);
      final match = at('.l', 280, 420);
      final none = at('.l', 390, 420);
      final count = at('.i', 500, 540);
      click(at('.b', 60, 220));
      expect(
        (value(sub), value(groups), value(match), value(none), value(count)),
        ('c#4 e#5 g', 'e 5', 'e5', '', '2'),
      );
      click(msg('hat'));
      expect(
        (value(sub), value(match), value(none), value(count)),
        ('c#4 e#5 g', 'e5', 'hat', '2'),
        reason: 'no match: only the right outlet',
      );
      enter(at('.textedit', 60, 270), 'a1 b2 x');
      expect((value(sub), value(count)), ('a#1 b#2 x', '4'));
      // Note 3: %0 inserts the whole match.
      final (whole, wholeOut) = probe('.regexp', '[a-g][0-9] <%0>');
      gateway.sendList(inst, whole, 0, 'c4 d');
      expect(value(wholeOut), '<c4> d');
      // The title note: re is a message to match, not a command; \s is a
      // space; \b is not supported, so everything leaves unmatched.
      final (re, reOut) = probe('.regexp', 'a', 3);
      gateway.sendMessage(inst, re, 0, 're b');
      expect(value(reOut), 're b');
      final (space, spaceOut) = probe('.regexp', r'c\s4', 2);
      gateway.sendList(inst, space, 0, 'c 4');
      expect(value(spaceOut), 'c 4');
      final (wb, wbOut) = probe('.regexp', r'\bc', 3);
      gateway.sendList(inst, wb, 0, 'c');
      expect(value(wbOut), 'c');
    });

    test('tosymbol and fromsymbol: join, split, separator, parse', () {
      open('tosymbol-fromsymbol');
      final sym = at('.l', 60, 390);
      final back = at('.l', 220, 450);
      click(at('.b', 60, 220));
      expect((value(sym), value(back)), ('osc/3/amp', 'osc 3 amp'));
      click(msg('-'));
      expect(value(sym), 'osc/3/amp', reason: 'the separator sends nothing');
      click(at('.b', 60, 220));
      expect((value(sym), value(back)), ('osc-3-amp', 'osc-3-amp'));
      final field = at('.textedit', 60, 540);
      final list = at('.l', 60, 660);
      final item = at('.i', 220, 720);
      click(field);
      expect((value(list), value(item)), ('60 64 67', '67'));
      enter(field, '72');
      expect((value(list), value(item)), ('60 64 67', '72'));
      // The title note: tosymbol's symbol leaves as a list of one item.
      final (one, oneOut) = probe('.tosymbol', '/');
      gateway.sendList(inst, one, 0, 'a b');
      expect(value(oneOut), 'a/b');
    });

    test('atoi and itoa: codes, back to text, append, bang, UTF-8', () {
      open('atoi-itoa');
      final codes = at('.l', 60, 320);
      final text = at('.l', 220, 440);
      final field = at('.textedit', 60, 200);
      click(field);
      expect((value(codes), value(text)), ('104 105', 'hi'));
      enter(field, 'a b');
      expect((value(codes), value(text)), ('97 32 98', 'a b'));
      enter(field, 'hi');
      type(at('.i', 340, 260), 33);
      expect(value(text), 'hi', reason: 'the middle inlet sends nothing');
      click(at('.b', 460, 260));
      expect(value(text), 'hi!');
      // Note 3: one code at a time builds a word.
      enter(field, 'x');
      gateway.sendInt(inst, at('.itoa', 220, 380), 2, 72);
      for (final c in [97, 32, 72]) {
        type(at('.i', 340, 260), c);
      }
      click(at('.b', 460, 260));
      expect(value(text), 'Ha H');
      // The title note: UTF-8, and itoa's text is always a list.
      enter(field, 'é');
      expect((value(codes), value(text)), ('233', 'é'));
      final (n, nOut) = probe('.itoa', '');
      gateway.sendList(inst, n, 0, '52 50');
      expect(value(nOut), '42');
    });

    test('combine: a file name, cold and hot inlets, triggers -1', () {
      open('combine');
      final name = at('.l', 60, 330);
      click(at('.b', 170, 200));
      expect(value(name), 'kick-1.wav');
      type(at('.i', 240, 200), 2);
      expect(value(name), 'kick-1.wav', reason: 'the third inlet only stores');
      click(msg('hat'));
      expect(value(name), 'hat-2.wav');
      type(at('.i', 200, 420), 4);
      expect(value(at('.l', 60, 540)), 'bus/4');
      // The title note: triggers 2 makes only the third inlet send.
      final (t2, t2Out) = probe('.combine', 'triggers 2 a b c');
      gateway.sendMessage(inst, t2, 0, 'x');
      expect(value(t2Out), '');
      gateway.sendMessage(inst, t2, 2, 'z');
      expect(value(t2Out), 'xbz');
    });

    test('spell: codes, a space, iter, padding after the text', () {
      open('spell');
      final codes = at('.l', 60, 320);
      final field = at('.textedit', 60, 200);
      click(field);
      expect((value(codes), value(at('.i', 220, 380))), ('104 105', '105'));
      enter(field, 'a b');
      expect(value(codes), '97 32 98');
      type(at('.i', 60, 460), 7);
      expect(value(at('.l', 60, 580)), '55 48 48');
      // The title note: a number digit by digit; no bang; 32 by default.
      final spell = at('.spell', 60, 260);
      gateway.sendInt(inst, spell, 0, 123);
      expect(value(codes), '49 50 51');
      click(spell);
      expect(value(codes), '49 50 51', reason: 'spell takes no bang');
      final (pad, padOut) = probe('.spell', '3');
      gateway.sendInt(inst, pad, 0, 7);
      expect(value(padOut), '55 32 32');
    });

    test('tolower and toupper: case, the rest kept, route ignores case', () {
      open('tolower-toupper');
      final upper = at('.l', 60, 300);
      final lower = at('.l', 200, 300);
      final field = at('.textedit', 60, 180);
      click(field);
      expect((value(upper), value(lower)), ('HELLO', 'hello'));
      enter(field, 'Grüße 42');
      expect((value(upper), value(lower)), ('GRüßE 42', 'grüße 42'));
      final plays = at('.i', 60, 650);
      final stops = at('.i', 170, 650);
      final rest = at('.l', 280, 590);
      click(msg('PLAY'));
      click(msg('Stop'));
      expect((value(plays), value(stops)), ('1', '1'));
      final typed = at('.textedit', 280, 400);
      enter(typed, 'pLaY');
      expect(value(plays), '2');
      enter(typed, 'Pause');
      expect((value(plays), value(stops), value(rest)), ('2', '1', 'pause'));
      // The title note: a number passes through as a number.
      final (up, _) = probe('.toupper', '');
      final n = gateway.createObject(inst, '.i');
      gateway.connect(
        inst,
        fromHandleId: up,
        outlet: 0,
        toHandleId: n,
        inlet: 0,
      );
      gateway.sendInt(inst, up, 0, 5);
      expect(value(n), '5');
    });
  });

  test('every I/O, messaging and value type has a tutorial (#504)', () {
    for (final type in ['.s', '.r', '.forward', '.value', '.print']) {
      expect(index.hasTutorial(type), isTrue, reason: type);
    }
    expect(index.tutorialFor('.s'), index.tutorialFor('.r'));
  });

  group(
    'I/O, messaging and value tutorials (#504) do what their notes say',
    () {
      late int inst;
      late PatcherGraphSnapshot graph;
      final others = <int>[];

      void render(int blocks) {
        for (var i = 0; i < blocks; i++) {
          System.instance
            ..renderOffline(1)
            ..update();
        }
      }

      void mount(int id) {
        gateway.mountAsSource(id);
        waitUntil(() => gateway.isSourceReady(id), step: () => render(1));
        expect(gateway.isSourceReady(id), isTrue, reason: 'mounted');
        render(20);
      }

      // Every tutorial is mounted while open (#528); so is this copy. [name]
      // opens it the way a project copy opens: named, on the engine bus.
      void open(String slug, {String name = ''}) {
        inst = gateway.createInstance(name: name);
        gateway.parseJson(inst, jsonEncode(load(slug).payload.dump));
        graph = gateway.enumerate(inst);
        mount(inst);
      }

      tearDown(() {
        gateway.disposeInstance(inst);
        for (final o in others) {
          gateway.disposeInstance(o);
        }
        others.clear();
        render(20);
      });

      int at(String type, double x, double y) => graph.objects
          .firstWhere(
            (o) => o.type == type && o.position == Offset(x, y),
            orElse: () => throw StateError('no $type at ($x, $y)'),
          )
          .handleId;
      int msg(String text) => graph.objects
          .singleWhere((o) => o.type == '.m' && o.args == text)
          .handleId;
      // A send reaches its receive on the next rendered block.
      String value(int id) {
        render(3);
        return gateway.guiValue(inst, id);
      }

      void click(int id) => gateway.sendBang(inst, id, 0);
      void type(int id, num v) => v is int
          ? gateway.sendInt(inst, id, 0, v)
          : gateway.sendFloat(inst, id, 0, v.toDouble());
      // A fresh object in [i] wired to a fresh list box.
      (int, int) probe(int i, String t, String args, [String box = '.l']) {
        final o = gateway.createObject(i, t, args: args);
        final l = gateway.createObject(i, box);
        gateway.connect(i, fromHandleId: o, outlet: 0, toHandleId: l, inlet: 0);
        return (o, l);
      }

      // A second, separate patch, mounted.
      int another({String name = ''}) {
        final o = gateway.createInstance(name: name);
        others.add(o);
        mount(o);
        return o;
      }

      test('s and r: a number, a bang, a list, local names, the bus', () async {
        open('s-r', name: 'tutorials.s_r');
        final pitch = at('.i', 330, 220);
        final hits = at('.i', 330, 420);
        type(at('.i', 60, 160), 64);
        expect(value(pitch), '64');
        click(msg('72'));
        expect(value(pitch), '72');
        click(at('.b', 60, 300));
        final first = value(hits);
        click(at('.b', 60, 300));
        expect(
          int.parse(value(hits)),
          int.parse(first) + 1,
          reason: 'the counter counts the clicks',
        );
        // The title note: a list goes through too.
        final (_, list) = probe(inst, '.r', 'notes');
        final sendNotes = gateway.createObject(inst, '.s', args: 'notes');
        gateway.sendList(inst, sendNotes, 0, '60 100');
        expect(value(list), '60 100');
        // A name belongs to its patch: an r in another patch hears nothing.
        final other = another();
        final (_, otherPitch) = probe(other, '.r', 'pitch', '.i');
        type(at('.i', 60, 160), 65);
        expect(value(pitch), '65');
        expect(gateway.guiValue(other, otherPitch), '0');
        // Note 3: s publishes on patcher.<patch>.<name>, and the Code surface's
        // patch.tutorials.s_r.send('pitch', 67) publishes a float there.
        final heard = <BusValue>[];
        final sub = Bus.subscribe('patcher.tutorials.s_r.pitch')
            .listen((f) => heard.add(f.value));
        type(at('.i', 60, 160), 66);
        await Future<void>.delayed(Duration.zero);
        await sub.cancel();
        expect(heard, [const BusInt(66)]);
        expect(value(pitch), '66');
        Bus.publish('patcher.tutorials.s_r.pitch', const BusFloat(67));
        expect(value(pitch), '67');
      });

      test('s and r: every r of a name hears an s (libYSE 3.2)', () {
        // The title note: any number of r objects share a name.
        open('s-r');
        final boxes = [
          for (var i = 0; i < 3; i++) probe(inst, '.r', 'pitch', '.i').$2,
        ];
        type(at('.i', 60, 160), 61);
        final got = [
          for (final b in [at('.i', 330, 220), ...boxes]) value(b),
        ];
        expect(got, everyElement('61'));
      });

      test('forward: no name, a name, another, nowhere, a number', () {
        open('forward');
        final number = at('.i', 60, 160);
        final left = at('.i', 60, 400);
        final right = at('.i', 200, 400);
        type(number, 5);
        expect((value(left), value(right)), ('0', '0'), reason: 'no name yet');
        click(msg('left'));
        type(number, 7);
        expect((value(left), value(right)), ('7', '0'));
        click(msg('right'));
        type(number, 8);
        expect((value(left), value(right)), ('7', '8'));
        click(msg('nowhere'));
        type(number, 9);
        expect((value(left), value(right)), ('7', '8'), reason: 'lost');
        // Note 3: a number is a name too.
        final fwd = at('.forward', 60, 240);
        final (_, two) = probe(inst, '.r', '2', '.i');
        gateway.sendInt(inst, fwd, 1, 2);
        type(number, 10);
        expect(value(two), '10');
        // The title note: send left on the left inlet is passed on as it is.
        final (_, words) = probe(inst, '.r', 'words');
        gateway.sendMessage(inst, fwd, 1, 'words');
        gateway.sendMessage(inst, fwd, 0, 'send left');
        expect(value(words), 'send left');
        expect(value(left), '7');
      });

      test('value: a start value, stored silently, set and read anywhere', () {
        open('value');
        final out = at('.f', 360, 280);
        final read = at('.b', 360, 160);
        click(read);
        expect(double.parse(value(out)), 0.5);
        // Each value gain sends only on a bang: wire a box to the left one to
        // see that storing sends nothing.
        final leftValue = at('.value', 60, 220);
        final watch = gateway.createObject(inst, '.f');
        gateway.connect(
          inst,
          fromHandleId: leftValue,
          outlet: 0,
          toHandleId: watch,
          inlet: 0,
        );
        type(at('.f', 60, 160), 0.8);
        expect(double.parse(value(out)), 0.5, reason: 'only stored');
        expect(double.parse(value(watch)), 0, reason: 'stores, sends nothing');
        click(read);
        expect(double.parse(value(out)), closeTo(0.8, 1e-6));
        click(msg('0.25'));
        click(read);
        expect(double.parse(value(out)), 0.25);
        // The title note: a list is stored too.
        gateway.sendList(inst, leftValue, 0, '1 2');
        final (reader, list) = probe(inst, '.value', 'gain');
        click(reader);
        expect(value(list), '1 2');
        // A name is shared only inside its patch.
        final other = another();
        final (theirs, theirOut) = probe(other, '.value', 'gain 3', '.i');
        gateway.sendBang(other, theirs, 0);
        render(3);
        expect(gateway.guiValue(other, theirOut), '3', reason: 'its own');
        click(read);
        expect(value(list), '1 2', reason: 'this patch keeps its own');
      });

      test('print: a named line, the default name, the per-tick cap', () async {
        final lines = <String>[];
        final sub = Log.instance.messages.listen(lines.add);
        addTearDown(sub.cancel);
        open('print');
        type(at('.i', 60, 160), 60);
        click(msg('hello'));
        click(at('.b', 310, 160));
        render(3);
        click(at('.b', 60, 320));
        render(3);
        await waitUntilAsync(
          () => lines.any((l) => l.contains('dropped')),
          pause: const Duration(milliseconds: 10),
        );
        final printed = [
          for (final l in lines)
            if (l.contains(': ')) l.substring(l.indexOf(RegExp(r'\w+: '))),
        ];
        expect(printed, [
          'pitch: 60',
          'print: hello',
          'print: bang',
          'flood: 1',
          'flood: 2',
          'flood: rate limit reached (2 per tick); further messages dropped',
        ]);
        expect(
          lines.first,
          startsWith('(App Message)'),
          reason: "the engine's tag in front",
        );
      });
    },
  );

  test('every data store and sequencer type has a tutorial (#505)', () {
    for (final type in [
      '.coll', '.table', '.funbuff', '.bag', '.capture', //
      '.textfile', '.seq', '.qlist', '.mtr',
    ]) {
      expect(index.hasTutorial(type), isTrue, reason: type);
    }
  });

  group(
    'data store and sequencer tutorials (#505) do what their notes say',
    () {
      late int inst;
      late PatcherGraphSnapshot graph;
      final others = <int>[];

      void render(int blocks) {
        for (var i = 0; i < blocks; i++) {
          System.instance
            ..renderOffline(1)
            ..update();
        }
      }

      void mount(int id) {
        gateway.mountAsSource(id);
        waitUntil(() => gateway.isSourceReady(id), step: () => render(1));
        expect(gateway.isSourceReady(id), isTrue, reason: 'mounted');
        render(20);
      }

      // Every tutorial is mounted while open (#528).
      void open(String slug) {
        inst = gateway.createInstance();
        gateway.parseJson(inst, jsonEncode(load(slug).payload.dump));
        graph = gateway.enumerate(inst);
        mount(inst);
      }

      tearDown(() {
        gateway.disposeInstance(inst);
        for (final o in others) {
          gateway.disposeInstance(o);
        }
        others.clear();
        render(20);
      });

      int at(String type, double x, double y) => graph.objects
          .firstWhere(
            (o) => o.type == type && o.position == Offset(x, y),
            orElse: () => throw StateError('no $type at ($x, $y)'),
          )
          .handleId;
      int msg(String text) => graph.objects
          .singleWhere((o) => o.type == '.m' && o.args == text)
          .handleId;
      String value(int id) => gateway.guiValue(inst, id);
      void click(int id) => gateway.sendBang(inst, id, 0);
      void type(int id, num v) => v is int
          ? gateway.sendInt(inst, id, 0, v)
          : gateway.sendFloat(inst, id, 0, v.toDouble());
      // A fresh object in [i] wired to a fresh display box.
      (int, int) probe(int i, String t, String args, [String box = '.l']) {
        final o = gateway.createObject(i, t, args: args);
        final l = gateway.createObject(i, box);
        gateway.connect(i, fromHandleId: o, outlet: 0, toHandleId: l, inlet: 0);
        return (o, l);
      }

      // A file read or write finishes on a worker thread and is delivered on a
      // later block: render with real pauses until [done] holds.
      void renderUntil(bool Function() done) {
        waitUntil(
          done,
          step: () => render(2),
          pause: const Duration(milliseconds: 2),
        );
      }

      // Runs [body] with the process's working directory set to a fresh temp
      // folder and hands it the folder where a relative file name lands
      // ([engineFileDir]: that temp folder, #541), cleared of [names] before
      // and after.
      void inTempDir(List<String> names, void Function(Directory dir) body) {
        final temp = Directory.systemTemp.createTempSync('phi_505_');
        final old = Directory.current;
        pinEngineLogFile();
        Directory.current = temp;
        final dir = engineFileDir();
        void clear() {
          for (final n in names) {
            final f = File('${dir.path}${Platform.pathSeparator}$n');
            if (f.existsSync()) f.deleteSync();
          }
        }

        clear();
        try {
          body(dir);
        } finally {
          clear();
          Directory.current = old;
          temp.deleteSync(recursive: true);
        }
      }

      test('coll: recall, next and dump, a shared name, a file', () {
        open('coll');
        inTempDir(['cues.txt'], (dir) {
          final data = at('.l', 60, 320);
          final address = at('.l', 250, 380);
          final recall = at('.i', 60, 200);
          type(recall, 2);
          expect(value(data), '62 65 69');
          click(msg('intro'));
          expect(value(data), '0 0 0');
          // Note 2: next walks the stored order and wraps; the address first.
          final walked = <String>[];
          for (var i = 0; i < 5; i++) {
            click(msg('next'));
            walked.add('${value(address)} = ${value(data)}');
          }
          expect(walked, [
            'address 1 = 60 64 67',
            'address 2 = 62 65 69',
            'address 3 = 64 67 71',
            'address intro = 0 0 0',
            'address 1 = 60 64 67',
          ]);
          final (dumpDone, dumps) = probe(inst, '.counter', '', '.i');
          gateway.connect(
            inst,
            fromHandleId: at('.coll', 60, 260),
            outlet: 2,
            toHandleId: dumpDone,
            inlet: 0,
          );
          click(msg('dump'));
          expect(value(data), '0 0 0', reason: 'intro is the last entry');
          expect(value(dumps), '1', reason: 'the third outlet banged');
          // Note 3: the middle coll shares the collection.
          type(at('.i', 60, 460), 79);
          type(recall, 4);
          expect(value(data), '72 76 79');
          // Title note: a one-number entry leaves as a number.
          final (reader, single) = probe(inst, '.coll', 'cues', '.i');
          gateway.sendList(inst, at('.coll', 60, 580), 0, '5 42');
          gateway.sendInt(inst, reader, 0, 5);
          expect(value(single), '42');
          // Each coll walks with its own pointer: the middle one starts at 1.
          final mid = at('.coll', 60, 580);
          final midData = gateway.createObject(inst, '.l');
          gateway.connect(
            inst,
            fromHandleId: mid,
            outlet: 0,
            toHandleId: midData,
            inlet: 0,
          );
          gateway.sendMessage(inst, mid, 0, 'next');
          expect(value(midData), '60 64 67');
          // Note 4: write, clear, read back.
          final files = at('.coll', 60, 780);
          final (loaded, reads) = probe(inst, '.counter', '', '.i');
          gateway.connect(
            inst,
            fromHandleId: files,
            outlet: 3,
            toHandleId: loaded,
            inlet: 0,
          );
          click(msg('write cues.txt'));
          final file = File('${dir.path}${Platform.pathSeparator}cues.txt');
          // The write job creates the file before it writes the bytes (#610).
          renderUntil(
            () => fileHolds(file, (text) => text.contains('intro, 0 0 0;')),
          );
          expect(file.existsSync(), isTrue, reason: whereIs('cues.txt'));
          expect(file.readAsStringSync(), contains('2, 62 65 69;'));
          expect(file.readAsStringSync(), contains('intro, 0 0 0;'));
          click(msg('clear'));
          gateway.sendList(inst, data, 0, 'none');
          type(recall, 2);
          expect(value(data), 'none', reason: 'cleared: nothing is sent');
          click(msg('read cues.txt'));
          renderUntil(() => value(reads) == '1');
          expect(value(reads), '1', reason: 'the fourth outlet banged');
          type(recall, 2);
          expect(value(data), '62 65 69');
        });
      });

      test('table: a step sequence, a changed step, a weighted dice', () {
        open('table');
        final address = at('.i', 60, 400);
        final out = at('.i', 60, 520);
        const steps = [60, 62, 64, 65, 67, 69, 71, 72];
        for (var a = 0; a < 8; a++) {
          type(address, a);
          expect(value(out), '${steps[a]}', reason: 'step $a');
        }
        // Note 1: the metro steps the counter through % 8.
        final toggle = at('.t', 60, 200);
        gateway.sendInt(inst, toggle, 0, 1);
        gateway.sendInt(inst, toggle, 0, 0);
        final step = int.parse(value(address));
        expect(step, inInclusiveRange(0, 7), reason: 'the first tick at once');
        expect(value(out), '${steps[step]}');
        // Note 2: a value waits on the right inlet for the next address.
        type(address, 3);
        expect(value(out), '65');
        gateway.sendInt(inst, at('.i', 200, 400), 0, 72);
        gateway.sendList(inst, out, 0, '0');
        type(address, 3);
        expect(value(out), '0', reason: 'stored, nothing sent');
        type(address, 3);
        expect(value(out), '72');
        // Note 3: weights 1 2 0 5.
        final dice = at('.b', 60, 620);
        final picked = at('.i', 60, 730);
        final counts = List.filled(4, 0);
        for (var i = 0; i < 1600; i++) {
          click(dice);
          counts[int.parse(value(picked))]++;
        }
        expect(counts[2], 0, reason: 'weight 0 never comes up');
        expect(counts[3], inInclusiveRange(800, 1200), reason: '$counts');
        expect(counts[1], inInclusiveRange(250, 550), reason: '$counts');
        expect(counts[0], inInclusiveRange(100, 330), reason: '$counts');
        // quantile picks by a number: the half-way point of 8 falls in 3.
        final (q, qOut) = probe(inst, '.table', '4', '.i');
        gateway.sendMessage(inst, q, 0, 'set 0 1 2 0 5');
        gateway.sendMessage(inst, q, 0, 'fquantile 0.5');
        expect(value(qOut), '3');
        gateway.sendMessage(inst, q, 0, 'fquantile 0.2');
        expect(value(qOut), '1');
        // Title note: a second table of the same name does not share.
        final named = gateway.createObject(inst, '.table', args: 'steps 4');
        final (twin, twinOut) = probe(inst, '.table', 'steps 4', '.i');
        gateway.sendList(inst, named, 0, '1 9');
        gateway.sendInt(inst, twin, 0, 1);
        expect(value(twinOut), '0');
      });

      test('funbuff: a staircase, interp, a stored pair, next and goto', () {
        open('funbuff');
        final x = at('.i', 60, 220);
        final y = at('.f', 60, 400);
        final dx = at('.i', 180, 400);
        type(x, 150);
        expect(double.parse(value(y)), 50);
        type(x, 400);
        expect(double.parse(value(y)), 20);
        type(x, -5);
        expect(double.parse(value(y)), 20, reason: 'below 0: nothing sent');
        // Note 2.
        type(at('.f', 260, 220), 200.0);
        expect(double.parse(value(y)), 35);
        type(at('.f', 260, 220), 500.0);
        expect(double.parse(value(y)), 20);
        type(at('.f', 260, 220), -50.0);
        expect(double.parse(value(y)), 10);
        // Note 3.
        type(at('.i', 160, 220), 99);
        gateway.sendFloat(inst, y, 0, 0);
        type(x, 200);
        expect(double.parse(value(y)), 0, reason: 'stored, nothing sent');
        type(x, 250);
        expect(double.parse(value(y)), 99);
        // Note 4.
        final (endCount, ends) = probe(inst, '.counter', '', '.i');
        gateway.connect(
          inst,
          fromHandleId: at('.funbuff', 60, 340),
          outlet: 2,
          toHandleId: endCount,
          inlet: 0,
        );
        final walked = <String>[];
        for (var i = 0; i < 4; i++) {
          click(msg('next'));
          walked.add('${value(dx)} ${double.parse(value(y))}');
        }
        expect(walked, ['0 10.0', '100 50.0', '100 99.0', '100 20.0']);
        expect(value(ends), '0');
        click(msg('next'));
        expect(value(ends), '1', reason: 'past the last pair');
        click(msg('goto 0'));
        click(msg('next'));
        expect((value(dx), double.parse(value(y))), ('0', 10.0));
      });

      test('bag: toggles add and remove, a bang lists them newest first', () {
        open('bag');
        final held = at('.l', 380, 400);
        final show = at('.b', 380, 200);
        click(show);
        expect(value(held), 'held');
        gateway.sendInt(inst, at('.t', 60, 200), 0, 1);
        gateway.sendInt(inst, at('.t', 160, 200), 0, 1);
        click(show);
        expect(value(held), 'held 64 60');
        gateway.sendInt(inst, at('.t', 60, 200), 0, 0);
        click(show);
        expect(value(held), 'held 64');
        // Title note: at most once, unless the bag has an argument.
        final bag = at('.bag', 60, 340);
        gateway.sendList(inst, bag, 0, '64 1');
        click(show);
        expect(value(held), 'held 64');
        final (dup, dupCount) = probe(inst, '.bag', 'dup', '.i');
        gateway.sendList(inst, dup, 0, '64 1');
        gateway.sendInt(inst, dup, 0, 64);
        gateway.sendMessage(inst, dup, 0, 'length');
        expect(value(dupCount), '2');
        click(msg('clear'));
        click(show);
        expect(value(held), 'held');
      });

      test('capture: a ring of four, dump, count, clear', () {
        open('capture');
        final add = at('.b', 60, 200);
        final past = at('.l', 300, 500);
        final count = at('.i', 160, 440);
        for (var i = 0; i < 6; i++) {
          click(add);
        }
        expect(value(at('.i', 60, 320)), '6');
        click(at('.b', 240, 200));
        expect(value(past), 'past 3 4 5 6');
        click(msg('count'));
        expect(value(count), '6');
        click(msg('count'));
        expect(value(count), '0');
        // Title note: a list is one item per element.
        final capture = at('.capture', 60, 380);
        gateway.sendList(inst, capture, 0, '7 8');
        click(at('.b', 240, 200));
        expect(value(past), 'past 5 6 7 8');
        click(msg('clear'));
        click(at('.b', 240, 200));
        expect(value(past), 'past');
        click(msg('count'));
        expect(value(count), '2', reason: 'clear does not reset the count');
      });

      test('textfile: lines with cr, line n, query, a file', () {
        open('textfile');
        inTempDir(['lines.txt'], (dir) {
          final number = at('.i', 60, 200);
          final count = at('.i', 200, 510);
          final shown = at('.l', 60, 570);
          for (final n in [60, 64, 67]) {
            type(number, n);
          }
          click(msg('cr'));
          click(msg('intro'));
          click(msg('cr'));
          click(msg('query'));
          expect(value(count), '2');
          final lineBox = at('.i', 440, 200);
          type(lineBox, 1);
          expect(value(shown), '60 64 67');
          type(lineBox, 2);
          expect(value(shown), 'intro');
          // The title note: dump sends every line.
          final (zl, dumped) = probe(inst, '.zl', 'group');
          gateway.connect(
            inst,
            fromHandleId: at('.textfile', 60, 450),
            outlet: 0,
            toHandleId: zl,
            inlet: 0,
          );
          gateway.sendMessage(inst, at('.textfile', 60, 450), 0, 'dump');
          gateway.sendBang(inst, zl, 0);
          expect(value(dumped), '60 64 67 intro');
          // Note 3.
          final (loaded, reads) = probe(inst, '.counter', '', '.i');
          gateway.connect(
            inst,
            fromHandleId: at('.textfile', 60, 450),
            outlet: 2,
            toHandleId: loaded,
            inlet: 0,
          );
          click(msg('write lines.txt'));
          final file = File('${dir.path}${Platform.pathSeparator}lines.txt');
          renderUntil(() => fileHolds(file, (text) => text.contains('intro')));
          expect(file.existsSync(), isTrue, reason: whereIs('lines.txt'));
          expect(file.readAsLinesSync(), ['60 64 67', 'intro']);
          click(msg('clear'));
          click(msg('query'));
          expect(value(count), '0');
          click(msg('read lines.txt'));
          renderUntil(() => value(reads) == '1');
          expect(value(reads), '1', reason: 'the right outlet banged');
          click(msg('query'));
          expect(value(count), '2');
          type(lineBox, 1);
          expect(value(shown), '60 64 67');
        });
      });

      test('seq: record, play back, start -1 on the domain clock', () {
        open('seq');
        final note = at('.l', 360, 570);
        final keys = at('.kslider', 60, 200);
        final played = at('.kslider', 60, 570);
        final (endCount, ends) = probe(inst, '.counter', '', '.i');
        gateway.connect(
          inst,
          fromHandleId: at('.seq', 60, 450),
          outlet: 1,
          toHandleId: endCount,
          inlet: 0,
        );
        // A key press: velocity, then pitch.
        void key(int pitch, int velocity) =>
            gateway.sendList(inst, keys, 0, '$pitch $velocity');
        click(msg('record'));
        render(10);
        key(60, 100);
        render(40);
        key(60, 0);
        key(64, 100);
        render(40);
        key(64, 0);
        click(msg('stop'));
        // The blocks at which each new note reached the list box.
        List<(int, String)> watch(void Function() go, int blocks) {
          final seen = <(int, String)>[];
          var last = value(note);
          go();
          for (var b = 0; b < blocks; b++) {
            render(1);
            final now = value(note);
            if (now != last) seen.add((b, now));
            last = now;
          }
          return seen;
        }

        final asRecorded = watch(() => click(msg('start')), 150);
        expect(asRecorded.map((e) => e.$2), ['60 100', '64 100', '64 0']);
        // 40 blocks apart, as recorded.
        expect(asRecorded[1].$1 - asRecorded[0].$1, inInclusiveRange(38, 42));
        expect(value(ends), '1');
        expect(value(played), isNot(contains('100')), reason: 'all released');
        // Note 3: start -1 on seqclock at 120 BPM, about as recorded.
        final onClock = watch(() => click(msg('start -1')), 200);
        expect(onClock.map((e) => e.$2), ['60 100', '64 100', '64 0']);
        expect(onClock[1].$1 - onClock[0].$1, inInclusiveRange(32, 48));
        // Note 4: at 60 BPM, half speed; a plain start ignores the clock.
        click(msg('60'));
        final slow = watch(() => click(msg('start -1')), 300);
        expect(slow[1].$1 - slow[0].$1, inInclusiveRange(72, 88));
        click(msg('240'));
        final fast = watch(() => click(msg('start -1')), 150);
        expect(fast[1].$1 - fast[0].$1, inInclusiveRange(14, 26));
        click(msg('60'));
        final plain = watch(() => click(msg('start')), 150);
        expect(plain[1].$1 - plain[0].$1, inInclusiveRange(38, 42));
        final doubled = watch(
          () => gateway.sendMessage(inst, at('.seq', 60, 450), 0, 'start 2048'),
          150,
        );
        expect(doubled[1].$1 - doubled[0].$1, inInclusiveRange(18, 22));
        click(msg('120'));
      });

      test('qlist: a timed score to r names, next, tempo', () {
        open('qlist');
        final pitch = at('.i', 60, 540);
        final level = at('.f', 200, 540);
        final wait = at('.i', 60, 400);
        final (endCount, ends) = probe(inst, '.counter', '', '.i');
        gateway.connect(
          inst,
          fromHandleId: at('.qlist', 60, 340),
          outlet: 1,
          toHandleId: endCount,
          inlet: 0,
        );
        // The blocks at which pitch changed, while playback runs to its end.
        List<(int, String, String)> play(String endsAt) {
          final seen = <(int, String, String)>[];
          var last = value(pitch);
          for (var b = 0; b < 1000 && value(ends) != endsAt; b++) {
            render(1);
            final now = value(pitch);
            if (now != last) seen.add((b, now, value(level)));
            last = now;
          }
          return seen;
        }

        click(at('.b', 60, 220));
        final score = play('1');
        expect(score.map((e) => (e.$2, double.parse(e.$3))), [
          ('60', 0.5),
          ('64', 0.5),
          ('67', 0.2),
        ]);
        expect(value(wait), '500');
        // 500 ms apart: 187.5 blocks of 128 at 48 kHz.
        final gap = score[1].$1 - score[0].$1;
        expect(gap, inInclusiveRange(180, 195));
        // Note 2: next steps by hand, without waiting.
        // A word line reaches its r on the next rendered block.
        void step() {
          click(msg('next'));
          render(3);
        }

        click(msg('rewind'));
        step();
        expect((value(pitch), value(wait)), ('60', '500'));
        step();
        expect(value(pitch), '64');
        step();
        expect(value(pitch), '67');
        expect(value(ends), '2', reason: 'next ran past the last line');
        // stop halts playback where it is.
        click(at('.b', 60, 220));
        render(10);
        click(msg('stop'));
        render(400);
        expect(value(pitch), '60');
        // Note 3: tempo 2 halves the waits.
        type(at('.f', 430, 220), 2.0);
        click(at('.b', 60, 220));
        final fast = play('3');
        expect(
          fast[1].$1 - fast[0].$1,
          inInclusiveRange(gap ~/ 2 - 3, gap ~/ 2 + 3),
        );
        // Title note: only r objects in this patch hear it.
        final other = gateway.createInstance();
        others.add(other);
        mount(other);
        final (_, theirs) = probe(other, '.r', 'pitch', '.i');
        click(msg('rewind'));
        click(msg('next'));
        render(3);
        expect(gateway.guiValue(other, theirs), '0');
      });

      test('qlist: every r of a name hears a word line (libYSE 3.2)', () {
        // The title note: a word line reaches every r of its name.
        open('qlist');
        final boxes = [
          for (var i = 0; i < 3; i++) probe(inst, '.r', 'pitch', '.i').$2,
        ];
        click(msg('next'));
        render(3);
        final got = [
          for (final b in [at('.i', 60, 540), ...boxes]) value(b),
        ];
        expect(got, everyElement('60'));
      });

      test('mtr: two tracks recorded, played together and one alone', () {
        open('mtr');
        final in1 = at('.i', 300, 280);
        final in2 = at('.i', 420, 280);
        final out1 = at('.i', 60, 400);
        final out2 = at('.i', 160, 400);
        click(msg('record'));
        render(10);
        type(in1, 1);
        type(in2, 10);
        render(50);
        type(in1, 2);
        render(50);
        type(in1, 3);
        type(in2, 30);
        click(msg('stop'));
        expect(
          (value(out1), value(out2)),
          ('0', '0'),
          reason: 'recording only',
        );
        List<(int, String, String)> watch(int blocks) {
          final seen = <(int, String, String)>[];
          var last = (value(out1), value(out2));
          for (var b = 0; b < blocks; b++) {
            render(1);
            final now = (value(out1), value(out2));
            if (now != last) seen.add((b, now.$1, now.$2));
            last = now;
          }
          return seen;
        }

        click(at('.m', 165, 220));
        final both = watch(150);
        expect(both.map((e) => (e.$2, e.$3)), [
          ('1', '10'),
          ('2', '10'),
          ('3', '30'),
        ]);
        expect(both[1].$1 - both[0].$1, 50, reason: 'the recorded rhythm');
        // Note 2: stop halts both.
        type(out1, 0);
        type(out2, 0);
        click(at('.m', 165, 220));
        render(20);
        click(msg('stop'));
        expect((value(out1), value(out2)), ('1', '10'));
        expect(watch(150), isEmpty, reason: 'stopped');
        // Note 3: play into track 2 plays it alone.
        type(out1, 0);
        type(out2, 0);
        click(at('.m', 420, 220));
        final alone = watch(150);
        expect(alone.map((e) => (e.$2, e.$3)), [('0', '10'), ('0', '30')]);
      });
    },
  );

  test('every dictionary type has a tutorial (#506)', () {
    for (final type in [
      '.dict', '.dict.pack', '.dict.unpack', '.dict.route', //
      '.dict.compare', '.dict.iter', '.dict.slice', '.dict.strip',
      '.dict.join', '.dict.group', '.dict.serialize', '.dict.deserialize',
      '.dict.print',
    ]) {
      expect(index.hasTutorial(type), isTrue, reason: type);
    }
  });

  group('dictionary tutorials (#506) do what their notes say', () {
    late int inst;
    late PatcherGraphSnapshot graph;

    void render(int blocks) {
      for (var i = 0; i < blocks; i++) {
        System.instance
          ..renderOffline(1)
          ..update();
      }
    }

    // Every tutorial is mounted while open (#528).
    void open(String slug) {
      inst = gateway.createInstance();
      gateway.parseJson(inst, jsonEncode(load(slug).payload.dump));
      graph = gateway.enumerate(inst);
      gateway.mountAsSource(inst);
      waitUntil(() => gateway.isSourceReady(inst), step: () => render(1));
      expect(gateway.isSourceReady(inst), isTrue, reason: 'mounted');
      render(20);
    }

    tearDown(() {
      gateway.disposeInstance(inst);
      render(20);
    });

    int at(String type, double x, double y) => graph.objects
        .firstWhere(
          (o) => o.type == type && o.position == Offset(x, y),
          orElse: () => throw StateError('no $type at ($x, $y)'),
        )
        .handleId;
    String value(int id) {
      render(3);
      return gateway.guiValue(inst, id);
    }

    void click(int id) => gateway.sendBang(inst, id, 0);
    void type(int id, num v) => v is int
        ? gateway.sendInt(inst, id, 0, v)
        : gateway.sendFloat(inst, id, 0, v.toDouble());
    // A fresh object wired to a fresh list box.
    (int, int) probe(String t, String args, {int outlet = 0}) {
      final o = gateway.createObject(inst, t, args: args);
      final l = gateway.createObject(inst, '.l');
      gateway.connect(
        inst,
        fromHandleId: o,
        outlet: outlet,
        toHandleId: l,
        inlet: 0,
      );
      return (o, l);
    }

    // What dict.serialize makes of the dictionary [name], right now.
    String json(String name) {
      final (s, l) = probe('.dict.serialize', name);
      click(s);
      return value(l);
    }

    // dict.deserialize parses on a worker thread and lands on a later block:
    // render with real pauses until [done] holds.
    void renderUntil(bool Function() done) {
      waitUntil(
        done,
        step: () => render(2),
        pause: const Duration(milliseconds: 2),
      );
      expect(done(), isTrue, reason: 'the background work finished');
    }

    test('dict: get, set, a miss, size, keys, delete, clear, the reference, '
        'a shared name', () {
      open('dict');
      final data = at('.l', 60, 520);
      final freq = at('.m', 60, 220);
      final chord = at('.m', 170, 220);
      click(freq);
      expect(value(data), 'got 440');
      click(chord);
      expect(value(data), 'got 0 4 7');
      click(at('.m', 280, 220));
      expect(value(data), 'missing');
      // Note 2: the number box sets freq through prepend.
      type(at('.i', 400, 220), 330);
      click(freq);
      expect(value(data), 'got 330');
      // Note 3, and the title note's load order.
      click(at('.m', 200, 340));
      expect(value(data), 'got 3');
      click(at('.m', 310, 340));
      expect(value(data), 'got chord freq gain');
      click(at('.m', 530, 220));
      click(chord);
      expect(value(data), 'missing', reason: 'deleted');
      // Note 4: the reference.
      click(at('.b', 530, 340));
      expect(value(at('.l', 320, 520)), 'dictionary synth');
      // Note 5: the lower dict shares the dictionary.
      click(at('.m', 60, 600));
      expect(value(at('.i', 60, 780)), '330');
      click(at('.m', 420, 340));
      click(at('.m', 200, 340));
      expect(value(data), 'got 0', reason: 'clear removes every entry');
      // Title note: keys nest with ::, and a dictionary saved and loaded again
      // keeps the order it was written in (since libYSE 3.2).
      final top = at('.dict', 60, 400);
      gateway.sendList(inst, top, 0, 'set voice::1::freq 440');
      gateway.sendList(inst, top, 0, 'set amp 1');
      expect(json('synth'), '{"voice":{"1":{"freq":440}},"amp":1}');
      final saved = gateway.dumpJson(inst);
      final copy = gateway.createInstance();
      gateway.parseJson(copy, saved);
      final reloaded = gateway
          .enumerate(copy)
          .objects
          .firstWhere((o) => o.type == '.dict')
          .handleId;
      final keys = gateway.createObject(copy, '.l');
      final got = gateway.createObject(copy, '.prepend', args: 'got');
      gateway
        ..connect(
          copy,
          fromHandleId: reloaded,
          outlet: 0,
          toHandleId: got,
          inlet: 0,
        )
        ..connect(
          copy,
          fromHandleId: got,
          outlet: 0,
          toHandleId: keys,
          inlet: 0,
        )
        ..sendList(copy, reloaded, 0, 'getkeys');
      render(3);
      expect(
        gateway.guiValue(copy, keys),
        'got voice amp',
        reason: 'a reload keeps the order the keys were written in',
      );
      gateway.disposeInstance(copy);
    });

    test('dict.pack and dict.unpack: cold then hot, right to left', () {
      open('dict-pack-unpack');
      final ref = at('.l', 300, 340);
      final both = at('.l', 60, 580);
      type(at('.f', 240, 220), 0.5);
      expect(value(ref), '', reason: 'the right inlet only stores');
      type(at('.i', 60, 220), 440);
      expect(value(ref), 'dictionary voice');
      expect(json('voice'), '{"freq":440,"gain":0.5}');
      expect(value(at('.i', 60, 460)), '440');
      expect(double.parse(value(at('.f', 240, 460))), 0.5);
      expect(value(both), '440 0.5', reason: 'right to left: one list');
      // Note 3.
      type(at('.f', 240, 220), 0.8);
      type(at('.i', 60, 220), 220);
      expect(value(both), '220 0.8');
      // A key that never got a value is written empty and unpacks to nothing.
      final (fresh, freshRef) = probe('.dict.pack', 'blank freq gain');
      final (empty, emptyOut) = probe('.dict.unpack', 'blank gain');
      gateway.connect(
        inst,
        fromHandleId: fresh,
        outlet: 0,
        toHandleId: empty,
        inlet: 0,
      );
      type(fresh, 1);
      expect(value(freshRef), 'dictionary blank');
      expect(json('blank'), '{"freq":1,"gain":""}');
      expect(value(emptyOut), '', reason: 'nothing for an empty value');
    });

    test(
      'dict.route and dict.compare: first key, none, a verdict and paths',
      () {
        open('dict-route-compare');
        final routed = at('.l', 60, 580);
        final button = at('.b', 180, 340);
        final clear = at('.m', 60, 340);
        type(at('.i', 60, 220), 60);
        click(button);
        expect(value(routed), 'note');
        click(clear);
        type(at('.i', 220, 220), 7);
        click(button);
        expect(value(routed), 'cc');
        click(clear);
        click(button);
        expect(value(routed), 'none');
        type(at('.i', 220, 220), 7);
        type(at('.i', 60, 220), 60);
        click(button);
        expect(value(routed), 'note', reason: 'the first key argument wins');
        // Title note: a key matches an entry under it.
        gateway.sendList(inst, at('.dict', 60, 400), 0, 'clear');
        gateway.sendList(inst, at('.dict', 60, 400), 0, 'set cc::1 7');
        click(button);
        expect(value(routed), 'cc');
        // Note 3.
        final equal = at('.i', 380, 460);
        final paths = at('.l', 470, 460);
        final compare = at('.b', 540, 280);
        click(compare);
        expect((value(equal), value(paths)), ('0', 'tempo'));
        type(at('.i', 380, 220), 100);
        gateway.sendList(inst, paths, 0, 'unchanged');
        click(compare);
        expect((value(equal), value(paths)), ('1', 'unchanged'));
        // Title note: values compared as text.
        gateway.sendFloat(inst, at('.prepend', 380, 280), 0, 100);
        click(compare);
        expect(value(equal), '0', reason: '100 and 100. differ');
      },
    );

    test('dict.iter, dict.slice and dict.strip: pairs, a slice, a strip', () {
      open('dict-iter-slice-strip');
      final pairs = at('.l', 60, 460);
      click(at('.b', 60, 220));
      expect(
        value(pairs),
        'name lead voice::1::freq 440 voice::1::gain 0.5 voice::2::freq 220',
      );
      // Note 2.
      click(at('.b', 60, 540));
      expect(value(at('.l', 60, 720)), '{"freq":440,"gain":0.5}');
      expect(
        value(at('.l', 300, 720)),
        '{"name":"lead","voice":{"2":{"freq":220}}}',
      );
      // Note 3: strip edits synth in place and its reference runs iter.
      click(at('.b', 300, 220));
      expect(value(pairs), 'name lead voice::1::freq 440 voice::1::gain 0.5');
      click(at('.b', 60, 540));
      expect(value(at('.l', 300, 720)), '{"name":"lead"}');
      // Title note: the reference runs iter too.
      gateway.sendList(inst, pairs, 0, 'before');
      gateway.sendList(inst, at('.dict.iter', 60, 340), 0, 'dictionary synth');
      expect(value(pairs), startsWith('name lead'));
    });

    test('dict.join and dict.group: an override and groups by value', () {
      open('dict-join-group');
      final out = at('.l', 60, 520);
      click(at('.b', 60, 220));
      expect(value(out), '{"freq":440,"gain":0.8,"wave":"sine","cutoff":1200}');
      type(at('.f', 240, 220), 0.3);
      click(at('.b', 60, 220));
      expect(value(out), '{"freq":440,"gain":0.3,"wave":"sine","cutoff":1200}');
      expect(json('base'), '{"freq":440,"gain":0.5,"wave":"sine"}');
      expect(json('preset'), '{"cutoff":1200,"gain":0.3}');
      // Note 3.
      click(at('.b', 60, 600));
      expect(
        value(at('.l', 60, 780)),
        '{"synth":{"bass":"synth","lead":"synth"},'
        '"drums":{"kick":"drums","snare":"drums"}}',
      );
      // Title note: with a key, records group by the value at that key.
      final notes = gateway.createObject(inst, '.dict', args: 'notes');
      for (final m in [
        'set n1::inst bass', 'set n1::pitch 40', //
        'set n2::inst lead', 'set n3::inst bass',
      ]) {
        gateway.sendList(inst, notes, 0, m);
      }
      click(
        gateway.createObject(inst, '.dict.group', args: 'notes byinst inst'),
      );
      expect(
        json('byinst'),
        '{"bass":{"n1":{"inst":"bass","pitch":40},"n3":{"inst":"bass"}},'
        '"lead":{"n2":{"inst":"lead"}}}',
      );
    });

    test('dict.serialize, dict.deserialize and dict.print: JSON both ways, '
        'the log, a file', () async {
      final lines = <String>[];
      final sub = Log.instance.messages.listen(lines.add);
      addTearDown(sub.cancel);
      open('dict-serialize');
      final bpm = at('.i', 60, 640);
      click(at('.b', 60, 220));
      expect(
        value(at('.l', 60, 400)),
        '{"bpm":120,"chord":[0,4,7],"title":"intro"}',
      );
      renderUntil(() => value(bpm) == '120');
      expect(json('copy'), '{"bpm":120,"chord":[0,4,7],"title":"intro"}');
      // Note 3: the typed JSON replaces copy.
      click(at('.m', 260, 460));
      renderUntil(() => value(bpm) == '90');
      expect(json('copy'), '{"bpm":90,"title":"outro"}');
      // The title note: deserialized keys keep the JSON's order.
      final des = at('.dict.deserialize', 60, 520);
      gateway.sendList(inst, des, 0, '{"title":"x","bpm":60}');
      renderUntil(() => value(bpm) == '60');
      expect(json('copy'), '{"title":"x","bpm":60}');
      await waitUntilAsync(
        () => lines.any((l) => l.contains('"x"')),
        step: () => render(2),
        pause: const Duration(milliseconds: 10),
      );
      final printed = [
        for (final l in lines)
          if (l.contains('copy: ')) l.substring(l.indexOf('copy: ')),
      ];
      expect(printed, containsAllInOrder(['copy: {', 'copy:   "bpm": 90,']));
      expect(printed.last, 'copy: }');
      // The title note: write and read a file.
      final dir = Directory.systemTemp.createTempSync('phi_506_');
      final old = Directory.current;
      pinEngineLogFile();
      Directory.current = dir;
      try {
        gateway.sendList(
          inst,
          at('.dict.serialize', 60, 340),
          0,
          'write song.json',
        );
        final file = File('${dir.path}/song.json');
        renderUntil(() => fileHolds(file, (text) => text.contains('intro')));
        gateway.sendList(inst, des, 0, 'read song.json');
        renderUntil(() => value(bpm) == '120');
      } finally {
        Directory.current = old;
        dir.deleteSync(recursive: true);
      }
    });
  });

  test('every array type has a tutorial (#507)', () {
    final arrays = [
      for (final t in engineTypes)
        if (t == '.array' || t.startsWith('.array.')) t,
    ];
    expect(arrays, hasLength(57));
    for (final type in arrays) {
      expect(index.hasTutorial(type), isTrue, reason: type);
    }
  });

  group('array tutorials (#507) do what their notes say', () {
    late int inst;
    late PatcherGraphSnapshot graph;

    void render(int blocks) {
      for (var i = 0; i < blocks; i++) {
        System.instance
          ..renderOffline(1)
          ..update();
      }
    }

    // Every tutorial is mounted while open (#528).
    void mount() {
      graph = gateway.enumerate(inst);
      gateway.mountAsSource(inst);
      waitUntil(() => gateway.isSourceReady(inst), step: () => render(1));
      expect(gateway.isSourceReady(inst), isTrue, reason: 'mounted');
      render(20);
    }

    void open(String slug) {
      inst = gateway.createInstance();
      gateway.parseJson(inst, jsonEncode(load(slug).payload.dump));
      mount();
    }

    tearDown(() {
      gateway.disposeInstance(inst);
      render(20);
    });

    int at(String type, double x, double y) => graph.objects
        .firstWhere(
          (o) => o.type == type && o.position == Offset(x, y),
          orElse: () => throw StateError('no $type at ($x, $y)'),
        )
        .handleId;
    String value(int id) {
      render(3);
      return gateway.guiValue(inst, id);
    }

    double number(int id) => double.parse(value(id));
    void click(int id) => gateway.sendBang(inst, id, 0);
    void type(int id, num v) => v is int
        ? gateway.sendInt(inst, id, 0, v)
        : gateway.sendFloat(inst, id, 0, v.toDouble());
    void mark(int id) => gateway.sendList(inst, id, 0, 'before');
    // A fresh object wired from [outlet] to a fresh list box.
    (int, int) probe(String t, String args, {int outlet = 0}) {
      final o = gateway.createObject(inst, t, args: args);
      final l = gateway.createObject(inst, '.l');
      gateway.connect(
        inst,
        fromHandleId: o,
        outlet: outlet,
        toHandleId: l,
        inlet: 0,
      );
      return (o, l);
    }

    // A fresh object whose bang outlet [outlet] makes a list box say hit.
    (int, int) bangs(String t, String args, int outlet) {
      final o = gateway.createObject(inst, t, args: args);
      final m = gateway.createObject(inst, '.m', args: 'hit');
      final l = gateway.createObject(inst, '.l');
      gateway
        ..connect(
          inst,
          fromHandleId: o,
          outlet: outlet,
          toHandleId: m,
          inlet: 0,
        )
        ..connect(inst, fromHandleId: m, outlet: 0, toHandleId: l, inlet: 0);
      return (o, l);
    }

    // The array [name] right now, as text.
    String contents(String name) {
      final (s, l) = probe('.array.tostring', name);
      click(s);
      return value(l);
    }

    // A fresh array [name] holding [list].
    void fill(String name, String list) {
      final a = gateway.createObject(inst, '.array', args: name);
      gateway
        ..sendList(inst, a, 0, 'clear')
        ..sendList(inst, a, 0, 'append $list');
    }

    // array.deserialize parses on the engine's background pool and lands on a
    // later block: render with real pauses until [done] holds.
    void renderUntil(bool Function() done) {
      waitUntil(
        done,
        step: () => render(2),
        pause: const Duration(milliseconds: 2),
      );
      expect(done(), isTrue, reason: 'the background work finished');
    }

    test('array: get, size, a miss, append, the reference, at, index, '
        'indexof, indexmap, saved contents', () {
      open('array');
      final data = at('.l', 60, 460);
      final getvalue = at('.m', 60, 220);
      click(getvalue);
      expect(value(data), 'got 60 64 67 72');
      click(at('.m', 170, 220));
      expect(value(data), 'got 4');
      final get = at('.i', 280, 220);
      type(get, 2);
      expect(value(data), 'got 67');
      type(get, 9);
      expect(value(data), 'missing');
      // Note 2.
      type(at('.i', 400, 220), 76);
      click(getvalue);
      expect(value(data), 'got 60 64 67 72 76');
      click(at('.b', 520, 220));
      expect(value(at('.l', 300, 460)), 'array notes');
      expect(value(at('.i', 480, 460)), '5');
      // Note 3, and the title note: nothing wraps, a negative is refused.
      final pos = at('.i', 60, 560);
      final fetched = at('.l', 60, 740);
      type(pos, 1);
      expect(value(fetched), 'at 64');
      mark(fetched);
      click(at('.array.at', 60, 620));
      expect(value(fetched), 'at 64', reason: 'a bang fetches again');
      type(pos, 9);
      expect(value(fetched), 'miss');
      mark(fetched);
      gateway.sendInt(inst, at('.array.at', 60, 620), 0, -1);
      expect(value(fetched), 'before', reason: 'refused, not wrapped');
      // Note 4.
      final find = at('.i', 300, 560);
      final found = at('.l', 300, 740);
      final indexof = at('.i', 540, 680);
      type(find, 67);
      expect(value(found), 'index 2');
      expect(value(indexof), '2');
      type(find, 61);
      expect(value(found), 'none');
      expect(value(indexof), '-1');
      mark(found);
      gateway.sendFloat(inst, at('.array.index', 300, 620), 0, 67);
      expect(value(found), 'none', reason: 'the float 67. is not the int 67');
      // Note 5.
      click(at('.b', 60, 820));
      expect(value(at('.l', 300, 880)), 'array notes');
      click(getvalue);
      expect(value(data), 'got 72 67 64 60');
      // The title note: the contents are saved with the patch.
      final saved = gateway.dumpJson(inst);
      gateway.disposeInstance(inst);
      render(20);
      inst = gateway.createInstance();
      gateway.parseJson(inst, saved);
      mount();
      click(at('.m', 60, 220));
      expect(value(at('.l', 60, 460)), 'got 72 67 64 60');
      // The saved contents load even with another object of the name placed
      // first (since libYSE 3.2; the title note used to warn about it).
      final first = gateway.createInstance();
      gateway.createObject(first, '.array.length', args: 'late');
      final late = gateway.createObject(first, '.array', args: 'late');
      gateway.sendList(first, late, 0, 'append 1 2');
      final unloaded = gateway.dumpJson(first);
      gateway.disposeInstance(first);
      render(20);
      final again = gateway.createInstance();
      gateway.parseJson(again, unloaded);
      final reloaded = gateway
          .enumerate(again)
          .objects
          .firstWhere((o) => o.type == '.array')
          .handleId;
      final size = gateway.createObject(again, '.prepend', args: 'size');
      final out = gateway.createObject(again, '.l');
      gateway
        ..connect(
          again,
          fromHandleId: reloaded,
          outlet: 0,
          toHandleId: size,
          inlet: 0,
        )
        ..connect(
          again,
          fromHandleId: size,
          outlet: 0,
          toHandleId: out,
          inlet: 0,
        )
        ..sendList(again, reloaded, 0, 'getsize');
      render(3);
      expect(
        gateway.guiValue(again, out),
        'size 2',
        reason: 'the contents load though a binder came first',
      );
      gateway.disposeInstance(again);
    });

    test('array.push, pop, shift, unshift, insert, remove, replace, fill', () {
      open('array-edit');
      final now = at('.l', 60, 460);
      final took = at('.l', 420, 400);
      type(at('.i', 60, 220), 66);
      expect(value(now), 'now 60 62 64 66');
      type(at('.i', 240, 220), 58);
      expect(value(now), 'now 58 60 62 64 66');
      // Note 2.
      final pop = at('.b', 420, 220);
      click(pop);
      expect((value(took), value(now)), ('took 66', 'now 58 60 62 64'));
      click(at('.b', 580, 220));
      expect((value(took), value(now)), ('took 58', 'now 60 62 64'));
      // Note 3.
      final insValue = at('.i', 60, 540);
      final insPos = at('.i', 180, 540);
      type(insPos, 1);
      type(insValue, 61);
      expect(value(now), 'now 60 61 62 64');
      type(insPos, 9);
      type(insValue, 5);
      expect(contents('queue'), '60 61 62 64', reason: 'past the end');
      final remove = at('.i', 420, 540);
      type(remove, 0);
      expect((value(took), value(now)), ('took 60', 'now 61 62 64'));
      type(remove, 9);
      expect(value(took), 'miss');
      // Note 4.
      final replace = at('.b', 60, 680);
      final count = at('.i', 60, 800);
      click(replace);
      expect((value(count), value(now)), ('1', 'now 61 62 99'));
      click(replace);
      expect(value(count), '0');
      click(at('.b', 420, 680));
      expect(value(now), 'now 0 0 0 0');
      // Note 2: an empty queue bangs the right outlet.
      for (var i = 0; i < 4; i++) {
        click(pop);
      }
      expect(value(took), 'took 0');
      click(pop);
      expect((value(took), value(now)), ('empty', 'empty'));
    });

    test('array.slice, subarray, split, wrap, concat, flatten, join, group, '
        'thin', () {
      open('array-slice-combine');
      click(at('.b', 60, 300));
      expect(value(at('.l', 60, 480)), 'slice 62 64 65');
      click(at('.b', 260, 300));
      expect(value(at('.l', 260, 480)), 'sub 67 65 64 62');
      click(at('.b', 480, 300));
      expect(value(at('.l', 480, 480)), 'head 60 62 64');
      expect(value(at('.l', 480, 540)), 'tail 65 67 69 71');
      // Right first: one list box on both outlets ends on the head.
      final (split, last) = probe('.array.split', 'scale 3');
      gateway.connect(
        inst,
        fromHandleId: split,
        outlet: 1,
        toHandleId: last,
        inlet: 0,
      );
      click(split);
      expect(value(last), '60 62 64');
      // Note 2.
      final wrap = at('.i', 60, 620);
      final wrapped = at('.i', 60, 740);
      for (final (pos, want) in [(7, '60'), (9, '64'), (-1, '71')]) {
        type(wrap, pos);
        expect(value(wrapped), want, reason: 'wrap $pos');
      }
      click(at('.b', 220, 620));
      expect(value(at('.l', 220, 740)), '60 62 64 65 67 69 71 36 43');
      click(at('.b', 500, 620));
      expect(value(at('.l', 500, 740)), '36 43 c4 e4 g4 36 43');
      // Note 3.
      click(at('.b', 60, 800));
      expect(value(at('.l', 60, 920)), 'c4-e4-g4');
      click(at('.b', 220, 800));
      expect(value(at('.l', 220, 980)), '| 60 60 60 | 64 64 | 67');
      // Note 4.
      click(at('.b', 500, 800));
      expect(value(at('.i', 660, 920)), '3');
      expect(value(at('.l', 500, 980)), '0 0.8 3');
      // The title note: only thin changed its array; an empty result bangs.
      expect(contents('scale'), '60 62 64 65 67 69 71');
      expect(contents('hits'), '60 64 60 67 64 60');
      final (empty, hit) = bangs('.array.slice', 'scale 9', 1);
      click(empty);
      expect(value(hit), 'hit');
    });

    test('array.map, filter, reduce, foreach, every, some, expr, iter, '
        'stream, tuplewise', () {
      open('array-functional');
      final expr = at('.l', 300, 400);
      final classes = at('.l', 420, 460);
      final semis = at('.l', 400, 520);
      final sum = at('.i', 300, 580);
      final every = at('.i', 300, 640);
      final some = at('.i', 300, 700);
      final pairs = at('.l', 340, 760);
      click(at('.b', 60, 220));
      expect(value(expr), '72 76 79');
      expect(contents('chord'), '60 64 67', reason: 'expr changes nothing');
      expect(value(classes), '0 4 7');
      expect(value(semis), '0 4 7');
      expect(value(sum), '191');
      expect(value(every), '1');
      expect(value(some), '0');
      expect(value(pairs), '72 64 55');
      // Note 3.
      click(at('.b', 300, 220));
      expect(contents('chord'), '67 71 74');
      expect(value(expr), '79 83 86');
      expect(value(classes), '7 11 2');
      expect(value(semis), '7 11 14');
      expect(value(sum), '212');
      expect(value(every), '1');
      expect(value(some), '1');
      expect(value(pairs), '79 71 62');
      // Note 4.
      click(at('.b', 560, 220));
      expect(value(at('.l', 560, 400)), '60 72 65');
      expect(contents('mel'), '60 72 65');
      // Note 5.
      final feed = at('.i', 580, 520);
      final missing = at('.i', 740, 640);
      final window = at('.l', 580, 700);
      for (final (v, short) in [(1, '3'), (2, '2'), (3, '1')]) {
        type(feed, v);
        expect(value(missing), short);
        expect(value(window), '', reason: 'no reference before it is full');
      }
      type(feed, 4);
      expect((value(missing), value(window)), ('0', '1 2 3 4'));
      type(feed, 5);
      expect(value(window), '2 3 4 5');
      // The title note: $i2 is the position.
      final (pos, positions) = probe('.array.expr', r'chord $i2 + 0');
      click(pos);
      expect(value(positions), '0 1 2');
    });

    test('array.sort, reverse, rotate, shuffle, scramble, random', () {
      const velOf = {64: 90, 60: 100, 67: 70, 62: 110, 65: 80};
      void expectPaired() {
        final notes = contents('row').split(' ').map(int.parse).toList();
        expect(notes.toSet(), velOf.keys.toSet(), reason: 'a reorder');
        expect(contents('vel'), [for (final n in notes) velOf[n]].join(' '));
      }

      open('array-order-random');
      final row = at('.l', 60, 480);
      final vel = at('.l', 300, 480);
      final order = at('.l', 560, 360);
      // Note 3: seed 5 shuffles the same way every time the tutorial opens.
      click(at('.b', 600, 220));
      final shuffled = value(row);
      final shuffleOrder = value(order);
      expectPaired();
      gateway.disposeInstance(inst);
      render(20);
      open('array-order-random');
      click(at('.b', 600, 220));
      expect((value(row), value(order)), (shuffled, shuffleOrder));
      gateway.disposeInstance(inst);
      render(20);
      open('array-order-random');
      // Note 1.
      click(at('.b', 60, 220));
      expect(value(row), '60 62 64 65 67');
      expect(value(order), '1 3 0 4 2');
      expect(value(vel), '100 110 90 80 70');
      click(at('.m', 120, 220));
      expect(value(row), '67 65 64 62 60');
      expect(value(vel), '70 80 90 110 100');
      // Note 3: scramble sends its order too.
      click(at('.b', 60, 560));
      expectPaired();
      // Note 2.
      click(at('.b', 60, 220));
      click(at('.b', 260, 220));
      expect(value(row), '67 65 64 62 60');
      final rotate = at('.i', 420, 220);
      type(rotate, 1);
      expect(value(row), '60 67 65 64 62');
      type(rotate, -1);
      type(rotate, -1);
      expect(value(row), '65 64 62 60 67');
      expect(value(vel), '100 110 90 80 70', reason: 'no order: vel stays');
      // Note 4.
      final pick = at('.i', 300, 680);
      final before = contents('row');
      for (var i = 0; i < 10; i++) {
        click(at('.b', 300, 560));
        expect(velOf.keys.map((n) => '$n'), contains(value(pick)));
      }
      expect(contents('row'), before, reason: 'random changes nothing');
      final (a, la) = probe('.array.random', 'row 7');
      final (b, lb) = probe('.array.random', 'row 7');
      final pa = gateway.createObject(inst, '.prepend', args: 'x');
      final pb = gateway.createObject(inst, '.prepend', args: 'x');
      gateway
        ..connect(inst, fromHandleId: a, outlet: 0, toHandleId: pa, inlet: 0)
        ..connect(inst, fromHandleId: pa, outlet: 0, toHandleId: la, inlet: 0)
        ..connect(inst, fromHandleId: b, outlet: 0, toHandleId: pb, inlet: 0)
        ..connect(inst, fromHandleId: pb, outlet: 0, toHandleId: lb, inlet: 0);
      for (var i = 0; i < 6; i++) {
        click(a);
        click(b);
        expect(value(la), value(lb), reason: 'a seed repeats the picks');
      }
      // The note: numbers before words, equal elements keep their order.
      fill('mix', 'b 7. a 3 7');
      click(gateway.createObject(inst, '.array.sort', args: 'mix'));
      expect(contents('mix'), '3 7. 7 a b');
    });

    test('array.max, min, mode, mean, median, stddev', () {
      open('array-stats');
      final all = at('.b', 60, 220);
      final mode = at('.i', 380, 460);
      final mean = at('.f', 60, 580);
      click(all);
      expect(value(at('.i', 60, 460)), '127');
      expect(value(at('.i', 220, 460)), '40');
      expect(value(mode), '64');
      expect(number(mean), closeTo(80.83, 0.005));
      expect(number(at('.f', 220, 580)), 77);
      expect(number(at('.f', 380, 580)), closeTo(28.33, 0.005));
      // Note 3.
      final push = at('.i', 200, 220);
      type(push, 127);
      expect(value(mode), '64', reason: 'a tie goes to the first');
      type(push, 127);
      expect(value(mode), '127');
      expect(number(mean), closeTo(92.375, 0.001));
      click(at('.m', 360, 220));
      click(all);
      expect(value(at('.l', 560, 640)), 'empty');
      // The title note: words are skipped, except by mode.
      fill('words', 'a a 3');
      final (max, maxOut) = probe('.array.max', 'words');
      final (top, topOut) = probe('.array.mode', 'words');
      final maxBox = gateway.createObject(inst, '.i');
      gateway.connect(
        inst,
        fromHandleId: max,
        outlet: 0,
        toHandleId: maxBox,
        inlet: 0,
      );
      click(max);
      click(top);
      expect((value(maxBox), value(topOut)), ('3', 'a'));
      expect(value(maxOut), '', reason: 'a bare int');
    });

    test('array.sect, union, unique, sub, compare, change, routepass', () {
      open('array-sets-compare');
      for (final (x, want) in [
        (60.0, '60 64'),
        (240.0, '60 64 67 57'),
        (440.0, '60 62 64'),
        (600.0, '64 60 62'),
      ]) {
        click(at('.b', x, 220));
        expect(value(at('.l', x, 340)), want, reason: 'at $x');
      }
      // Note 2.
      final check = at('.b', 60, 480);
      final equal = at('.i', 60, 680);
      final changed = at('.i', 280, 680);
      final routed = at('.l', 600, 760);
      click(check);
      expect(
        (value(equal), value(changed), value(routed)),
        ('1', '1', 'fifth'),
      );
      click(check);
      expect(value(changed), '0');
      // Note 3.
      type(at('.i', 200, 480), 70);
      expect(contents('chord'), '60 64 67 70');
      expect(
        (value(equal), value(changed), value(routed)),
        ('0', '1', 'seventh'),
      );
      click(at('.m', 380, 480));
      click(check);
      expect(value(routed), 'neither');
      // The title note: spelling and order.
      fill('ints', '60 64');
      fill('back', '64 60');
      fill('floats', '60. 64');
      final (cmp, _) = probe('.array.compare', 'ints back');
      final verdict = gateway.createObject(inst, '.i');
      gateway.connect(
        inst,
        fromHandleId: cmp,
        outlet: 0,
        toHandleId: verdict,
        inlet: 0,
      );
      gateway.sendInt(inst, verdict, 0, 5);
      click(cmp);
      expect(value(verdict), '0', reason: '60 64 is not 64 60');
      final (union, both) = probe('.array.union', 'ints floats');
      click(union);
      expect(value(both), '60 64 60.', reason: '60 and 60. differ');
    });

    test('array.tolist, tostring, tosymbol, deserialize, regexp', () {
      open('array-convert');
      click(at('.b', 60, 220));
      expect(value(at('.l', 60, 400)), 'kick 1 .wav');
      expect(value(at('.l', 260, 400)), 'kick 1 .wav');
      expect(value(at('.l', 480, 400)), 'kick1.wav');
      // tolist keeps 1 a number: array.index finds the int 1.
      final (find, _) = probe('.array.index', 'sample');
      final where = gateway.createObject(inst, '.i');
      gateway.connect(
        inst,
        fromHandleId: find,
        outlet: 0,
        toHandleId: where,
        inlet: 0,
      );
      type(find, 1);
      expect(value(where), '1');
      // Note 2.
      click(at('.b', 60, 480));
      expect(value(at('.i', 60, 660)), '7');
      expect(value(at('.l', 240, 660)), '7');
      // Note 3.
      final shown = at('.l', 440, 660);
      click(at('.m', 440, 480));
      renderUntil(() => value(shown) == '60 62.5 kick');
      expect(contents('loaded'), '60 62.5 kick');
      final (kind, _) = probe('.array.index', 'loaded');
      gateway.connect(
        inst,
        fromHandleId: kind,
        outlet: 0,
        toHandleId: where,
        inlet: 0,
      );
      type(kind, 62.5);
      expect(value(where), '1', reason: 'the float 62.5');
      type(kind, 60);
      expect(value(where), '0', reason: 'the int 60');
      mark(shown);
      click(at('.m', 620, 480));
      for (var i = 0; i < 20; i++) {
        render(2);
        sleep(const Duration(milliseconds: 2));
      }
      expect(value(shown), 'before', reason: 'no reference is sent');
      expect(contents('loaded'), '60 62.5 kick');
      // Note 4.
      click(at('.b', 60, 740));
      expect(value(at('.l', 60, 860)), 'c4 c5');
      click(at('.b', 300, 740));
      expect(value(at('.l', 300, 860)), 'e4 snare');
      final (none, hit) = bangs('.array.regexp', 'names x', 1);
      click(none);
      expect(value(hit), 'hit');
    });
  });

  test('every MIDI input type has a tutorial (#508)', () {
    for (final type in midiInputTypes) {
      expect(engineTypes, contains(type), reason: type);
      expect(index.hasTutorial(type), isTrue, reason: type);
    }
  });

  // These tests play MIDI into the tutorials with MidiIn.inject (#570), on an
  // input port no device holds (see MidiKeyboard), so they run on every
  // machine. Only one with a device on all eight ports skips the keyboard.
  group('MIDI input tutorials (#508) do what their notes say', () {
    late int inst;
    late PatcherGraphSnapshot graph;
    late MidiPortHold hold;
    MidiKeyboard? keys;

    void render(int blocks) {
      for (var i = 0; i < blocks; i++) {
        System.instance
          ..renderOffline(1)
          ..update();
      }
    }

    // The tutorials open real MIDI ports, with or without a keyboard (#645).
    setUpAll(() async {
      hold = await MidiPortHold.take();
      keys = await MidiKeyboard.free();
    });
    tearDownAll(() async {
      await keys?.close();
      await hold.release(step: () => render(1));
    });

    // Every tutorial is mounted while open (#528), and a MIDI input object
    // only drains its port in a mounted patch's audio blocks. The tutorials
    // listen on port 0, which a device may hold; the copy opened here
    // listens on the keyboard's port instead.
    void open(String slug) {
      final dump = load(slug).payload.dump;
      final port = keys?.port ?? 0;
      for (final o in dump.values.cast<Map<String, Object?>>()) {
        if (!midiInputTypes.contains(o['type'])) continue;
        if (o['type'] == '.midiparse') continue;
        final args = (o['parms']! as String).split(' ');
        o['parms'] = ['$port', ...args.skip(1)].join(' ');
      }
      inst = gateway.createInstance();
      gateway.parseJson(inst, jsonEncode(dump));
      graph = gateway.enumerate(inst);
      gateway.mountAsSource(inst);
      waitUntil(() => gateway.isSourceReady(inst), step: () => render(1));
      expect(gateway.isSourceReady(inst), isTrue, reason: 'mounted');
      render(20);
    }

    tearDown(() {
      gateway.disposeInstance(inst);
      render(20);
    });

    int at(String type, double x, double y) => graph.objects
        .firstWhere(
          (o) => o.type == type && o.position == Offset(x, y),
          orElse: () => throw StateError('no $type at ($x, $y)'),
        )
        .handleId;
    int msg(String text) => graph.objects
        .singleWhere((o) => o.type == '.m' && o.args == text)
        .handleId;
    String value(int id) {
      render(3);
      return gateway.guiValue(inst, id);
    }

    void click(int id) => gateway.sendBang(inst, id, 0);

    // The loudest master peak over [blocks] blocks.
    double loudness([int blocks = 60]) {
      var peak = 0.0;
      for (var i = 0; i < blocks; i++) {
        System.instance
          ..renderOffline(1)
          ..update();
        final p = Channel.master.peakLinearPost();
        if (p > peak) peak = p;
      }
      return peak;
    }

    // Whether this machine can play MIDI into a patch; marks the test
    // skipped when it cannot.
    bool keyboard() {
      if (keys != null) return true;
      markTestSkipped('every MIDI input port is a device on this machine');
      return false;
    }

    // Plays [bytes] into the patch, then renders with real pauses until the
    // box [id] shows [expected]: the objects drain a message on the next
    // block, but what it triggers may land in wall-clock time (a preset
    // recall runs on the engine's timer thread).
    void play(List<int> bytes, int id, String expected) {
      keys!.send(bytes);
      waitUntil(
        () => gateway.guiValue(inst, id) == expected,
        step: () => render(1),
      );
      expect(gateway.guiValue(inst, id), expected, reason: '$bytes');
    }

    test('midiin-midiparse: bytes by hand, running status', () {
      open('midiin-midiparse');
      final note = at('.l', 60, 510);
      final channel = at('.i', 360, 580);
      // Note 2.
      for (final m in ['144', '60', '100']) {
        click(msg(m));
      }
      expect(value(note), '60 100');
      expect(value(channel), '1');
      // Note 3.
      click(msg('60'));
      click(msg('0'));
      expect(value(note), '60 0', reason: 'running status: a release');
    });

    test('midiin-midiparse: a port, raw and parsed', () {
      if (!keyboard()) return;
      open('midiin-midiparse');
      final byte = at('.i', 60, 290);
      final framed = at('.l', 300, 290);
      final note = at('.l', 60, 510);
      // Note 1.
      play([144, 60, 100], framed, '144 60 100');
      expect(value(byte), '100', reason: 'the last byte');
      expect(value(note), '60 100');
      play([128, 60, 40], framed, '128 60 40');
      expect(value(note), '60 0', reason: 'a note-off reports velocity 0');
      play([144, 62, 0], framed, '144 62 0');
      expect(value(note), '62 0');
      // Note 4: every outlet.
      play([176, 1, 64], at('.l', 320, 510), '1 64');
      play([192, 4], at('.i', 60, 580), '5');
      play([208, 90], at('.i', 160, 580), '90');
      play([224, 0, 80], at('.i', 260, 580), '80');
      play([161, 60, 70], at('.l', 190, 510), '60 70');
      expect(value(at('.i', 360, 580)), '2');
      final raw = at('.l', 460, 580);
      play([240, 67, 16, 1, 2, 247], raw, '240 67 16 1 2 247');
      expect(value(framed), '240 67 16 1 2 247');
      play([248], raw, '248');
    });

    test('notein: a saw from the keyboard, channel 10, release velocity', () {
      if (!keyboard()) return;
      open('notein');
      final pitch = at('.i', 60, 310);
      final velocity = at('.i', 160, 310);
      final channel = at('.i', 260, 310);
      final release = at('.i', 260, 750);
      expect(loudness(), 0, reason: 'silent until a key is played');
      // Note 1.
      play([144, 60, 100], pitch, '60');
      expect((value(velocity), value(channel)), ('100', '1'));
      expect(loudness(), greaterThan(0.05), reason: 'the saw sounds');
      play([128, 60, 33], velocity, '0');
      loudness(20);
      expect(loudness(), lessThan(1e-3), reason: 'the release silences it');
      // Note 3.
      expect(value(release), '33');
      expect(value(at('.i', 160, 750)), '0');
      play([144, 62, 90], at('.i', 60, 750), '62');
      expect(value(release), '0', reason: 'a note-on has none');
      play([144, 62, 0], velocity, '0');
      expect(value(release), '0', reason: 'nor a note-on with velocity 0');
      // Note 2.
      final drum = at('.i', 380, 310);
      final drumChannel = at('.i', 480, 310);
      play([153, 36, 90], drum, '36');
      expect(value(drumChannel), '10');
      expect(value(channel), '10', reason: 'notein 0 hears every channel');
      play([145, 64, 90], pitch, '64');
      expect(value(drum), '36', reason: 'channel 2 passes notein 0 10 by');
      play([129, 64, 0], velocity, '0');
    });

    test('ctlin: every controller, two filters into scale, 14 bits', () {
      if (!keyboard()) return;
      open('ctlin');
      final v = at('.i', 60, 310);
      final cutoff = at('.f', 60, 510);
      final level = at('.f', 240, 510);
      final fine = at('.i', 60, 770);
      // Note 1.
      play([177, 74, 20], v, '20');
      expect(value(at('.i', 160, 310)), '74');
      expect(value(at('.i', 260, 310)), '2');
      // Note 2.
      play([176, 1, 64], v, '64');
      expect(double.parse(value(cutoff)), closeTo(200 + 64 / 127 * 3800, 0.01));
      expect(loudness(), 0, reason: 'silent until the volume moves');
      play([176, 7, 127], v, '127');
      expect(double.parse(value(level)), closeTo(0.2, 1e-6));
      expect(loudness(), greaterThan(0.05));
      play([176, 74, 10], v, '10');
      expect(
        double.parse(value(cutoff)),
        closeTo(200 + 64 / 127 * 3800, 0.01),
        reason: 'ctlin 0 0 1 hears controller 1 only',
      );
      // Note 3.
      expect(value(fine), '8192', reason: 'coarse 64 alone');
      play([176, 33, 100], fine, '8292');
      play([176, 7, 0], v, '0');
      expect(value(fine), '8292', reason: 'controller 7 is not its pair');
      loudness(20);
      expect(loudness(), lessThan(1e-3));
    });

    test('bendin-touchin: 7 and 14 bits, two bytes, pressure', () {
      if (!keyboard()) return;
      open('bendin-touchin');
      final bend = at('.i', 60, 290);
      final wide = at('.i', 300, 290);
      final semitones = at('.f', 300, 410);
      final msb = at('.i', 60, 430);
      final lsb = at('.i', 160, 430);
      // Notes 1 and 2.
      play([225, 0, 64], wide, '8192');
      expect((value(bend), value(at('.i', 160, 290))), ('64', '2'));
      expect(value(at('.i', 400, 290)), '2');
      expect(double.parse(value(semitones)), 0);
      expect((value(msb), value(lsb)), ('64', '0'));
      play([224, 127, 127], wide, '16383');
      expect(value(bend), '127');
      expect(double.parse(value(semitones)), closeTo(2, 0.001));
      expect((value(msb), value(lsb)), ('127', '127'));
      play([224, 5, 32], wide, '4101');
      expect((value(bend), value(msb), value(lsb)), ('32', '32', '5'));
      // Note 3.
      play([209, 77], at('.i', 60, 570), '77');
      expect(value(at('.i', 160, 570)), '2');
      play([160, 60, 55], at('.i', 400, 570), '55');
      expect(value(at('.i', 300, 570)), '60');
      expect(value(at('.i', 500, 570)), '1');
    });

    test('pgmin-rtin-sysexin: presets, SysEx, clock', () {
      if (!keyboard()) return;
      open('pgmin-rtin-sysexin');
      final program = at('.i', 60, 290);
      final tempo = at('.i', 160, 470);
      final cutoff = at('.i', 260, 470);
      final recalled = at('.i', 60, 470);
      // Note 1.
      play([192, 1], recalled, '1');
      expect((value(tempo), value(cutoff)), ('120', '1600'));
      expect(value(program), '2');
      expect(value(at('.i', 160, 290)), '1');
      play([193, 3], recalled, '3');
      expect((value(tempo), value(cutoff)), ('174', '6400'));
      expect(value(at('.i', 160, 290)), '2');
      play([192, 4], program, '5');
      // A recall is handed to the engine's timer thread: give one time to
      // land, measured in wall-clock time.
      for (var i = 0; i < 100; i++) {
        render(1);
        sleep(const Duration(milliseconds: 1));
      }
      expect((value(tempo), value(cutoff)), ('174', '6400'));
      expect(value(recalled), '3', reason: 'slot 4 does not exist');
      play([192, 0], recalled, '0');
      expect((value(tempo), value(cutoff)), ('90', '800'));
      // Note 2.
      final dump = at('.l', 360, 470);
      play([240, 67, 16, 1, 2, 247], dump, '240 67 16 1 2 247');
      play([240, 125, 1, 247], dump, '240 125 1 247');
      // Note 3.
      final status = at('.i', 60, 620);
      final running = at('.t', 390, 740);
      final ticks = at('.i', 160, 740);
      final beats = at('.i', 160, 860);
      play([250], status, '250');
      expect(value(running), 'on');
      for (var i = 0; i < 47; i++) {
        keys!.send([248]);
      }
      play([248], ticks, '48');
      expect(value(beats), '2');
      play([252], status, '252');
      expect(value(running), 'off');
      // Note 4.
      play([251], status, '251');
      expect(value(running), 'off');
      play([248], ticks, '49');
      play([250], status, '250');
      play([248], ticks, '1');
    });

    test('rpnin-nrpnin: coarse and fine, parameter numbers', () {
      if (!keyboard()) return;
      open('rpnin-nrpnin');
      final rv = at('.i', 60, 270);
      final coarse = at('.i', 60, 390);
      final fine = at('.i', 160, 390);
      // Notes 1 and 2.
      keys!
        ..send([176, 101, 0])
        ..send([176, 100, 0]);
      play([176, 6, 12], rv, '1536');
      expect((value(coarse), value(fine)), ('12', '0'));
      expect(value(at('.i', 160, 270)), '0');
      expect(value(at('.i', 260, 270)), '1');
      play([176, 38, 50], rv, '1586');
      expect((value(coarse), value(fine)), ('12', '50'));
      // Note 3.
      final nv = at('.i', 60, 530);
      keys!
        ..send([177, 99, 1])
        ..send([177, 98, 8]);
      play([177, 6, 64], nv, '8192');
      expect(value(at('.i', 160, 530)), '136');
      expect(value(at('.i', 260, 530)), '2');
      expect(value(rv), '1586', reason: 'an NRPN is not an RPN');
    });

    test('midiinfo: inputs, outputs, refresh', () {
      open('midiinfo');
      final count = at('.i', 300, 370);
      final last = at('.l', 60, 430);
      final system = System.instance;
      String lastOf(int n, String Function(int) name) {
        final full = '${n - 1} ${name(n - 1)}';
        return full.length > 66 ? full.substring(0, 66) : full;
      }

      // Note 1.
      click(at('.b', 60, 230));
      final inputs = system.midiInDeviceCount;
      expect(value(count), '$inputs');
      if (inputs > 0) {
        expect(value(last), lastOf(inputs, system.midiInDeviceName));
      }
      // Note 2.
      click(msg('output'));
      expect(value(count), '$inputs', reason: 'output only switches');
      click(at('.b', 60, 230));
      final outputs = system.midiOutDeviceCount;
      expect(value(count), '$outputs');
      if (outputs > 0) {
        expect(value(last), lastOf(outputs, system.midiOutDeviceName));
      }
      click(msg('input'));
      click(at('.b', 60, 230));
      expect(value(count), '$inputs');
      // Note 3.
      gateway.sendList(inst, last, 0, 'before');
      click(msg('refresh'));
      waitUntil(
        () => gateway.guiValue(inst, last) != 'before',
        step: () => render(1),
      );
      if (inputs > 0) {
        expect(value(last), lastOf(inputs, system.midiInDeviceName));
      }
    });
  });

  test('every MIDI output type has a tutorial (#509)', () {
    for (final type in midiOutputTypes) {
      expect(engineTypes, contains(type), reason: type);
      expect(index.hasTutorial(type), isTrue, reason: type);
    }
  });

  // The MIDI output tutorials send through a .midiout on port 0 and watch what
  // comes back on input port 0 with .xmidiin. Here both are pointed at the
  // loopback (see MidiLoopback), and a MidiCapture on its input reads every
  // byte the tutorial put on the wire. On a machine without one (Windows, CI
  // runners) only what the patch shows without a port is checked.
  group('MIDI output tutorials (#509) do what their notes say', () {
    late int inst;
    late PatcherGraphSnapshot graph;
    late MidiPortHold hold;
    MidiLoopback? loop;
    MidiCapture? wire;

    void render(int blocks) {
      for (var i = 0; i < blocks; i++) {
        System.instance
          ..renderOffline(1)
          ..update();
      }
    }

    // The tutorials open real MIDI ports, with or without a loopback (#645).
    setUpAll(() async {
      hold = await MidiPortHold.take();
      loop = await MidiLoopback.open();
      wire = loop?.capture();
    });
    tearDownAll(() async {
      await wire?.close();
      await loop?.close();
      await hold.release(step: () => render(1));
    });

    // Renders with real pauses: a .midiout opens its port on a background
    // thread, a message reaches the wire from the sender thread, and what
    // comes back is posted to this isolate's event loop.
    Future<void> pause([int ms = 20]) async {
      for (var i = 0; i < ms; i++) {
        render(1);
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
    }

    // Opens [slug] mounted, its .midiout and .xmidiin on the loopback, and
    // waits for the port its loadbang asked for.
    Future<void> open(String slug) async {
      final dump = load(slug).payload.dump;
      for (final o in dump.values.cast<Map<String, Object?>>()) {
        if (o['type'] == '.midiout') o['parms'] = '${loop?.outputPort ?? 0}';
        if (o['type'] == '.xmidiin') o['parms'] = '${loop?.inputPort ?? 0}';
      }
      inst = gateway.createInstance();
      gateway.parseJson(inst, jsonEncode(dump));
      graph = gateway.enumerate(inst);
      gateway.mountAsSource(inst);
      waitUntil(() => gateway.isSourceReady(inst), step: () => render(1));
      expect(gateway.isSourceReady(inst), isTrue, reason: 'mounted');
      await pause(100);
      expect(wire?.messages ?? [], isEmpty, reason: 'allnotesoff is lost');
    }

    tearDown(() async {
      gateway.disposeInstance(inst);
      await pause();
      wire?.clear();
    });

    int at(String type, double x, double y) => graph.objects
        .firstWhere(
          (o) => o.type == type && o.position == Offset(x, y),
          orElse: () => throw StateError('no $type at ($x, $y)'),
        )
        .handleId;
    String value(int id) {
      render(3);
      return gateway.guiValue(inst, id);
    }

    void click(String type, double x, double y) =>
        gateway.sendBang(inst, at(type, x, y), 0);
    void m(double x, double y) => click('.m', x, y);

    // Waits for [expected] on the wire, checks it arrived exactly, and that
    // the tutorial's own monitor (.xmidiin into the list box at [box]) shows
    // the last message. Nothing is checked without a loopback.
    Future<void> sent(
      List<List<int>> expected, {
      int? box,
      bool ordered = true,
    }) async {
      final w = wire;
      if (w == null) return;
      await waitUntilAsync(
        () => w.messages.length >= expected.length,
        step: () => render(1),
      );
      await pause(5);
      expect(w.messages, ordered ? expected : unorderedEquals(expected));
      if (box != null) expect(value(box), expected.last.join(' '));
      w.clear();
    }

    test('noteon-noteoff: notes, a velocity of 0, channel 10, release '
        'velocity', () async {
      await open('noteon-noteoff');
      final back = at('.l', 60, 960);
      // Note 1.
      m(60, 230);
      expect(value(at('.i', 60, 290)), '100');
      m(60, 350);
      await sent([
        [144, 60, 100],
      ], box: back);
      m(170, 350);
      await sent([
        [144, 64, 100],
      ]);
      m(170, 230);
      m(60, 350);
      m(170, 350);
      await sent([
        [144, 60, 0],
        [144, 64, 0],
      ], box: back);
      // Note 2.
      m(60, 230);
      m(60, 490);
      await sent([
        [153, 36, 100],
      ], box: back);
      m(280, 490);
      m(390, 490);
      await sent([
        [128, 60, 40],
      ], box: back);
      // Note 3.
      m(60, 630);
      m(390, 630);
      await sent([
        [144, 67, 90],
      ]);
      m(170, 630);
      m(390, 630);
      await sent([
        [128, 67, 64],
      ]);
      m(280, 630);
      m(390, 630);
      await sent([
        [128, 67, 20],
      ], box: back);
      // Note 4: the box loadbang fed sends again by hand.
      m(300, 810);
      await sent([
        for (var ch = 0; ch < 16; ch++) [176 + ch, 123, 0],
      ]);
    });

    test('controlchange: a dial at 7 bits, the pedal, 14 bits in two '
        'messages', () async {
      await open('controlchange');
      final back = at('.l', 60, 970);
      // Note 1.
      m(170, 230);
      expect(value(at('.i', 60, 370)), '64');
      await sent([
        [176, 1, 64],
      ], box: back);
      m(280, 230);
      m(60, 230);
      await sent([
        [176, 1, 127],
        [176, 1, 0],
      ]);
      // Note 2.
      m(390, 370);
      m(500, 370);
      await sent([
        [176, 64, 127],
        [176, 64, 0],
      ], box: back);
      // Note 3.
      m(170, 510);
      expect(value(at('.i', 60, 650)), '8192');
      await sent([
        [176, 1, 64],
        [176, 33, 0],
      ], box: back);
      m(280, 510);
      await sent([
        [176, 1, 127],
        [176, 33, 127],
      ]);
    });

    test('programchange-pressure: two-byte messages, a key pressure', () async {
      await open('programchange-pressure');
      final back = at('.l', 60, 850);
      // Note 1.
      m(170, 250);
      await sent([
        [192, 5],
      ], box: back);
      m(60, 250);
      m(280, 250);
      await sent([
        [192, 0],
        [192, 40],
      ]);
      // Note 2.
      m(60, 390);
      m(170, 390);
      m(280, 390);
      await sent([
        [208, 30],
        [208, 90],
        [208, 0],
      ], box: back);
      // Note 3.
      m(60, 530);
      m(280, 530);
      await sent([
        [160, 60, 70],
      ], box: back);
      m(170, 530);
      m(280, 530);
      await sent([
        [160, 60, 0],
      ]);
    });

    test('bendout: 7 bits as the coarse byte, 14 from a dial, two '
        'bytes', () async {
      await open('bendout');
      final back = at('.l', 60, 990);
      // Note 1.
      m(280, 250);
      await sent([
        [224, 0, 127],
      ], box: back);
      m(60, 250);
      m(170, 250);
      await sent([
        [224, 0, 0],
        [224, 0, 64],
      ]);
      // Note 2.
      m(170, 390);
      expect(value(at('.i', 60, 530)), '8192');
      await sent([
        [224, 0, 64],
      ]);
      m(280, 390);
      m(60, 390);
      await sent([
        [224, 127, 127],
        [224, 0, 0],
      ]);
      // Note 3.
      m(60, 670);
      m(170, 670);
      await sent([
        [224, 100, 64],
      ], box: back);
    });

    test('rpnout-nrpnout: the bend range, the null parameter, an '
        'NRPN', () async {
      final lines = <String>[];
      final sub = Log.instance.messages.listen(lines.add);
      addTearDown(sub.cancel);
      await open('rpnout-nrpnout');
      final back = at('.l', 60, 790);
      // Note 1.
      m(60, 230);
      m(170, 230);
      final range = [
        [176, 101, 0],
        [176, 100, 0],
        [176, 6, 12],
        [176, 38, 0],
      ];
      await sent(range, box: back);
      if (wire != null) {
        // print back writes all four to the log, which reaches this isolate
        // through its event loop.
        bool logged(List<int> b) =>
            lines.any((l) => l.endsWith('back: ${b.join(' ')}'));
        await waitUntilAsync(() => range.every(logged), step: () => render(1));
        for (final b in range) {
          expect(lines, contains(endsWith('back: ${b.join(' ')}')));
        }
      }
      m(280, 230);
      await sent([
        [176, 101, 0],
        [176, 100, 0],
        [176, 6, 2],
        [176, 38, 0],
      ]);
      // Note 2.
      m(390, 230);
      m(280, 230);
      await sent([
        [176, 101, 127],
        [176, 100, 127],
        [176, 6, 2],
        [176, 38, 0],
      ]);
      // Note 3.
      m(60, 450);
      m(170, 450);
      await sent([
        [177, 99, 1],
        [177, 98, 8],
        [177, 6, 64],
        [177, 38, 0],
      ], box: back);
    });

    test('midiout-midiformat-sxformat: byte lists, readable messages, '
        'SysEx', () async {
      await open('midiout-midiformat-sxformat');
      final back = at('.l', 60, 1090);
      final raw = at('.l', 300, 290);
      final formatted = at('.l', 300, 490);
      final sysex = at('.l', 60, 830);
      // Note 1.
      m(60, 230);
      expect(value(raw), '144 60 100');
      m(170, 230);
      expect(value(raw), '128 60 100');
      await sent([
        [144, 60, 100],
        [128, 60, 100],
      ], box: back);
      // The title: a single number is not sent, a list is.
      final out = at('.midiout', 60, 950);
      gateway.sendInt(inst, out, 0, 248);
      gateway.sendList(inst, out, 0, '144 61 1');
      await sent([
        [144, 61, 1],
      ]);
      // Note 2.
      m(60, 370);
      expect(value(formatted), '144 60 100');
      m(170, 370);
      expect(value(formatted), '144 62 0');
      m(280, 370);
      expect(value(formatted), '176 64 0');
      m(390, 370);
      expect(value(formatted), '192 5');
      m(500, 370);
      expect(value(formatted), '192 5', reason: 'the channel only stores');
      m(60, 370);
      expect(value(formatted), '145 60 100');
      await sent([
        [144, 60, 100],
        [144, 62, 0],
        [176, 64, 0],
        [192, 5],
        [145, 60, 100],
      ], box: back);
      // Note 3: a list on the left inlet fills both and sends; a number on
      // the right inlet only fills $i2, and the left one sends.
      m(60, 570);
      expect(value(sysex), '240 125 1 64 247', reason: 'a list fills both');
      final sx = at('.sxformat', 60, 630);
      gateway.sendInt(inst, sx, 1, 4);
      expect(value(sysex), '240 125 1 64 247', reason: 'the right only fills');
      gateway.sendInt(inst, sx, 0, 3);
      expect(value(sysex), '240 125 3 4 247');
      // Note 4.
      m(170, 570);
      expect(value(sysex), '240 125 7 247');
      m(60, 710);
      expect(value(sysex), '240 125 16 32 80 247');
      await sent([
        [240, 125, 1, 64, 247],
        [240, 125, 3, 4, 247],
        [240, 125, 7, 247],
        [240, 125, 16, 32, 80, 247],
      ], box: back);
    });

    test('midiflush-flush: pairs released, clear, messages released per '
        'channel', () async {
      await open('midiflush-flush');
      final back = at('.l', 60, 990);
      final pitch = at('.i', 60, 470);
      final velocity = at('.i', 160, 470);
      // Note 1.
      m(60, 230);
      m(60, 290);
      m(170, 290);
      m(280, 290);
      m(170, 230);
      m(170, 290);
      expect((value(pitch), value(velocity)), ('64', '0'));
      await sent([
        [144, 60, 100],
        [144, 64, 100],
        [144, 67, 100],
        [144, 64, 0],
      ]);
      click('.b', 60, 350);
      expect((value(pitch), value(velocity)), ('67', '0'));
      await sent([
        [144, 60, 0],
        [144, 67, 0],
      ], box: back);
      // Note 2.
      m(60, 230);
      m(60, 290);
      m(170, 350);
      click('.b', 60, 350);
      expect((value(pitch), value(velocity)), ('60', '100'));
      await sent([
        [144, 60, 100],
      ], box: back);
      // Note 3.
      m(60, 610);
      m(170, 610);
      click('.b', 300, 670);
      await sent([
        [144, 72, 100],
        [145, 48, 100],
        [128, 72, 0],
        [129, 48, 0],
      ], box: back);
      click('.b', 300, 670);
      await sent([]);
      // The title: closing the patch releases what is still sounding, flush
      // with a velocity of 0 through noteon, midiflush with a note-off.
      m(60, 230);
      m(60, 290);
      m(60, 610);
      await sent([
        [144, 60, 100],
        [144, 72, 100],
      ]);
      gateway.disposeInstance(inst);
      inst = gateway.createInstance();
      await sent([
        [144, 60, 0],
        [128, 72, 0],
      ], ordered: false);
    });
  });

  test('every MIDI processing type has a tutorial (#510)', () {
    for (final type in [
      '.makenote', '.stripnote', '.poly', '.sustain', '.borax', '.offer', //
      '.mpeconfig', '.mpeparse', '.mpeformat',
    ]) {
      expect(engineTypes, contains(type), reason: type);
      expect(index.hasTutorial(type), isTrue, reason: type);
    }
    expect(index.tutorialFor('.mpeconfig'), index.tutorialFor('.mpeparse'));
    expect(index.tutorialFor('.mpeconfig'), index.tutorialFor('.mpeformat'));
  });

  // The MIDI processing objects work on numbers, without a port. Their
  // tutorials play notes from message boxes and keyboards on a saw on master;
  // the MPE tutorial alone sends through a .midiout and reads input port 0,
  // which this copy points at the loopback (see MidiLoopback).
  group('MIDI processing tutorials (#510) do what their notes say', () {
    late int inst;
    late PatcherGraphSnapshot graph;
    late MidiPortHold hold;
    MidiLoopback? loop;
    MidiCapture? wire;

    // The MPE tutorial opens real MIDI ports, with or without a loopback
    // (#645).
    setUpAll(() async {
      hold = await MidiPortHold.take();
      loop = await MidiLoopback.open();
      wire = loop?.capture();
    });
    tearDownAll(() async {
      await wire?.close();
      await loop?.close();
      await hold.release(step: () => System.instance.renderOffline(1));
    });

    // One block is 128 frames at 48 kHz: about 2.67 ms of audio.
    const blockMs = 128 / 48;

    // Renders [blocks] blocks and returns the loudest master peak among them.
    double loudness([int blocks = 60]) {
      var peak = 0.0;
      for (var i = 0; i < blocks; i++) {
        System.instance
          ..renderOffline(1)
          ..update();
        final p = Channel.master.peakLinearPost();
        if (p > peak) peak = p;
      }
      return peak;
    }

    // [ms] milliseconds of audio time, which makenote's durations count.
    void audio(double ms) => loudness((ms / blockMs).ceil());

    // Renders with real pauses: a .midiout opens its port on a background
    // thread, and a message reaches the wire, and the patch, in wall-clock
    // time.
    Future<void> pause([int ms = 20]) async {
      for (var i = 0; i < ms; i++) {
        loudness(1);
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
    }

    // Every tutorial is mounted while open (#528); so is this copy. A
    // .midiout and .midiin go to the loopback.
    void open(String slug) {
      final dump = load(slug).payload.dump;
      for (final o in dump.values.cast<Map<String, Object?>>()) {
        if (o['type'] == '.midiout') o['parms'] = '${loop?.outputPort ?? 0}';
        if (o['type'] == '.midiin') o['parms'] = '${loop?.inputPort ?? 0}';
      }
      inst = gateway.createInstance();
      gateway.parseJson(inst, jsonEncode(dump));
      graph = gateway.enumerate(inst);
      gateway.mountAsSource(inst);
      waitUntil(() => gateway.isSourceReady(inst), step: () => loudness(1));
      expect(gateway.isSourceReady(inst), isTrue, reason: '$slug mounted');
      loudness(20);
    }

    tearDown(() async {
      gateway.disposeInstance(inst);
      await pause();
      wire?.clear();
    });

    int at(String type, double x, double y) => graph.objects
        .firstWhere(
          (o) => o.type == type && o.position == Offset(x, y),
          orElse: () => throw StateError('no $type at ($x, $y)'),
        )
        .handleId;
    // A message box by its text: each tutorial's are unique.
    int msg(String text) => graph.objects
        .singleWhere((o) => o.type == '.m' && o.args == text)
        .handleId;
    void click(int id) => gateway.sendBang(inst, id, 0);
    void m(String text) => click(msg(text));
    String value(int id) => gateway.guiValue(inst, id);
    // A key of the keyboard [keys] pressed at [velocity], or let go at 0, the
    // way the canvas plays it.
    void key(int keys, int pitch, int velocity) =>
        gateway.setGuiValueAt(inst, keys, pitch, '$velocity');

    // Silence on master: a saw at velocity 1 is still louder than this.
    const silent = 1e-4;

    test('makenote: a metro line, durations, velocities, stop and '
        'clear', () {
      open('makenote');
      final pitch = at('.i', 60, 680);
      final velocity = at('.i', 170, 680);
      final toggle = at('.t', 60, 250);
      expect(loudness(), lessThan(silent), reason: 'quiet until played');
      // Note 1: the metro bangs at once; counter 1 -> 1 * 2 + 60.
      gateway.sendInt(inst, toggle, 0, 1);
      gateway.sendInt(inst, toggle, 0, 0);
      expect((value(pitch), value(velocity)), ('62', '100'));
      expect(loudness(10), greaterThan(0.01), reason: 'a saw on master');
      audio(150);
      expect(value(velocity), '100', reason: 'still sounding at 150 ms');
      audio(70);
      expect((value(pitch), value(velocity)), ('62', '0'), reason: '200 ms');
      expect(loudness(), lessThan(silent), reason: 'the release stops it');
      // Note 2: the right inlets set the notes that follow, and send nothing.
      m('50');
      m('40');
      expect((value(pitch), value(velocity)), ('62', '0'));
      m('67');
      expect((value(pitch), value(velocity)), ('67', '40'));
      audio(35);
      expect(value(velocity), '40');
      audio(25);
      expect(value(velocity), '0', reason: 'released after 50 ms');
      m('110');
      m('200');
      m('67');
      expect(value(velocity), '110');
      audio(220);
      expect(value(velocity), '0');
      // Note 3: two seconds, cut short by stop; clear forgets the release.
      m('2000');
      m('67');
      audio(1000);
      expect(value(velocity), '110', reason: 'two seconds long');
      m('stop');
      expect((value(pitch), value(velocity)), ('67', '0'), reason: 'stop');
      expect(loudness(), lessThan(silent));
      m('67');
      m('clear');
      audio(2200);
      expect(value(velocity), '110', reason: 'clear forgot the release');
      expect(loudness(), greaterThan(0.01), reason: 'the saw keeps sounding');
      m('50');
      m('67');
      audio(70);
      expect(value(velocity), '0', reason: "another note's release");
      expect(loudness(), lessThan(silent));
    });

    test('stripnote: two messages per key, one note-on, a list', () {
      open('stripnote');
      final keys = at('.kslider', 60, 250);
      final every = at('.i', 60, 550);
      final ons = at('.i', 200, 550);
      // Note 1.
      key(keys, 60, 100);
      expect((value(every), value(ons)), ('1', '1'));
      expect(loudness(10), greaterThan(0.01), reason: 'a saw on master');
      key(keys, 60, 0);
      expect((value(every), value(ons)), ('2', '1'), reason: 'one per key');
      // Note 2: the release never reaches the saw.
      expect(loudness(), greaterThan(0.01), reason: 'still sounding');
      key(keys, 64, 100);
      key(keys, 64, 0);
      expect((value(every), value(ons)), ('4', '2'));
      expect(loudness(), greaterThan(0.01));
      m('0');
      expect(loudness(), lessThan(silent), reason: '0 silences it');
      // Note 3: a list sets the velocity first.
      click(msg('64 0'));
      expect(value(ons), '2', reason: '64 0 sends nothing on');
      expect(loudness(), lessThan(silent));
      click(msg('64 90'));
      expect(value(ons), '3', reason: '64 90 plays');
      expect(loudness(), greaterThan(0.01));
    });

    test('poly: voices, overflow, stealing, releases and stop', () {
      open('poly');
      final voice = at('.i', 60, 440);
      final pitch = at('.i', 140, 440);
      final velocity = at('.i', 220, 440);
      final overflow = at('.l', 60, 500);
      final stealing = at('.l', 340, 500);
      (String, String, String) a() =>
          (value(voice), value(pitch), value(velocity));
      // Note 1.
      m('100');
      m('60');
      expect(a(), ('1', '60', '100'));
      expect(value(stealing), '1 60 100');
      expect(loudness(10), greaterThan(0.01), reason: 'a saw on master');
      m('64');
      expect(a(), ('2', '64', '100'));
      expect(value(stealing), '2 64 100');
      m('67');
      expect(a(), ('3', '67', '100'));
      expect(value(stealing), '3 67 100');
      expect(value(overflow), '');
      m('71');
      expect(value(overflow), '71 100', reason: 'no free voice');
      expect(a(), ('3', '67', '100'), reason: 'not tracked');
      // Note 2: poly 3 1 gave 71 the voice of 60, the oldest.
      expect(value(stealing), '1 71 100');
      expect(loudness(10), greaterThan(0.01));
      // Note 3.
      m('0');
      m('64');
      expect(a(), ('2', '64', '0'));
      expect(value(stealing), '2 64 0');
      m('71');
      expect(value(overflow), '71 0', reason: 'the release follows it');
      expect(a(), ('2', '64', '0'));
      expect(value(stealing), '1 71 0');
      expect(loudness(10), greaterThan(0.01), reason: '67 still sounds');
      m('stop');
      expect(a(), ('3', '67', '0'), reason: 'poly 3 releases 60, then 67');
      expect(value(stealing), '3 67 0');
      expect(loudness(), lessThan(silent), reason: 'every voice released');
    });

    test('poly: each voice plays its own saw', () {
      open('poly');
      m('100');
      for (final (p, v) in [('60', '1'), ('64', '2'), ('67', '3')]) {
        m(p);
        expect(value(at('.l', 340, 500)), '$v $p 100');
        expect(loudness(10), greaterThan(0.01), reason: 'voice $v');
        m('stop');
        expect(loudness(), lessThan(silent), reason: 'voice $v released');
        // Take the voices below it again, so the next note gets the next.
        m('60');
        if (v == '2') m('64');
      }
    });

    test('sustain: the pedal holds releases, lowest first, flush and '
        'clear', () async {
      open('sustain');
      final keys = at('.kslider', 60, 260);
      final pedal = at('.t', 380, 260);
      final pitch = at('.i', 60, 420);
      final velocity = at('.i', 170, 420);
      final lines = <String>[];
      final sub = Log.instance.messages.listen(lines.add);
      addTearDown(sub.cancel);
      // Note 1.
      key(keys, 60, 100);
      expect((value(pitch), value(velocity)), ('60', '100'));
      expect(loudness(10), greaterThan(0.01), reason: 'a saw on master');
      key(keys, 60, 0);
      expect(value(velocity), '0', reason: 'pedal up: the release passes');
      expect(loudness(), lessThan(silent));
      // Note 2.
      gateway.sendInt(inst, pedal, 0, 1);
      key(keys, 64, 100);
      key(keys, 64, 0);
      expect((value(pitch), value(velocity)), ('64', '100'), reason: 'held');
      expect(loudness(), greaterThan(0.01), reason: 'the saw sounds on');
      key(keys, 67, 100);
      key(keys, 67, 0);
      key(keys, 62, 100);
      key(keys, 62, 0);
      expect((value(pitch), value(velocity)), ('62', '100'));
      gateway.sendInt(inst, pedal, 0, 0);
      expect((value(pitch), value(velocity)), ('67', '0'), reason: 'last 67');
      expect(loudness(), lessThan(silent));
      const marker = 'end of sustain (#510)';
      Log.instance.sendMessage(marker);
      await waitUntilAsync(() => lines.any((l) => l.contains(marker)));
      expect(
        [
          for (final l in lines)
            if (l.contains('sustain:')) l.substring(l.indexOf('sustain:')),
        ],
        [
          'sustain: 60 100',
          'sustain: 60 0',
          'sustain: 64 100',
          'sustain: 67 100',
          'sustain: 62 100',
          'sustain: 62 0',
          'sustain: 64 0',
          'sustain: 67 0',
        ],
        reason: 'lowest pitch first',
      );
      // Note 3.
      gateway.sendInt(inst, pedal, 0, 1);
      key(keys, 60, 100);
      key(keys, 60, 0);
      expect(value(velocity), '100');
      m('flush');
      expect((value(pitch), value(velocity)), ('60', '0'), reason: 'flush');
      key(keys, 64, 100);
      key(keys, 64, 0);
      expect(value(velocity), '100', reason: 'the pedal is still down');
      m('clear');
      expect(value(velocity), '100', reason: 'clear sends nothing');
      gateway.sendInt(inst, pedal, 0, 0);
      expect(value(velocity), '100', reason: 'nothing held any more');
      expect(loudness(), greaterThan(0.01), reason: 'the saw sounds on');
      key(keys, 65, 100);
      key(keys, 65, 0);
      expect(loudness(), lessThan(silent), reason: 'until another release');
    });

    test('borax: numbers, voices, durations, deltas and reset', () {
      open('borax');
      final keys = at('.kslider', 60, 340);
      int box(int outlet) {
        final (row, col) = (outlet ~/ 5, outlet % 5);
        return at(
          outlet == 6 || outlet == 8 ? '.f' : '.i',
          60.0 + 110 * col,
          550.0 + 60 * row,
        );
      }

      List<String> top() => [for (var i = 0; i < 5; i++) value(box(i))];
      double number(int outlet) => double.parse(value(box(outlet)));
      final clock = Stopwatch()..start();
      double now() => clock.elapsedMicroseconds / 1000;
      // Note 1.
      final pressed = now();
      key(keys, 60, 100);
      final pressedEnd = now();
      expect(top(), ['1', '1', '1', '60', '100']);
      expect(loudness(10), greaterThan(0.01), reason: 'a saw on master');
      sleep(const Duration(milliseconds: 120));
      final released = now();
      key(keys, 60, 0);
      final releasedEnd = now();
      expect(top(), ['1', '1', '0', '60', '0']);
      expect(value(box(5)), '1', reason: 'one note ended');
      expect(
        number(6),
        inInclusiveRange(released - pressedEnd - 5, releasedEnd - pressed + 5),
        reason: 'how long the key was held',
      );
      expect(value(box(7)), '0', reason: 'no delta yet');
      // Note 2.
      sleep(const Duration(milliseconds: 60));
      final second = now();
      key(keys, 64, 100);
      final secondEnd = now();
      expect(top(), ['2', '1', '1', '64', '100']);
      expect(value(box(7)), '1');
      expect(
        number(8),
        inInclusiveRange(second - pressedEnd - 5, secondEnd - pressed + 5),
        reason: 'the time since the previous press',
      );
      m('delta');
      expect(value(box(7)), '2', reason: 'delta reads it again');
      key(keys, 64, 0);
      // Note 3.
      m('60');
      m('64');
      m('67');
      expect(top(), ['5', '3', '3', '67', '100']);
      expect(
        [
          for (final p in [60, 64, 67]) gateway.guiValueAt(inst, keys, p),
        ],
        ['100', '100', '100'],
        reason: 'the keys stay down',
      );
      m('0');
      m('64');
      expect(top(), ['4', '2', '2', '64', '0'], reason: 'voice 2 ends');
      m('100');
      click(at('.b', 200, 430));
      expect(top(), [
        '5',
        '3',
        '0',
        '67',
        '0',
      ], reason: 'note-offs, voice order');
      expect(gateway.guiValueAt(inst, keys, 60), '100', reason: 'keys stay');
      key(keys, 72, 100);
      expect(top(), ['1', '1', '1', '72', '100'], reason: 'counting again');
    });

    test('offer: one-time pairs, one waiting y, a list, bang and clear', () {
      open('offer');
      final out = at('.i', 60, 490);
      // Note 1.
      m('72');
      m('60');
      expect(value(out), '0', reason: 'storing sends nothing');
      m('60');
      expect(value(out), '72');
      gateway.sendInt(inst, out, 1, 0);
      m('60');
      expect(value(out), '0', reason: 'the pair is gone');
      // Note 2.
      m('72');
      m('79');
      m('67');
      click(msg('64 76'));
      // Note 3: the bang lists 79, then 76, and deletes nothing.
      click(at('.b', 60, 320));
      expect(value(out), '76');
      gateway.sendInt(inst, out, 1, 0);
      m('67');
      expect(value(out), '79', reason: '67 was paired with 79');
      gateway.sendInt(inst, out, 1, 0);
      m('clear');
      click(at('.b', 60, 320));
      expect(value(out), '0', reason: 'clear deleted 64,76');
    });

    test('mpe: a zone, two notes with their own bend, pressure and slide, '
        'read back with channel and role', () async {
      open('mpeconfig-mpeparse-mpeformat');
      await pause(100);
      expect(wire?.messages ?? [], isEmpty, reason: 'allnotesoff is lost');
      final config = at('.l', 60, 410);
      final built = at('.l', 60, 790);
      final note = at('.l', 60, 1070);
      int parsed(int i) => at('.i', 170.0 + 80 * i, 1070);
      final (bend, pressure, slide, channel, role) = (
        parsed(0),
        parsed(1),
        parsed(2),
        parsed(3),
        parsed(4),
      );
      Future<void> sent(List<List<int>> expected) async {
        final w = wire;
        if (w == null) return;
        await waitUntilAsync(
          () => w.messages.length >= expected.length,
          step: () => loudness(1),
        );
        await pause(5);
        expect(w.messages, expected);
        w.clear();
      }

      // What mpeparse shows once the last message is back.
      Future<void> back(int id, String expected) async {
        if (loop == null) return;
        await waitUntilAsync(
          () => value(id) == expected,
          step: () => loudness(1),
        );
        expect(value(id), expected, reason: 'read back by mpeparse');
      }

      // Note 1.
      m('15');
      expect(value(config), '176 6 15');
      await sent([
        [176, 100, 6],
        [176, 101, 0],
        [176, 6, 15],
      ]);
      // Note 2.
      m('2');
      expect(value(built), '', reason: 'the channel only stores');
      click(msg('60 100'));
      expect(value(built), '145 60 100');
      await sent([
        [145, 60, 100],
      ]);
      await back(note, '60 100');
      if (loop != null) expect((value(channel), value(role)), ('2', '1'));
      m('8363');
      expect(value(built), '225 43 65');
      await back(bend, '8363');
      m('90');
      expect(value(built), '209 90');
      await back(pressure, '90');
      m('30');
      expect(value(built), '177 74 30');
      await back(slide, '30');
      await sent([
        [225, 43, 65],
        [209, 90],
        [177, 74, 30],
      ]);
      m('3');
      click(msg('64 90'));
      expect(value(built), '146 64 90');
      await back(note, '64 90');
      await back(channel, '3');
      m('8192');
      expect(value(built), '226 0 64');
      await back(bend, '8192');
      m('2');
      m('60');
      expect(value(built), '145 60 0', reason: 'a pitch alone releases');
      await back(note, '60 0');
      await back(channel, '2');
      await sent([
        [146, 64, 90],
        [226, 0, 64],
        [145, 60, 0],
      ]);
      // Note 1, on: 7 members leave channel 9 outside the zone, and the
      // master channel's role is 2.
      m('7');
      expect(value(config), '176 6 7');
      m('0');
      expect(value(config), '176 6 0', reason: '0 switches MPE off');
      m('7');
      await sent([
        [176, 100, 6],
        [176, 101, 0],
        [176, 6, 7],
        [176, 100, 6],
        [176, 101, 0],
        [176, 6, 0],
        [176, 100, 6],
        [176, 101, 0],
        [176, 6, 7],
      ]);
      final l = loop;
      if (l == null) return;
      l.send([152, 72, 80]);
      await back(note, '72 80');
      expect((value(channel), value(role)), ('9', '0'));
      l.send([136, 72, 0]);
      await back(note, '72 0');
      l.send([208, 50]);
      await back(pressure, '50');
      expect((value(channel), value(role)), ('1', '2'));
      l.send([149, 48, 70]);
      await back(note, '48 70');
      expect((value(channel), value(role)), ('6', '1'));
    });
  });

  test('the subpatch and its four boundary objects share one tutorial '
      '(#536)', () {
    for (final type in ['patcher', '.inlet', '.outlet', '~inlet', '~outlet']) {
      expect(index.tutorialFor(type), 'subpatch', reason: type);
    }
  });

  group('the subpatch tutorial (#536) does what its notes say', () {
    late int inst;
    late PatcherGraphSnapshot graph;

    // Renders [blocks] blocks and returns the loudest master peak among them.
    double loudness([int blocks = 60]) {
      var peak = 0.0;
      for (var i = 0; i < blocks; i++) {
        System.instance
          ..renderOffline(1)
          ..update();
        final p = Channel.master.peakLinearPost();
        if (p > peak) peak = p;
      }
      return peak;
    }

    // Opened the way the app opens a tutorial: mounted on master, measured
    // once the sound is in the mix (#525).
    setUp(() {
      inst = gateway.createInstance();
      gateway.parseJson(inst, jsonEncode(load('subpatch').payload.dump));
      graph = gateway.enumerate(inst);
      gateway.mountAsSource(inst);
      waitUntil(() => gateway.isSourceReady(inst), step: () => loudness(1));
      expect(gateway.isSourceReady(inst), isTrue, reason: 'mounted');
    });

    tearDown(() {
      gateway.disposeInstance(inst);
      loudness(20);
    });

    PatcherObjectSnapshot at(String type, double x, double y) =>
        graph.objects.firstWhere(
          (o) => o.type == type && o.position == Offset(x, y),
          orElse: () => throw StateError('no $type at ($x, $y)'),
        );
    int id(String type, double x, double y) => at(type, x, y).handleId;
    PatcherObjectSnapshot box() =>
        graph.objects.singleWhere((o) => o.type == 'patcher');
    void click(int id) => gateway.sendBang(inst, id, 0);
    // The level a mono sine reaches on master through [gain]: one channel,
    // centred, so each side 3 dB down.
    double through(double gain) => gain * math.sqrt1_2;

    test('the box: named gain, its pins the boundary objects inside', () {
      final gain = box();
      expect(gain.args, 'gain');
      expect(gain.container, isNull);
      final inside = {
        for (final o in graph.objects)
          if (o.container == gain.handleId && !PatchTypeName.isNote(o.type))
            '${o.type} ${o.args}',
      };
      expect(inside, {
        '~inlet 0',
        '.inlet 1',
        '~* 0',
        '~outlet 0',
        '.outlet 1',
      });
      expect(
        graph.objects.where(
          (o) => o.container == gain.handleId && PatchTypeName.isNote(o.type),
        ),
        hasLength(1),
        reason: 'a note inside, for the subpatch window',
      );
      // Notes 2 and 3: one numbering per side, the object sets the kind.
      expect(gain.ports.inputs, 2);
      expect(gain.ports.inputKinds, [
        PatchPortKind.audio,
        PatchPortKind.control,
      ]);
      expect(gain.ports.outputs, 2);
      expect(gain.ports.outputKinds, [
        PatchPortKind.audio,
        PatchPortKind.control,
      ]);
      // The inside: ~inlet → ~* → ~outlet, .inlet 1 to the gain and out.
      final ain = id('~inlet', 60, 60);
      final cin = id('.inlet', 200, 60);
      final mul = id('~*', 60, 140);
      final aout = id('~outlet', 60, 220);
      final cout = id('.outlet', 200, 220);
      final cords = {
        for (final c in graph.connections)
          (c.fromHandleId, c.outlet, c.toHandleId, c.inlet),
      };
      expect(
        cords,
        containsAll([
          (ain, 0, mul, 0),
          (cin, 0, mul, 1),
          (cin, 0, cout, 0),
          (mul, 0, aout, 0),
          // The parent's cords, recorded on the boundary objects.
          (id('~sine', 140, 160), 0, ain, 0),
          (id('.m', 60, 240), 0, ain, 0),
          (id('.f', 240, 220), 0, cin, 0),
          (aout, 0, id('~dac', 60, 420), 0),
          (cout, 0, id('.f', 200, 420), 0),
        ]),
      );
    });

    test('note 1: silent on open, the gain sets the level, comes back out', () {
      expect(loudness(), lessThan(1e-4), reason: '~* 0 inside');
      final shown = id('.f', 200, 420);
      click(id('.m', 350, 160)); // 0.1
      expect(loudness(200), closeTo(through(0.1), 1e-3));
      expect(double.parse(gateway.guiValue(inst, shown)), closeTo(0.1, 1e-6));
      click(id('.m', 460, 160)); // 0.2
      expect(loudness(200), closeTo(through(0.2), 1e-3));
      expect(double.parse(gateway.guiValue(inst, shown)), closeTo(0.2, 1e-6));
      // Typed into the f box.
      gateway.sendFloat(inst, id('.f', 240, 220), 0, 0.15);
      expect(loudness(200), closeTo(through(0.15), 1e-3));
      expect(double.parse(gateway.guiValue(inst, shown)), closeTo(0.15, 1e-6));
      click(id('.m', 240, 160)); // 0.
      loudness(20);
      expect(loudness(), lessThan(1e-4), reason: '0. turns it off');
      expect(double.parse(gateway.guiValue(inst, shown)), 0);
    });

    test('note 4: a message into the ~inlet is dropped; a number box cannot '
        'be wired there, a message box can', () {
      click(id('.m', 460, 160)); // 0.2
      final up = loudness(200);
      expect(up, closeTo(through(0.2), 1e-3));
      click(id('.m', 60, 240)); // 0. into the audio inlet
      loudness(20);
      expect(loudness(200), closeTo(up, 1e-4), reason: 'the sine plays on');
      // Without the sine, the message alone puts nothing on the signal.
      final sine = id('~sine', 140, 160);
      final ain = id('~inlet', 60, 60);
      gateway.disconnect(
        inst,
        fromHandleId: sine,
        outlet: 0,
        toHandleId: ain,
        inlet: 0,
      );
      loudness(20);
      click(id('.m', 60, 240));
      expect(loudness(200), lessThan(1e-4), reason: 'dropped');
      // The editor's drag-time check (PatcherController.canConnect).
      final types = {for (final d in gateway.objectTypes()) d.type: d};
      final accepts = types['~inlet']!.inlets.single.accepts;
      expect(
        patchPinsCompatible(types['.f']!.outlets.single.type, accepts),
        isFalse,
        reason: 'a number box',
      );
      expect(
        patchPinsCompatible(types['.m']!.outlets.single.type, accepts),
        isTrue,
        reason: 'a message box',
      );
    });
  });

  test('every delay type has a tutorial (#568)', () {
    for (final type in [
      '~tapin',
      '~tapout',
      '~delay',
      '~comb',
      '~teeth',
      '~pitchshift',
      '~retune',
    ]) {
      expect(index.hasTutorial(type), isTrue, reason: type);
    }
  });

  // Played the way the app plays a tutorial: mounted on master, one offline
  // block of System.blockSize samples at a time, listening on the master
  // meter, which reports the peak of each block.
  group('delay tutorials (#568) sound the way their notes say', () {
    late int inst;
    late PatcherGraphSnapshot graph;

    // The master peak of each of the next [blocks] blocks.
    List<double> peaks(int blocks) => [
      for (var i = 0; i < blocks; i++)
        (() {
          System.instance
            ..renderOffline(1)
            ..update();
          return Channel.master.peakLinearPost();
        })(),
    ];

    // The loudest master peak over the next [blocks] blocks.
    double loudness([int blocks = 60]) => peaks(blocks).reduce(math.max);

    // The mean of the per-block master peaks over [blocks] blocks, after 20
    // blocks for a change to settle (#525).
    double level([int blocks = 400]) {
      loudness(20);
      final p = peaks(blocks);
      return p.reduce((a, b) => a + b) / p.length;
    }

    // The block a sound [ms] after the first of a run of [peaks] lands in.
    int blockAt(double ms) => (ms * 48 / System.blockSize).floor();

    // The loudest of [p] within a block either side of [block].
    double around(List<double> p, int block) =>
        p.sublist(block - 1, block + 2).reduce(math.max);

    void open(String slug) {
      inst = gateway.createInstance();
      gateway.parseJson(inst, jsonEncode(load(slug).payload.dump));
      graph = gateway.enumerate(inst);
      gateway.mountAsSource(inst);
      // libyse sets a new sound up on a worker thread, in wall-clock time;
      // wait until it is in the mix before measuring anything (#525).
      waitUntil(() => gateway.isSourceReady(inst), step: () => loudness(1));
      expect(gateway.isSourceReady(inst), isTrue, reason: '$slug mounted');
      loudness(20);
    }

    tearDown(() {
      gateway.disposeInstance(inst);
      loudness(20); // and drains
    });

    int at(String type, double x, double y) => graph.objects
        .firstWhere(
          (o) => o.type == type && o.position == Offset(x, y),
          orElse: () => throw StateError('no $type at ($x, $y)'),
        )
        .handleId;
    void click(int id) => gateway.sendBang(inst, id, 0);
    void toggle(int id, bool on) => gateway.sendInt(inst, id, 0, on ? 1 : 0);
    double number(int id) => double.parse(gateway.guiValue(inst, id));

    test('tapin and tapout: echoes 300 ms apart, half as loud, a new delay, '
        'the feedback, freeze and clear', () {
      open('tapin-tapout');
      final button = at('.b', 60, 140);
      expect(loudness(), lessThan(1e-4), reason: 'silent until clicked');
      // Note 1: the click, then echoes every 300 ms, each half the last.
      click(button);
      var p = peaks(blockAt(1000));
      final dry = p.first;
      expect(dry, greaterThan(0.1), reason: 'the click itself');
      expect(around(p, blockAt(300)), closeTo(dry, 0.01 * dry));
      expect(around(p, blockAt(600)), closeTo(dry / 2, 0.01 * dry));
      expect(around(p, blockAt(900)), closeTo(dry / 4, 0.01 * dry));
      expect(
        p.sublist(2, blockAt(300) - 1).reduce(math.max),
        lessThan(1e-4),
        reason: 'nothing in between',
      );
      // Note 4: clear empties the line, the echoes left in it too.
      click(at('.m', 420, 140)); // clear
      loudness(2);
      expect(loudness(blockAt(1000)), lessThan(1e-4), reason: 'cleared');
      // Note 2: 600 ms.
      click(at('.m', 420, 260)); // 600
      click(button);
      p = peaks(blockAt(1300));
      expect(around(p, blockAt(600)), closeTo(dry, 0.01 * dry));
      expect(around(p, blockAt(1200)), closeTo(dry / 2, 0.01 * dry));
      expect(p.sublist(2, blockAt(600) - 1).reduce(math.max), lessThan(1e-4));
      // Note 3: 0. leaves one echo, 0.9 a long tail.
      click(at('.m', 420, 140)); // clear
      click(at('.m', 310, 260)); // 300
      click(at('.m', 200, 380)); // 0.
      click(button);
      p = peaks(blockAt(1000));
      expect(around(p, blockAt(300)), closeTo(dry, 0.01 * dry));
      expect(p.sublist(blockAt(300) + 2).reduce(math.max), lessThan(1e-4));
      click(at('.m', 420, 380)); // 0.9
      click(button);
      p = peaks(blockAt(1000));
      expect(around(p, blockAt(600)), closeTo(0.9 * dry, 0.01 * dry));
      expect(around(p, blockAt(900)), closeTo(0.81 * dry, 0.01 * dry));
      // Note 4: freeze 1 loops the last 2000 ms, unchanged, round and round.
      click(at('.m', 420, 140)); // clear
      click(at('.m', 200, 380)); // 0.
      click(button);
      loudness(blockAt(500));
      click(at('.m', 200, 140)); // freeze 1
      final loop = blockAt(2000);
      p = peaks(2 * loop);
      final first = p.sublist(0, loop).reduce(math.max);
      expect(first, closeTo(dry, 0.01 * dry), reason: 'the echo comes round');
      expect(p.sublist(loop).reduce(math.max), closeTo(first, 0.01 * dry));
      click(at('.m', 310, 140)); // freeze 0
      loudness(loop + 10);
      expect(loudness(loop), lessThan(1e-4), reason: 'recording silence');
    });

    test('delay: in step twice as loud, half a period late silent, '
        'a crossfade with a ramp', () {
      open('sig-delay');
      final delay = at('~delay', 60, 320);
      expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
      toggle(at('.t', 60, 140), true);
      final inStep = level(100);
      expect(inStep, greaterThan(0.1));
      // Note 1: the sum is twice the sine alone.
      gateway.disconnect(
        inst,
        fromHandleId: delay,
        outlet: 0,
        toHandleId: at('~+', 60, 380),
        inlet: 1,
      );
      expect(level(100), closeTo(inStep / 2, 0.01 * inStep), reason: 'one');
      gateway.connect(
        inst,
        fromHandleId: delay,
        outlet: 0,
        toHandleId: at('~+', 60, 380),
        inlet: 1,
      );
      expect(level(100), closeTo(inStep, 0.01 * inStep));
      // Note 2: half a period cancels, a whole one adds up again.
      click(at('.m', 310, 200)); // 0.5 ms
      expect(level(100), lessThan(0.01 * inStep), reason: '0.5 ms');
      click(at('.m', 420, 200)); // 1 ms
      expect(level(100), closeTo(inStep, 0.01 * inStep), reason: '1 ms');
      gateway.sendInt(inst, delay, 1, 24); // samples: 0.5 ms at 48 kHz
      expect(level(100), lessThan(0.01 * inStep), reason: '24 samples');
      click(at('.m', 200, 200)); // 0
      expect(level(100), closeTo(inStep, 0.01 * inStep), reason: '0');
      // Note 3: with ramp 500 the two delays crossfade over half a second.
      click(at('.m', 200, 260)); // ramp 500
      click(at('.m', 310, 200)); // 0.5 ms
      final p = peaks(blockAt(700));
      expect(
        p[blockAt(250)],
        closeTo(inStep / 2, 0.05 * inStep),
        reason: 'mid',
      );
      expect(p.last, lessThan(0.01 * inStep), reason: 'faded out');
      click(at('.m', 330, 260)); // ramp 0
      click(at('.m', 200, 200)); // 0
      loudness(2);
      expect(peaks(1).single, closeTo(inStep, 0.02 * inStep), reason: 'jumps');
    });

    test('comb: noise rings, 0. leaves hiss, a pluck rings on, 0.9 damps '
        'it; teeth rings until its feedback is 0.', () {
      open('comb-teeth');
      expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
      // Notes 1 and 2: noise through the resonator, with and without c.
      toggle(at('.t', 60, 140), true);
      final ring = level();
      click(at('.m', 200, 200)); // 0.
      final hiss = level();
      expect(hiss, greaterThan(0.005), reason: 'a fifth of the noise');
      expect(ring, greaterThan(3 * hiss), reason: 'the feedback rings');
      click(at('.m', 310, 200)); // 0.97
      click(at('.m', 310, 140)); // 4.55
      expect(level(), greaterThan(2 * hiss), reason: 'rings an octave down');
      toggle(at('.t', 60, 140), false);
      loudness(200);
      expect(loudness(), lessThan(1e-4));
      // Note 3: a click rings on at 0.99 and dies at once at 0.9.
      final pluck = at('.b', 60, 520);
      click(pluck);
      var p = peaks(blockAt(500));
      final start = p.sublist(0, 3).reduce(math.max);
      expect(start, greaterThan(0.05));
      final rings = p.sublist(blockAt(350), blockAt(400)).reduce(math.max);
      expect(rings, greaterThan(0.05 * start), reason: '0.99 rings on');
      loudness(blockAt(5000));
      click(at('.m', 310, 520)); // 0.9
      click(pluck);
      p = peaks(blockAt(500));
      expect(
        p.sublist(blockAt(350), blockAt(400)).reduce(math.max),
        lessThan(0.002 * start),
        reason: '0.9 damps it',
      );
      // Note 4: ~teeth rings for a moment, and not at all with c = 0.
      final teeth = at('.b', 60, 840);
      click(teeth);
      p = peaks(blockAt(100));
      final hit = p.first;
      expect(hit, greaterThan(0.05));
      expect(p.sublist(blockAt(20)).reduce(math.max), greaterThan(0.01 * hit));
      click(at('.m', 200, 840)); // 0.
      click(teeth);
      p = peaks(blockAt(100));
      expect(p.first, closeTo(hit, 0.01 * hit));
      expect(p.sublist(2).reduce(math.max), lessThan(1e-4), reason: 'c = 0');
    });

    test('pitchshift and retune: a shifted copy and its latency, A from a '
        'sharp sine, a lock, bypassed', () {
      open('pitchshift-retune');
      final latency = at('.f', 340, 320);
      expect(loudness(), lessThan(1e-4), reason: 'both toggles start off');
      // Note 2: reportlatency 1 in the arguments sends it on load.
      expect(number(latency), 2, reason: 'unshifted');
      toggle(at('.t', 60, 140), true);
      expect(level(200), greaterThan(0.1), reason: 'note 1: the two sines');
      click(at('.m', 310, 140)); // 1.5
      loudness(20);
      final fifth = number(latency);
      expect(fifth, inExclusiveRange(2, 642), reason: 'a fifth up');
      expect(level(200), greaterThan(0.1));
      click(at('.m', 420, 140)); // 2.
      loudness(20);
      expect(number(latency), 642, reason: 'an octave up, 13 ms');
      click(at('.m', 200, 200)); // quality better
      loudness(20);
      expect(number(latency), 2048, reason: 'the phase vocoder');
      expect(level(400), greaterThan(0.1));
      click(at('.m', 340, 200)); // quality basic
      loudness(20);
      expect(number(latency), 642);
      toggle(at('.t', 60, 140), false);
      // Note 3: 450 Hz heard, 440 Hz out.
      final before = at('.f', 400, 760);
      final after = at('.f', 400, 880);
      toggle(at('.t', 60, 580), true);
      expect(level(400), greaterThan(0.05), reason: 'the retuned sine');
      expect(number(before), closeTo(450, 1));
      expect(number(after), closeTo(440, 3), reason: 'onto A');
      // Note 4: a lock to 330 Hz, back to the scale, bypassed.
      click(at('.m', 200, 640)); // 330
      loudness(400);
      expect(number(before), closeTo(450, 1));
      expect(number(after), closeTo(330, 3), reason: 'locked');
      click(at('.m', 310, 640)); // 0
      loudness(400);
      expect(number(after), closeTo(440, 3), reason: 'the scale again');
      click(at('.m', 200, 580)); // retune 0
      loudness(400);
      expect(number(after), closeTo(450, 1), reason: 'untouched');
      click(at('.m', 310, 580)); // retune 1
      loudness(400);
      expect(number(after), closeTo(440, 3));
    });
  });

  test('every oscillator and envelope type has a tutorial (#579)', () {
    for (final type in [
      '~cycle',
      '~phasor',
      '~tri',
      '~triangle',
      '~rect',
      '~trapezoid',
      '~zigzag',
      '~pink',
      '~rand',
      '~click',
      '~train',
      '~sig',
      '~oscbank',
      '~ioscbank',
      '~kink',
      '~shape',
      '~snowfall',
      '~adsr',
      '~curve',
      '~ramp',
    ]) {
      expect(index.hasTutorial(type), isTrue, reason: type);
    }
  });

  // Played the way the app plays a tutorial, as the delay group does: mounted
  // on master, one offline block at a time, listening on the master meter's
  // per-block peak. Shapes are read off the tutorials' own ~scope and
  // ~number boxes, the way a user sees them.
  group('oscillator and envelope tutorials (#579) sound the way their notes '
      'say', () {
    late int inst;
    late PatcherGraphSnapshot graph;

    List<double> peaks(int blocks) => [
      for (var i = 0; i < blocks; i++)
        (() {
          System.instance
            ..renderOffline(1)
            ..update();
          return Channel.master.peakLinearPost();
        })(),
    ];
    double loudness([int blocks = 60]) => peaks(blocks).reduce(math.max);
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

    // The blocks where the sound sets in again: rising past half the loudest
    // within 16 blocks of being below a quarter of it.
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

    void open(String slug) {
      inst = gateway.createInstance();
      gateway.parseJson(inst, jsonEncode(load(slug).payload.dump));
      graph = gateway.enumerate(inst);
      gateway.mountAsSource(inst);
      waitUntil(() => gateway.isSourceReady(inst), step: () => loudness(1));
      expect(gateway.isSourceReady(inst), isTrue, reason: '$slug mounted');
      loudness(20);
    }

    tearDown(() {
      gateway.disposeInstance(inst);
      loudness(20);
    });

    int at(String type, double x, double y) => graph.objects
        .firstWhere(
          (o) => o.type == type && o.position == Offset(x, y),
          orElse: () => throw StateError('no $type at ($x, $y)'),
        )
        .handleId;
    void click(int id) => gateway.sendBang(inst, id, 0);
    void toggle(int id, bool on) => gateway.sendInt(inst, id, 0, on ? 1 : 0);
    // Jumps a ~phasor to phase 0 at the next block.
    void restart(int phasor) => gateway.sendFloat(inst, phasor, 1, 0);
    double shown(int number) => gateway.readSignalNumber(inst, number)!.value;
    // The newest finished trace of a ~scope, after [blocks] more blocks.
    ({List<double> min, List<double> max}) trace(int scope, [int blocks = 30]) {
      loudness(blocks);
      final t = gateway.readScope(inst, scope)!;
      expect(t.isEmpty, isFalse, reason: 'the scope drew a trace');
      return (min: t.first.toList(), max: t.second.toList());
    }

    // A patch reaches each side of the master at √½ of its level: a signal of
    // amplitude a reads a·√½ on the meter.
    const panned = math.sqrt1_2;
    double frac(Iterable<bool> xs) => xs.where((x) => x).length / xs.length;

    test('cycle and phasor: two cosines cancel half a cycle apart, a ramp '
        'read as a cosine, backwards, and a jump', () {
      open('cycle-phasor');
      expect(loudness(), lessThan(1e-4), reason: 'both toggles start off');
      // Notes 1 and 2: in step, opposite, a quarter cycle apart.
      toggle(at('.t', 60, 140), true);
      final two = level(200);
      expect(two, greaterThan(0.1));
      click(at('.m', 420, 140)); // 0.5
      expect(level(200), lessThan(1e-3 * two), reason: 'cancelled');
      click(at('.m', 310, 140)); // 0.25
      expect(level(200), closeTo(two / math.sqrt2, 0.05 * two));
      click(at('.m', 200, 140)); // 0
      expect(level(200), closeTo(two, 0.02 * two), reason: 'in step');
      toggle(at('.t', 60, 140), false);
      loudness(20);
      // Note 3: a 1 Hz ramp on the scope and the ~number, read as a cosine.
      final scope = at('~scope', 350, 600);
      final number = at('~number', 200, 660);
      toggle(at('.t', 60, 540), true);
      expect(
        loudness(blockAt(1100)),
        closeTo(0.1 * panned, 0.005),
        reason: 'slow',
      );
      var t = trace(scope, blockAt(1100));
      var drops = 0;
      for (var i = 0; i + 1 < t.max.length; i++) {
        final step = t.max[i + 1] - t.max[i];
        if (step < -0.5) {
          drops++;
        } else {
          expect(step, greaterThanOrEqualTo(-1e-3), reason: 'rises, $i');
        }
      }
      expect(drops, lessThanOrEqualTo(1), reason: 'one wrap a second');
      // A quarter second on, a quarter further round.
      double moved() {
        final a = shown(number);
        loudness(blockAt(250));
        return (shown(number) - a) % 1;
      }

      expect(moved(), closeTo(0.25, 0.12));
      // Note 4: -1 runs it backwards, 220 is the tone, 0.5 jumps.
      click(at('.m', 310, 540)); // -1
      loudness(blockAt(1200));
      expect(moved(), closeTo(0.75, 0.12), reason: 'backwards');
      t = trace(scope, blockAt(1100));
      expect(
        frac([
          for (var i = 0; i + 1 < t.max.length; i++) t.max[i + 1] < t.max[i],
        ]),
        greaterThan(0.95),
        reason: 'the scope shows it falling',
      );
      click(at('.m', 420, 540)); // 220
      expect(level(200), closeTo(two / 2, 0.03 * two), reason: '~cycle 220');
      click(at('.m', 200, 540)); // 1
      loudness(20);
      click(at('.m', 200, 600)); // 0.5 into the right inlet
      loudness(blockAt(150));
      expect(shown(number), closeTo(0.6, 0.07), reason: 'jumped to 0.5');
    });

    test('tri and rect: a triangle leans with its duty, a pulse narrows '
        'with its width and moves off centre', () {
      open('tri-rect');
      expect(loudness(), lessThan(1e-4), reason: 'both toggles start off');
      toggle(at('.t', 60, 140), true);
      expect(level(100), greaterThan(0.05), reason: 'note 1: the triangle');
      final triScope = at('~scope', 380, 200);
      double rising() {
        final t = trace(triScope);
        return frac([
          for (var i = 0; i + 1 < t.max.length; i++) t.max[i + 1] > t.max[i],
        ]);
      }

      expect(rising(), closeTo(0.5, 0.06), reason: 'duty 0.5');
      click(at('.m', 310, 140)); // 0.95
      expect(rising(), closeTo(0.95, 0.06), reason: 'leans into a saw');
      click(at('.m', 420, 140)); // 0.05
      expect(rising(), closeTo(0.05, 0.06), reason: 'the other way');
      toggle(at('.t', 60, 140), false);
      // Note 3: the pulse spends its width at 1, the rest at -1.
      toggle(at('.t', 60, 480), true);
      expect(level(100), greaterThan(0.05), reason: 'the square wave');
      final rectScope = at('~scope', 380, 540);
      // Each trace starts on a rising edge; two whole cycles of 220 Hz are
      // 109 points of 4 samples.
      const cycles = 109;
      for (final (x, width) in [(310.0, 0.25), (420.0, 0.1), (200.0, 0.5)]) {
        click(at('.m', x, 480));
        final full = trace(rectScope);
        final t = (
          min: full.min.sublist(0, cycles),
          max: full.max.sublist(0, cycles),
        );
        expect(
          frac([for (final v in t.min) v > 0.5]),
          closeTo(width, 0.06),
          reason: 'width $width',
        );
        final centre = mean([
          for (var i = 0; i < t.min.length; i++) (t.min[i] + t.max[i]) / 2,
        ]);
        expect(centre, closeTo(2 * width - 1, 0.1), reason: 'DC at $width');
      }
    });

    test('triangle and trapezoid: the peak moves through the cycle, the '
        'plateau holds and its corners move', () {
      open('triangle-trapezoid');
      expect(loudness(), lessThan(1e-4), reason: 'both toggles start off');
      final cycle = blockAt(500);
      // Notes 1 and 2: the loudest block of a cycle is at the peak.
      toggle(at('.t', 60, 140), true);
      final phasor = at('~phasor', 60, 200);
      int peakAt() {
        restart(phasor);
        return argmax(peaks(cycle));
      }

      expect(peakAt(), closeTo(0.5 * cycle, 6), reason: 'peak 0.5');
      click(at('.m', 310, 140)); // 0.05
      expect(peakAt(), closeTo(0.05 * cycle, 6), reason: 'peak 0.05');
      click(at('.m', 420, 140)); // 0.95
      expect(peakAt(), closeTo(0.95 * cycle, 6), reason: 'peak 0.95');
      toggle(at('.t', 60, 140), false);
      // Notes 3 and 4: up by 0.05, held to 0.5, down by the end.
      toggle(at('.t', 60, 620), true);
      final phasor2 = at('~phasor', 60, 680);
      List<double> pass() {
        restart(phasor2);
        return peaks(cycle);
      }

      var p = pass();
      final top = p.reduce(math.max);
      expect(top, greaterThan(0.05));
      expect(
        mean(p.sublist((0.1 * cycle).ceil(), (0.45 * cycle).floor())),
        closeTo(top, 0.03 * top),
        reason: 'the plateau',
      );
      expect(p[(0.75 * cycle).round()], closeTo(top / 2, 0.08 * top));
      click(at('.m', 310, 680)); // 0.95 down
      p = pass();
      expect(
        p[(0.75 * cycle).round()],
        closeTo(top, 0.03 * top),
        reason: 'held',
      );
      click(at('.m', 310, 620)); // 0.45 up
      p = pass();
      expect(p[(0.225 * cycle).round()], closeTo(top / 2, 0.08 * top));
    });

    test('kink and shape: the ramp reaches 0.5 sooner, an envelope per '
        'cycle that follows the ramp', () {
      open('kink-shape');
      expect(loudness(), lessThan(1e-4), reason: 'both toggles start off');
      toggle(at('.t', 60, 140), true);
      expect(level(100), greaterThan(0.02), reason: 'note 1: the cosine');
      // The scope starts each trace at the wrap; 4 samples a point, and 110
      // Hz is 436 samples a cycle.
      final scope = at('~scope', 380, 200);
      int toHalf() => trace(scope).max.indexWhere((v) => v >= 0.5);
      expect(toHalf(), closeTo(436 / 2 / 4, 2), reason: 'slope 1');
      click(at('.m', 310, 140)); // 3
      expect(toHalf(), closeTo(436 / 6 / 4, 2), reason: 'slope 3');
      click(at('.m', 420, 140)); // 8
      expect(toHalf(), closeTo(436 / 16 / 4, 2), reason: 'slope 8');
      toggle(at('.t', 60, 140), false);
      // Notes 3 and 4: silent until a list arrives, then once per cycle.
      toggle(at('.t', 60, 620), true);
      expect(loudness(), lessThan(1e-4), reason: 'no envelope yet');
      final phasor = at('~phasor', 60, 680);
      List<double> pass(int blocks) {
        restart(phasor);
        return peaks(blocks);
      }

      click(at('.m', 200, 680)); // 0 1 5 0 95
      final second = blockAt(1000);
      var p = pass(second);
      final top = p.reduce(math.max);
      expect(top, greaterThan(0.05));
      expect(argmax(p), closeTo(0.05 * second, 4), reason: 'a quick rise');
      expect(p[(0.525 * second).round()], closeTo(top / 2, 0.08 * top));
      click(at('.m', 310, 620)); // 4
      final quarter = blockAt(250);
      p = pass(quarter);
      expect(argmax(p), closeTo(0.05 * quarter, 2), reason: 'four a second');
      click(at('.m', 320, 680)); // 0 1 50 0 50
      p = pass(quarter);
      expect(argmax(p), closeTo(0.5 * quarter, 3), reason: 'a swell');
    });

    test('pink and rand: pink quieter than white, a wandering value, held '
        'at 0', () {
      open('pink-rand');
      expect(loudness(), lessThan(1e-4), reason: 'the toggles start off');
      toggle(at('.t', 60, 140), true);
      final white = level();
      toggle(at('.t', 60, 140), false);
      toggle(at('.t', 200, 140), true);
      final pink = level();
      toggle(at('.t', 200, 140), false);
      expect(white, greaterThan(0.1));
      expect(pink, inExclusiveRange(0.02, white));
      // Notes 2 and 3.
      toggle(at('.t', 60, 540), true);
      expect(level(200), greaterThan(0.05), reason: 'the sine');
      final number = at('~number', 200, 600);
      final values = [
        for (var i = 0; i < 20; i++)
          (() {
            loudness(blockAt(110));
            return shown(number);
          })(),
      ];
      for (final v in values) {
        expect(v, inInclusiveRange(-1, 1));
      }
      expect(values.toSet().length, greaterThan(10), reason: 'it wanders');
      click(at('.m', 420, 540)); // 0
      loudness(blockAt(300));
      final held = shown(number);
      loudness(blockAt(500));
      expect(shown(number), held, reason: '0 holds');
    });

    test('click and train: a scaled click, a stored waveform, four beeps a '
        'second, counted, shortened and restarted', () {
      open('click-train');
      expect(loudness(), lessThan(1e-4));
      // Note 1.
      final button = at('.b', 60, 140);
      List<double> hit() {
        final p = peaks(4);
        expect(p.sublist(1).reduce(math.max), lessThan(1e-4), reason: 'once');
        return p;
      }

      click(button);
      final one = hit().first;
      expect(one, closeTo(0.5 * panned, 0.01), reason: 'one sample, 0.5');
      click(at('.m', 200, 140)); // 0.3
      expect(hit().first, closeTo(0.3 * one, 0.01));
      click(at('.m', 310, 140)); // set 1 0.5 0.25
      click(button);
      expect(hit().first, closeTo(one, 0.01));
      click(at('.m', 440, 140)); // set
      click(button);
      expect(hit().first, closeTo(one, 0.01));
      // Notes 2 and 3: the counter counts four pulses a second.
      final count = at('.i', 300, 680);
      int counted() => double.parse(gateway.guiValue(inst, count)).round();
      var before = counted();
      loudness(blockAt(2000));
      expect(counted() - before, inInclusiveRange(7, 9), reason: '4 a second');
      toggle(at('.t', 60, 440), true);
      var p = peaks(blockAt(2000));
      final top = p.reduce(math.max);
      expect(top, greaterThan(0.05));
      expect(frac([for (final v in p) v > top / 2]), closeTo(0.5, 0.05));
      expect(onsets(p).length, inInclusiveRange(7, 9));
      click(at('.m', 310, 440)); // 125
      before = counted();
      p = peaks(blockAt(2000));
      expect(
        counted() - before,
        inInclusiveRange(15, 17),
        reason: '8 a second',
      );
      click(at('.m', 200, 500)); // 0.05
      p = peaks(blockAt(2000));
      expect(frac([for (final v in p) v > top / 2]), lessThan(0.12));
      expect(onsets(p).length, inInclusiveRange(15, 17));
      click(at('.m', 310, 500)); // 0.5
      // The button restarts the cycle: a pulse in the next block, from a
      // quiet one.
      loudness(blockAt(125));
      for (var i = 0; i < blockAt(250) && loudness(1) > top / 4; i++) {}
      click(at('.b', 420, 440));
      expect(peaks(1).single, greaterThan(top / 2), reason: 'restarted');
    });

    test('sig: a number, a list, one outlet by its index', () {
      open('sig');
      expect(loudness(), lessThan(1e-4), reason: 'both outlets start at 0');
      click(at('.m', 60, 140)); // 0.2
      expect(loudness(), closeTo(0.2 * panned, 0.01), reason: '220 Hz');
      click(at('.m', 280, 140)); // 0 0
      loudness(2);
      expect(loudness(), lessThan(1e-4));
      click(at('.m', 390, 140)); // set 1 0.3
      expect(loudness(), closeTo(0.3 * panned, 0.015), reason: '330 Hz');
      click(at('.m', 280, 140)); // 0 0
      click(at('.m', 170, 140)); // 0.2 0.1
      expect(loudness(400), closeTo(0.3 * panned, 0.015), reason: 'both');
    });

    test('oscbank and ioscbank: partials, one oscillator by its index, '
        'silence and clear, a coarse table against a clean one', () {
      open('oscbank-ioscbank');
      expect(loudness(), lessThan(1e-4), reason: 'every magnitude starts at 0');
      click(at('.m', 60, 140)); // the organ
      expect(level(100), greaterThan(0.05));
      click(at('.m', 60, 200)); // the bell
      expect(level(100), greaterThan(0.05));
      click(at('.m', 60, 260)); // silence
      loudness(20);
      expect(loudness(), lessThan(1e-4), reason: 'faded out');
      // Note 2: oscillator 4 alone, at 1000 Hz and 0.2.
      click(at('.m', 60, 320)); // 4
      click(at('.m', 170, 320)); // 1000
      click(at('.m', 280, 320)); // 0.2
      expect(loudness(200), closeTo(0.1 * panned, 0.005), reason: '0.2 × 0.5');
      click(at('.m', 170, 260)); // clear
      loudness(20);
      expect(loudness(), lessThan(1e-4), reason: 'cleared');
      // Note 4: the same sine from a 16-point table and an interpolated one.
      // Without interpolation the table's points are held: many samples in a
      // row are equal, as a scope at one sample a point shows.
      click(at('.m', 380, 640)); // set 440 0.3
      double flat(int bank) {
        final scope = gateway.createObject(inst, '~scope', args: '1 512');
        gateway.connect(
          inst,
          fromHandleId: bank,
          outlet: 0,
          toHandleId: scope,
          inlet: 0,
        );
        final t = trace(scope, 20);
        gateway.deleteObject(inst, scope);
        return frac([
          for (var i = 0; i + 1 < t.max.length; i++) t.max[i + 1] == t.max[i],
        ]);
      }

      final coarse = at('~oscbank', 60, 700);
      final clean = at('~ioscbank', 240, 700);
      expect(flat(coarse), greaterThan(0.5), reason: 'a staircase');
      expect(flat(clean), lessThan(0.05), reason: 'interpolated');
      toggle(at('.t', 60, 640), true);
      expect(level(100), greaterThan(0.05), reason: 'the coarse sine');
      toggle(at('.t', 60, 640), false);
      toggle(at('.t', 240, 640), true);
      expect(level(100), greaterThan(0.05), reason: 'the clean sine');
      click(at('.m', 380, 700)); // tabpoints 4096
      expect(flat(coarse), lessThan(0.05), reason: 'the usual table');
    });

    test('adsr: attack, decay to half, release, the mute outlet, a '
        'retrigger dip, legato, no sustain, new times, a gate signal', () {
      open('adsr');
      expect(loudness(), lessThan(1e-4));
      final mute = at('.i', 260, 380);
      String muted() => gateway.guiValue(inst, mute);
      // Note 1.
      click(at('.m', 60, 140)); // 0.8
      var p = peaks(blockAt(400));
      final top = p.sublist(0, blockAt(30)).reduce(math.max);
      expect(argmax(p), lessThan(blockAt(20)), reason: 'a 10 ms attack');
      final sustain = mean(p.sublist(blockAt(200)));
      expect(sustain, closeTo(top / 2, 0.04 * top), reason: 'half');
      expect(double.parse(muted()), 0, reason: 'started from rest');
      click(at('.m', 170, 140)); // 0
      p = peaks(blockAt(500));
      expect(p[blockAt(200)], closeTo(top / 4, 0.05 * top), reason: 'release');
      expect(p.last, lessThan(1e-4));
      loudness(2);
      expect(double.parse(muted()), 1, reason: 'back at rest');
      // Note 2: a restart dips to 0 first; legato 1 does not.
      double dip() {
        click(at('.m', 60, 140)); // 0.8
        loudness(blockAt(300));
        click(at('.m', 60, 140)); // 0.8 again
        final d = peaks(6).reduce(math.min);
        click(at('.m', 170, 140)); // 0
        loudness(blockAt(600));
        return d;
      }

      expect(dip(), lessThan(0.4 * top), reason: 'ramps to 0');
      click(at('.m', 60, 200)); // legato 1
      expect(dip(), greaterThan(0.45 * top), reason: 'from where it is');
      click(at('.m', 170, 200)); // legato 0
      click(at('.m', 280, 200)); // maxsustain 0
      click(at('.m', 60, 140)); // 0.8
      p = peaks(blockAt(700));
      expect(p[blockAt(310)], closeTo(top / 4, 0.06 * top), reason: 'no hold');
      expect(p.last, lessThan(1e-4), reason: 'released on its own');
      click(at('.m', 400, 200)); // maxsustain -1
      // Note 3: a slow swell.
      click(at('.m', 60, 260)); // 300 50 1 1000
      click(at('.m', 60, 140)); // 0.8
      p = peaks(blockAt(400));
      expect(p[blockAt(150)], closeTo(top / 2, 0.06 * top), reason: 'slow');
      click(at('.m', 170, 140)); // 0
      loudness(blockAt(1200));
      click(at('.m', 190, 260)); // 10 100 0.5 400
      // Note 4: the gate signal starts a note twice a second.
      toggle(at('.t', 60, 660), true);
      p = peaks(blockAt(2000));
      expect(p.reduce(math.max), greaterThan(0.05));
      expect(onsets(p).length, inInclusiveRange(3, 5));
    });

    test('curve and ramp: straight and bent fades, two segments, stop, '
        'pause and resume, a bent one-shot decay', () {
      open('curve-ramp');
      expect(loudness(), lessThan(1e-4), reason: 'it starts at 0');
      final zero = at('.m', 390, 140);
      double halfway(double x) {
        click(zero);
        loudness(2);
        click(at('.m', x, 140));
        final p = peaks(blockAt(1100));
        return p[blockAt(500)] / p.last;
      }

      // Note 1.
      expect(halfway(60), closeTo(0.5, 0.04), reason: 'straight');
      final slow = halfway(170);
      final fast = halfway(280);
      expect(slow, lessThan(0.35), reason: 'starts slowly');
      expect(fast, greaterThan(0.65), reason: 'rises at once');
      final top = loudness(2);
      // Note 2: up in 50 ms, down over 800.
      final two = at('.m', 60, 200);
      click(zero);
      click(two);
      var p = peaks(blockAt(1000));
      expect(p[blockAt(50)], closeTo(top, 0.05 * top));
      expect(p.last, lessThan(1e-4));
      click(two);
      loudness(blockAt(300));
      click(at('.m', 230, 200)); // stop
      loudness(2);
      p = peaks(blockAt(1000));
      expect(p.last, closeTo(p.first, 0.02 * top), reason: 'held');
      click(two);
      loudness(blockAt(300));
      click(at('.m', 340, 200)); // pause
      loudness(2);
      p = peaks(blockAt(500));
      expect(p.last, closeTo(p.first, 0.02 * top), reason: 'paused');
      expect(p.last, greaterThan(0.1 * top));
      click(at('.m', 450, 200)); // resume
      p = peaks(blockAt(1000));
      expect(p.last, lessThan(1e-4), reason: 'carried on to the end');
      // Notes 3 and 4: a ~ramp from 1 to 0 over 300 ms on noise.
      final button = at('.b', 60, 600);
      double decay() {
        click(button);
        final p = peaks(blockAt(400));
        expect(p.last, lessThan(1e-4), reason: 'down to 0');
        return mean(p.sublist(blockAt(140), blockAt(160))) /
            mean(p.sublist(0, 4));
      }

      expect(decay(), closeTo(0.5, 0.12), reason: 'straight');
      click(at('.m', 200, 600)); // curve 0.8
      final bent = decay();
      click(at('.m', 310, 600)); // curve -0.8
      final other = decay();
      click(at('.m', 420, 600)); // curve 0
      expect(bent, greaterThan(0.8), reason: 'leaves slowly, drops late');
      expect(other, lessThan(0.3), reason: 'drops at once, trails off');
    });

    test('zigzag: a 320 ms loop, a point appended, half speed, backward, '
        'turned round, stopped', () {
      open('zigzag');
      expect(loudness(), lessThan(1e-4), reason: 'no points yet');
      // Played backward, the loop's attack is a drop: its onsets are those
      // of the peaks read back to front.
      double period(int blocks, {bool backward = false}) {
        final p = peaks(blocks);
        final o = onsets(backward ? p.reversed.toList() : p);
        expect(o.length, greaterThan(2));
        return (o.last - o.first) / (o.length - 1);
      }

      click(at('.m', 60, 140)); // 0 0 1 20 0.2 300
      expect(period(blockAt(2000)), closeTo(blockAt(320), 2));
      click(at('.m', 210, 140)); // append 0 400
      loudness(blockAt(800));
      expect(period(blockAt(4000)), closeTo(blockAt(720), 2));
      click(at('.m', 170, 200)); // 0.5
      expect(period(blockAt(6000)), closeTo(blockAt(1440), 4));
      click(at('.m', 280, 200)); // -1
      expect(period(blockAt(4000), backward: true), closeTo(blockAt(720), 2));
      click(at('.m', 60, 200)); // 1
      final index = at('~number', 200, 320);
      loudness(blockAt(300));
      expect(shown(index), inInclusiveRange(0, 3));
      click(at('.m', 440, 140)); // stop
      loudness(2);
      final p = peaks(blockAt(500));
      expect(p.last, closeTo(p.first, 0.01), reason: 'held');
    });

    test('snowfall: a glide up from 220 Hz at 0.25 a second, a new start '
        'for every particle', () {
      open('snowfall');
      expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
      toggle(at('.t', 60, 140), true);
      final phasor = at('~phasor', 60, 200);
      final pitch = at('~number', 200, 440);
      restart(phasor);
      loudness(blockAt(2000));
      expect(shown(pitch), closeTo(220 + 0.5 * 660, 25), reason: 'at 2 s');
      expect(loudness(), greaterThan(0.01));
      loudness(blockAt(1000));
      expect(shown(pitch), closeTo(220 + 0.75 * 660, 25), reason: 'at 3 s');
      // Note 2: every particle starts somewhere else.
      click(at('.m', 200, 140)); // initialdev 0.3 0
      final starts = <double>[];
      for (var i = 0; i < 4; i++) {
        restart(phasor);
        loudness(blockAt(300));
        starts.add(shown(pitch));
      }
      expect(
        starts.reduce(math.max) - starts.reduce(math.min),
        greaterThan(30),
      );
      for (final s in starts) {
        expect(s, inInclusiveRange(220, 880));
      }
    });
  });

  test(
    'every phasor rhythm and signal sequencing type has a tutorial (#580)',
    () {
      for (final type in [
        '~rate',
        '~subdiv',
        '~stepdiv',
        '~stepfun',
        '~swing',
        '~sync',
        '~twist',
        '~updown',
        '~count',
        '~seq',
        '~techno',
      ]) {
        expect(index.hasTutorial(type), isTrue, reason: type);
      }
    },
  );

  // Played the way the app plays a tutorial, as the oscillator group does:
  // mounted on master, one offline block at a time, listening on the master
  // meter's per-block peak. Most of these patches turn each ramp into a note
  // that dies away, so a rhythm is the blocks where the sound sets in again.
  group('phasor rhythm and sequencing tutorials (#580) sound the way their '
      'notes say', () {
    late int inst;
    late PatcherGraphSnapshot graph;
    // Blocks rendered so far, to line up onsets heard at different times.
    var now = 0;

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
            now++;
            return Channel.master.peakLinearPost();
          })(),
      ];
      if (!hold) return raw;
      return [
        for (var i = 0; i < raw.length; i++)
          i == 0 ? raw[0] : math.max(raw[i], raw[i - 1]),
      ];
    }

    double loudness([int blocks = 60]) => peaks(blocks).reduce(math.max);
    int blockAt(double ms) => (ms * 48 / System.blockSize).floor();
    double blocksPer(double ms) => ms * 48 / System.blockSize;

    // The blocks where the sound sets in again: rising past [rise] of the
    // loudest within 16 blocks of being below [quiet] of it. With [from],
    // counted from that block of [now].
    List<int> onsets(
      List<double> p, {
      int? from,
      double rise = 1 / 4,
      double quiet = 1 / 8,
    }) {
      final top = p.reduce(math.max);
      final start = now - p.length;
      return [
        for (var i = 16; i < p.length; i++)
          if (p[i] > top * rise &&
              p[i - 1] <= top * rise &&
              p.sublist(i - 16, i).reduce(math.min) < top * quiet)
            start + i - (from ?? start),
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

    void open(String slug) {
      inst = gateway.createInstance();
      gateway.parseJson(inst, jsonEncode(load(slug).payload.dump));
      graph = gateway.enumerate(inst);
      gateway.mountAsSource(inst);
      waitUntil(() => gateway.isSourceReady(inst), step: () => loudness(1));
      expect(gateway.isSourceReady(inst), isTrue, reason: '$slug mounted');
      loudness(20);
    }

    tearDown(() {
      gateway.disposeInstance(inst);
      loudness(20);
    });

    int at(String type, double x, double y) => graph.objects
        .firstWhere(
          (o) => o.type == type && o.position == Offset(x, y),
          orElse: () => throw StateError('no $type at ($x, $y)'),
        )
        .handleId;
    void click(int id) => gateway.sendBang(inst, id, 0);
    void toggle(int id, bool on) => gateway.sendInt(inst, id, 0, on ? 1 : 0);
    // Jumps a ~phasor to phase 0 at the next block.
    void restart(int phasor) => gateway.sendFloat(inst, phasor, 1, 0);
    double shown(int number) => gateway.readSignalNumber(inst, number)!.value;
    // The newest finished trace of a ~scope, after [blocks] more blocks.
    ({List<double> min, List<double> max}) trace(int scope, [int blocks = 30]) {
      loudness(blocks);
      final t = gateway.readScope(inst, scope)!;
      expect(t.isEmpty, isFalse, reason: 'the scope drew a trace');
      return (min: t.first.toList(), max: t.second.toList());
    }

    int wraps(List<double> xs) => [
      for (var i = 0; i + 1 < xs.length; i++)
        if (xs[i + 1] < xs[i] - 0.5) i,
    ].length;
    // A ~number box read every [ms] for [count] reads.
    List<double> watch(int number, int count, [double ms = 100]) => [
      for (var i = 0; i < count; i++)
        (() {
          loudness(blockAt(ms));
          return shown(number);
        })(),
    ];
    // A patch reaches each side of the master at √½ of its level.
    const panned = math.sqrt1_2;

    test('rate: four notes to the phasor\'s one, two, one over two, '
        'backwards, in step, one ramp at a time', () {
      open('rate');
      expect(loudness(), lessThan(1e-4), reason: 'both toggles start off');
      final high = at('.t', 250, 380);
      final low = at('.t', 590, 380);
      // The onsets of one voice alone, in blocks since the engine started.
      List<int> heard({required bool fast}) {
        toggle(high, fast);
        toggle(low, !fast);
        loudness(blockAt(100));
        return onsets(peaks(blockAt(4000)), from: 0);
      }

      // Every note a whole number of [ms] from every beat of the phasor.
      bool inStep(List<int> notes, List<int> beats, double ms) => notes.every(
        (n) => beats.every((b) {
          final k = (n - b) / blocksPer(ms);
          return (k - k.round()).abs() * blocksPer(ms) <= 2;
        }),
      );
      void expectInStep(double ms) {
        final beats = heard(fast: false);
        final notes = heard(fast: true);
        expect(beats.length, greaterThan(2));
        expect(notes.length, greaterThan(4));
        expect(inStep(notes, beats, ms), isTrue, reason: 'in step, $ms ms');
      }

      // Note 1: four high notes a second, four ramps on the scope, and the
      // phasor's own note on every fourth.
      toggle(high, true);
      expect(period(blockAt(2000)), closeTo(blocksPer(250), 1));
      final scope = at('~scope', 200, 520);
      expect(wraps(trace(scope, blockAt(1100)).max), inInclusiveRange(3, 4));
      expectInStep(250);
      // Note 2: two notes a second, one every two seconds, on the beat.
      click(at('.m', 310, 200)); // 0.5
      loudness(blockAt(1100));
      expect(period(blockAt(3000)), closeTo(blocksPer(500), 1));
      expectInStep(500);
      click(at('.m', 420, 200)); // 2
      loudness(blockAt(2100));
      toggle(low, false);
      toggle(high, true);
      expect(period(blockAt(7000)), closeTo(blocksPer(2000), 1));
      // -0.25: four ramps a second backwards, each note a swell.
      click(at('.m', 530, 200)); // -0.25
      loudness(blockAt(1100));
      final p = peaks(blockAt(1000));
      expect(
        [for (var i = 0; i + 1 < p.length; i++) p[i + 1] >= p[i] - 1e-3]
                .where((x) => x)
                .length /
            (p.length - 1),
        greaterThan(0.9),
        reason: 'rising',
      );
      // Note 3: sync 0 brings it back in step when the phasor wraps.
      click(at('.m', 200, 200)); // 0.25
      loudness(blockAt(1100));
      expectInStep(250);
      // With sync 2 a new multiplier only changes the speed. Backwards for
      // 8.5 ramps and forwards again leaves it half a ramp off the beat.
      final rate = at('~rate', 60, 260);
      gateway.sendMessage(inst, rate, 0, 'sync 2');
      click(at('.m', 530, 200)); // -0.25
      loudness(398);
      click(at('.m', 200, 200)); // 0.25
      final beats = heard(fast: false);
      final drifted = heard(fast: true);
      expect(
        drifted.every(
          (n) => beats.every((b) {
            final k = (n - b) / blocksPer(250);
            return (k - k.round()).abs() > 0.3;
          }),
        ),
        isTrue,
        reason: 'off the beat for good',
      );
      // sync 1 jumps back in step at once.
      gateway.sendMessage(inst, rate, 0, 'sync 1');
      click(at('.m', 310, 200)); // 0.5
      expectInStep(500);
      gateway.sendMessage(inst, rate, 0, 'sync 0');
      click(at('.m', 200, 200)); // 0.25
      loudness(blockAt(1100));
      // Note 4: oneshot 1 holds at the end of the ramp; reset plays one more
      // from the next wrap; oneshot 0 runs on.
      toggle(low, false);
      toggle(high, true);
      click(at('.m', 200, 140)); // oneshot 1
      loudness(blockAt(300));
      expect(loudness(blockAt(1000)), lessThan(1e-4), reason: 'held at 1');
      click(at('.m', 310, 140)); // reset
      expect(onsets(peaks(blockAt(3000))), hasLength(1), reason: 'one ramp');
      expect(loudness(), lessThan(1e-4));
      click(at('.m', 420, 140)); // oneshot 0
      loudness(blockAt(1100));
      expect(period(blockAt(2000)), closeTo(blocksPer(250), 1));
    });

    test('subdiv: four, three and eight steps, uneven lengths, skipped '
        'steps', () {
      open('subdiv');
      expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
      toggle(at('.t', 250, 500), true);
      final step = at('~number', 400, 320);
      // Note 1: four notes to each two-second cycle, numbered 0 to 3.
      expect(period(blockAt(4000)), closeTo(blocksPer(500), 1));
      expect(watch(step, 30).toSet(), {0, 1, 2, 3});
      expect(
        wraps(trace(at('~scope', 400, 400), blockAt(2100)).max),
        inInclusiveRange(3, 4),
      );
      click(at('.m', 310, 140)); // 3
      expect(period(blockAt(4000)), closeTo(blocksPer(2000 / 3), 1));
      click(at('.m', 420, 140)); // 8
      expect(period(blockAt(4000)), closeTo(blocksPer(250), 1));
      // Note 2: two short notes and a long one, numbered 0 to 2.
      click(at('.m', 200, 140)); // 4
      click(at('.m', 200, 200)); // pattern 1 1 2
      loudness(blockAt(2100));
      final g = gaps(onsets(peaks(blockAt(6000))));
      expect(g.length, greaterThan(4));
      for (final x in g) {
        expect(
          (x - blockAt(500)).abs() <= 1 || (x - blockAt(1000)).abs() <= 1,
          isTrue,
          reason: 'gap $x',
        );
      }
      expect(g.where((x) => x > blockAt(750)).length, closeTo(g.length / 3, 1));
      expect(watch(step, 30).toSet(), {0, 1, 2});
      click(at('.m', 350, 200)); // pattern
      loudness(blockAt(2100));
      expect(period(blockAt(4000)), closeTo(blocksPer(500), 1));
      // Note 3: the second step never plays, the fourth one time in two;
      // the step number stays on the first through the second.
      click(at('.m', 200, 260)); // prob 1 0 1 0.5
      restart(at('~phasor', 60, 140));
      loudness(1);
      final from = now - 1;
      // Sixteen cycles: the fourth step plays in some, not in all.
      final cycle = blocksPer(2000);
      final places = [
        for (final b in onsets(peaks(blockAt(32000)), from: from))
          (b % cycle) / cycle,
      ];
      int near(double y) => places.where((x) => (x - y).abs() < 0.02).length;
      expect(near(0.25), 0, reason: 'step 1 never plays');
      expect(near(0.5), inInclusiveRange(15, 16), reason: 'step 2 always');
      expect(near(0.75), inInclusiveRange(1, 15), reason: 'step 3 by chance');
      expect(watch(step, 40), isNot(contains(1)));
      click(at('.m', 350, 260)); // prob none
      loudness(blockAt(2100));
      expect(period(blockAt(4000)), closeTo(blocksPer(500), 1));
    });

    test('swing and twist: a swung pair, a dotted one, held to the wrap, '
        'eight steps that speed up and slow down', () {
      open('swing-twist');
      expect(loudness(), lessThan(1e-4), reason: 'both toggles start off');
      toggle(at('.t', 250, 320), true);
      // Note 1: two even notes a second, then a swung and a dotted pair.
      expect(period(blockAt(3000)), closeTo(blocksPer(500), 1));
      final phasor = at('~phasor', 60, 140);
      // The onsets in the first [ms] after the phasor starts a cycle.
      List<double> after(double ms) {
        restart(phasor);
        loudness(1);
        final from = now - 1;
        return [
          for (final o in onsets(peaks(blockAt(ms)), from: from))
            o * System.blockSize / 48,
        ];
      }

      for (final (x, share) in [(310.0, 0.66), (420.0, 0.75)]) {
        click(at('.m', x, 140));
        loudness(blockAt(1100));
        final o = after(2100);
        expect(o.where((t) => (t - 1000 * share).abs() < 10), hasLength(1));
        expect(o.where((t) => (t - 1000).abs() < 10), hasLength(1));
        expect(o.where((t) => (t - 500).abs() < 10), isEmpty);
      }
      // A ramp's 1-to-0 fall per cycle on the scope: the first of two.
      expect(
        wraps(trace(at('~scope', 440, 200), blockAt(1100)).max),
        inInclusiveRange(1, 2),
      );
      // Note 2: a new swing at once, or held back to the wrap. 300 ms into a
      // 0.75 cycle, 0.25 cuts the first ramp short without a new note: the
      // next one is the wrap, 700 ms on. With syncupdate 1 the 0.75 ramp
      // finishes first, 450 ms on.
      final swing = at('~swing', 60, 200);
      int firstAfterChange() {
        restart(phasor);
        loudness(blockAt(300));
        final from = now;
        gateway.sendFloat(inst, swing, 0, 0.25);
        final o = onsets(peaks(blockAt(1500)), from: from);
        expect(o, isNotEmpty);
        gateway.sendFloat(inst, swing, 0, 0.75);
        loudness(blockAt(2100));
        return o.first;
      }

      expect(firstAfterChange(), closeTo(blocksPer(700), 2));
      gateway.sendMessage(inst, swing, 0, 'syncupdate 1');
      expect(firstAfterChange(), closeTo(blocksPer(450), 2));
      toggle(at('.t', 250, 320), false);
      loudness(blockAt(100));
      // Note 3: eight even notes, then bunched late, then early.
      toggle(at('.t', 250, 720), true);
      expect(period(blockAt(4000)), closeTo(blocksPer(250), 1));
      final twistPhasor = at('~phasor', 60, 480);
      List<int> cycleGaps() {
        restart(twistPhasor);
        loudness(1);
        final from = now - 1;
        final o = onsets(peaks(blockAt(2050)), from: from);
        // Note 4: still eight notes a cycle, the first on the beat.
        expect(o.where((b) => b < blockAt(1950)), hasLength(7), reason: '$o');
        expect(o.last, closeTo(blocksPer(2000), 2), reason: 'on the next beat');
        return gaps(o);
      }

      click(at('.m', 310, 480)); // 0.5
      var g = cycleGaps();
      for (var i = 1; i < g.length - 1; i++) {
        expect(g[i], lessThan(g[i - 1]), reason: 'speeding up: $g');
      }
      final curve = trace(at('~scope', 440, 540), blockAt(2100)).max;
      expect(
        curve.where((v) => v < 0.5).length / curve.length,
        greaterThan(0.65),
        reason: 'a slow start',
      );
      click(at('.m', 420, 480)); // -0.5
      g = cycleGaps();
      for (var i = 2; i < g.length; i++) {
        expect(g[i], greaterThan(g[i - 1]), reason: 'slowing down: $g');
      }
    });

    test('stepdiv and stepfun: steps of their own length, glides between '
        'values, bent glides, steps that run free', () {
      open('stepdiv-stepfun');
      expect(loudness(), lessThan(1e-4), reason: 'both voices start off');
      toggle(at('.t', 250, 440), true);
      // Note 1: without a pattern, one step a cycle.
      expect(period(blockAt(7000)), closeTo(blocksPer(2000), 1));
      final phasor = at('~phasor', 60, 140);
      final step = at('~number', 200, 200);
      final hz = at('~number', 250, 320);
      // The onsets in a cycle, from the phasor's start, in ms.
      List<double> cycle() {
        restart(phasor);
        loudness(1);
        final from = now - 1;
        return [
          for (final o in onsets(peaks(blockAt(1980)), from: from))
            o * System.blockSize / 48,
        ];
      }

      // Notes 1 and 2: a half and two quarters; the pitch glides 330 to 220,
      // 220 to 440, 440 to 330.
      click(at('.m', 200, 140)); // pattern 2 1 1
      loudness(blockAt(2100));
      var o = cycle();
      expect(o, hasLength(2));
      expect(o[0], closeTo(1000, 10));
      expect(o[1], closeTo(1500, 10));
      restart(phasor);
      expect(watch(step, 19).toSet(), {0, 1, 2});
      restart(phasor);
      final glide = watch(hz, 19);
      // Step 0 (to 1000 ms) falls from 330 to 220, step 1 rises to 440,
      // step 2 falls to 330.
      final s0 = glide.sublist(1, 9), s1 = glide.sublist(11, 14);
      final s2 = glide.sublist(16, 19);
      for (final (part, lo, hi, up) in [
        (s0, 220.0, 330.0, false),
        (s1, 220.0, 440.0, true),
        (s2, 330.0, 440.0, false),
      ]) {
        for (var i = 0; i < part.length; i++) {
          expect(part[i], inInclusiveRange(lo - 2, hi + 2), reason: '$glide');
          if (i > 0) {
            expect(
              up ? part[i] >= part[i - 1] : part[i] <= part[i - 1],
              isTrue,
              reason: 'glide $glide',
            );
          }
        }
      }
      click(at('.m', 340, 140)); // pattern 1 1 2
      loudness(blockAt(2100));
      o = cycle();
      expect(o, hasLength(2));
      expect(o[0], closeTo(500, 10));
      expect(o[1], closeTo(1000, 10));
      // Note 3: bent glides hold the pitch, then slide late in the step.
      click(at('.m', 200, 140)); // pattern 2 1 1
      click(at('.m', 200, 260)); // curvepattern 0.9 0.9 0.9
      loudness(blockAt(2100));
      restart(phasor);
      final bent = watch(hz, 8);
      for (final v in bent.sublist(0, 4)) {
        expect(v, closeTo(330, 3), reason: 'held: $bent');
      }
      click(at('.m', 400, 260)); // curvepattern
      loudness(blockAt(2100));
      restart(phasor);
      final straight = watch(hz, 8);
      expect(straight[4], closeTo(330 - 110 * 0.45, 15), reason: '$straight');
      toggle(at('.t', 250, 440), false);
      loudness(blockAt(1000));
      // Note 4: free running, three notes once, over and over, then done.
      final button = at('.b', 60, 600);
      click(at('.m', 200, 600)); // pattern 100 100 200
      click(button);
      final once = peaks(blockAt(1000));
      final notes = onsets([...List.filled(16, 0.0), ...once]);
      expect(notes, hasLength(3), reason: 'three notes');
      expect(gaps(notes), [
        closeTo(blocksPer(100), 2),
        closeTo(blocksPer(100), 2),
      ]);
      expect(once.sublist(blockAt(450)).reduce(math.max), lessThan(1e-4));
      click(at('.m', 380, 600)); // loop 1
      expect(loudness(blockAt(500)), lessThan(1e-4), reason: 'waits');
      click(button);
      final g = gaps(onsets(peaks(blockAt(2000))));
      expect(g.length, greaterThan(8));
      for (final x in g) {
        expect(
          (x - blocksPer(100)).abs() <= 2 || (x - blocksPer(200)).abs() <= 2,
          isTrue,
          reason: 'gap $x',
        );
      }
      expect(
        g.where((x) => x > blocksPer(150)).length,
        closeTo(g.length / 3, 1),
        reason: 'a round of 400 ms',
      );
      click(at('.m', 490, 600)); // loop 0
      loudness(blockAt(450));
      expect(loudness(blockAt(1000)), lessThan(1e-4), reason: 'done');
    });

    test('updown: short edges at any speed, slow edges that never jump, a '
        'gate fading a drone', () {
      open('updown');
      expect(loudness(), lessThan(1e-4), reason: 'both toggles start off');
      toggle(at('.t', 200, 320), true);
      // Note 1: four notes a second, then twelve, as loud.
      expect(period(blockAt(2000), sharp: true), closeTo(blocksPer(250), 1));
      final full = loudness(100);
      expect(full, closeTo(0.1 * panned, 0.01));
      final env = trace(at('~scope', 330, 260), blockAt(1100));
      expect(env.max.reduce(math.max), closeTo(1, 0.01));
      expect(env.min.reduce(math.min), lessThan(0.1), reason: 'the edges');
      click(at('.m', 420, 140)); // 12
      expect(
        period(blockAt(1000), sharp: true),
        closeTo(blocksPer(1000 / 12), 1),
      );
      expect(loudness(100), closeTo(full, 0.05 * full));
      // Note 2: slow edges; too slow for a note of 83 ms, so it is quiet.
      click(at('.m', 310, 200)); // down 200
      click(at('.m', 420, 200)); // up 100
      loudness(blockAt(500));
      expect(loudness(100), closeTo(0.27 * full, 0.05 * full));
      click(at('.m', 310, 140)); // 4
      loudness(blockAt(500));
      expect(loudness(100), closeTo(0.82 * full, 0.05 * full));
      click(at('.m', 200, 200)); // down 10
      click(at('.m', 530, 200)); // up 5
      loudness(blockAt(500));
      expect(loudness(100), closeTo(full, 0.03 * full));
      toggle(at('.t', 200, 320), false);
      loudness(blockAt(200));
      // Note 3: the gate fades in over 200 ms, out over a second.
      final gate = at('.t', 60, 480);
      toggle(gate, true);
      var p = peaks(blockAt(400));
      expect(p[blockAt(100)], closeTo(full / 2, 0.1 * full));
      expect(p.last, closeTo(full, 0.02 * full));
      toggle(gate, false);
      p = peaks(blockAt(1200));
      expect(p[blockAt(500)], closeTo(full / 2, 0.1 * full));
      expect(p.last, lessThan(1e-4));
    });

    test('sync: a tempo by bpm, an int ignored, taps, a domain clock that '
        'starts, slows and stops it', () {
      open('sync');
      expect(loudness(), lessThan(1e-4), reason: 'both toggles start off');
      final reported = at('.f', 440, 320);
      double tempo(int id) => double.parse(gateway.guiValue(inst, id));
      // Note 1: two notes a second; bpm 90 and bpm 140.
      toggle(at('.t', 250, 320), true);
      expect(period(blockAt(3000)), closeTo(blocksPer(500), 1));
      click(at('.m', 200, 140)); // bpm 90
      loudness(blockAt(500));
      expect(period(blockAt(3000)), closeTo(blocksPer(60000 / 90), 1));
      expect(tempo(reported), 90);
      click(at('.m', 310, 140)); // bpm 140
      loudness(blockAt(500));
      expect(period(blockAt(3000)), closeTo(blocksPer(60000 / 140), 1));
      expect(tempo(reported), 140);
      // An int is a MIDI byte, not a tempo.
      final sync = at('~sync', 60, 200);
      gateway.sendInt(inst, sync, 0, 90);
      loudness(blockAt(500));
      expect(tempo(reported), 140);
      expect(period(blockAt(3000)), closeTo(blocksPer(60000 / 140), 1));
      // Note 2: taps 600 ms apart set 100 BPM from the third.
      final tap = at('.b', 60, 140);
      for (var i = 0; i < 4; i++) {
        click(tap);
        loudness(blockAt(600));
        if (i == 1) expect(tempo(reported), 140, reason: 'two taps');
      }
      expect(tempo(reported), closeTo(100, 1));
      expect(period(blockAt(3000)), closeTo(blocksPer(600), 1));
      toggle(at('.t', 250, 320), false);
      loudness(blockAt(200));
      // Note 4: the domain clock, stopped as the patch opened.
      final ramp = at('~number', 330, 620);
      final held = watch(ramp, 5);
      expect(held.toSet(), hasLength(1), reason: 'the clock is stopped');
      click(at('.m', 310, 480)); // 120, in case an earlier run left it at 90
      final clock = at('.t', 60, 480);
      toggle(clock, true);
      expect(period(blockAt(3000)), closeTo(blocksPer(500), 1));
      click(at('.m', 200, 480)); // 90
      loudness(blockAt(1000));
      expect(period(blockAt(3000)), closeTo(blocksPer(60000 / 90), 1));
      expect(tempo(at('.f', 440, 740)), 90);
      // A tempo of its own is ignored: the clock decides.
      gateway.sendMessage(inst, at('~sync', 60, 620), 0, 'bpm 200');
      loudness(blockAt(200));
      expect(period(blockAt(3000)), closeTo(blocksPer(60000 / 90), 1));
      toggle(clock, false);
      loudness(blockAt(300));
      expect(loudness(), lessThan(1e-4));
      final stopped = watch(ramp, 5);
      expect(stopped.toSet(), hasLength(1), reason: 'the ramp stands still');
      click(at('.m', 310, 480)); // 120
    });

    test('count: one a sample, stop, a new initial value, a loop as a tone '
        'of the sample rate over the limit', () {
      open('count');
      final count = at('~number', 60, 260);
      expect(watch(count, 3), [0, 0, 0], reason: 'waits at 0');
      // Note 1: 48000 a second at 48 kHz.
      click(at('.b', 60, 140));
      loudness(blockAt(300));
      final a = shown(count);
      loudness(blockAt(1000));
      expect(shown(count) - a, closeTo(48000, 200));
      click(at('.m', 200, 140)); // stop
      expect(watch(count, 2), [0, 0], reason: 'back to 0');
      click(at('.m', 310, 140)); // 1000
      loudness(blockAt(300));
      expect(shown(count), greaterThan(1000 + 4800));
      click(at('.m', 200, 140)); // stop
      expect(watch(count, 2), [1000, 1000]);
      click(at('.b', 60, 140));
      loudness(blockAt(300));
      expect(shown(count), greaterThan(1000 + 4800));
      // Note 2: 0 to 99 over and over, 480 rounds a second, as a tone.
      expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
      toggle(at('.t', 60, 380), true);
      expect(loudness(), closeTo(0.1 * panned, 0.002));
      final rounds = at('~number', 200, 500);
      double perSecond() {
        loudness(blockAt(200));
        final r = shown(rounds);
        loudness(blockAt(1000));
        return shown(rounds) - r;
      }

      expect(perSecond(), closeTo(480, 3));
      final t = trace(at('~scope', 330, 440));
      expect(wraps(t.max), inInclusiveRange(2, 3), reason: 'ramps of 100');
      expect(t.max.reduce(math.max), lessThan(1));
      // Note 3: 120 samples a round, 400 a second.
      click(at('.m', 310, 380)); // 120
      expect(perSecond(), closeTo(400, 3));
      expect(loudness(), closeTo(0.1 * panned, 0.002));
    });

    test('seq: three notes on the cycle, stopped, recorded over, the state, '
        'cleared, another sequence', () {
      open('sig-seq');
      final note = at('.i', 60, 380);
      final state = at('.m', 330, 380);
      String shownState() {
        click(at('.m', 200, 320)); // bang
        loudness(2);
        return gateway.guiValue(inst, state);
      }

      // The notes the number box shows, each with the block it arrived in.
      List<(int, int)> played(double ms) {
        final out = <(int, int)>[];
        for (var i = 0; i < blockAt(ms); i++) {
          loudness(1);
          final n = int.parse(gateway.guiValue(inst, note));
          if (out.isEmpty || out.last.$1 != n) out.add((n, now));
        }
        return out;
      }

      toggle(at('.t', 200, 620), true);
      expect(loudness(), lessThan(1e-4), reason: 'no events yet');
      // Note 1: C, G and E at 0, 0.5 and 0.75 of each second.
      for (final x in [200.0, 330.0, 460.0]) {
        click(at('.m', x, 140));
      }
      click(at('.m', 200, 200)); // play 1
      var heard = played(3000).skip(1).toList();
      expect(heard.length, greaterThan(6));
      const order = [60, 67, 64];
      final first = order.indexOf(heard.first.$1);
      for (var i = 0; i < heard.length; i++) {
        expect(heard[i].$1, order[(first + i) % 3]);
        if (i == 0) continue;
        final gap = (heard[i].$2 - heard[i - 1].$2) / blocksPer(1000);
        expect(gap, closeTo(const [0.25, 0.5, 0.25][(first + i) % 3], 0.01));
      }
      expect(loudness(), greaterThan(0.02));
      expect(shownState(), '0 1 0 0 3 3');
      // Note 2: play 0 stops sending; the last note fades.
      click(at('.m', 310, 200)); // play 0
      loudness(blockAt(500));
      expect(played(1500), hasLength(1));
      expect(loudness(), lessThan(1e-4));
      // Note 3: 72 overdubbed while it plays comes round again.
      click(at('.m', 200, 200)); // play 1
      click(at('.m', 200, 260)); // overdub 1
      loudness(blockAt(130));
      click(at('.m', 460, 260)); // 72
      loudness(blockAt(200));
      click(at('.m', 330, 260)); // overdub 0
      expect(shownState(), '0 1 0 0 4 4');
      heard = played(2100);
      expect(heard.where((n) => n.$1 == 72), hasLength(2));
      // Note 4: clear empties the sequence; seq 1 picks another.
      click(at('.m', 420, 200)); // clear
      expect(shownState(), '0 1 0 0 0 0');
      gateway.sendMessage(inst, at('~seq', 60, 320), 0, 'seq 1');
      expect(shownState(), startsWith('1 1 0 0 0'));
    });

    test('techno: set up on load, four sharp steps, a quick decay, an '
        'accent, a glide, swing', () {
      open('techno');
      final phasor = at('~phasor', 60, 280);
      final pitch = at('~number', 200, 400);
      final position = at('~number', 200, 460);
      final scope = at('~scope', 330, 460);
      // Note 1: loadbang set four steps with sharp attacks: four rises to 1
      // a second on the scope.
      int attacks(List<double> e) => [
        for (var i = 1; i < e.length; i++)
          if (e[i] > 0.95 && e[i - 1] <= 0.95) i,
      ].length;
      var e = trace(scope, blockAt(1100)).max;
      expect(attacks(e), inInclusiveRange(3, 4));
      expect(e.reduce(math.min), lessThan(0.5));
      // Note 2: silent until the toggle; the pitch and the position.
      expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
      toggle(at('.t', 200, 520), true);
      expect(loudness(), greaterThan(0.02));
      restart(phasor);
      final steps = watch(position, 9);
      for (var i = 0; i < steps.length; i++) {
        expect(steps[i], closeTo(0.4 * (i + 1), 0.45), reason: '$steps');
      }
      restart(phasor);
      expect(watch(pitch, 9).toSet(), {110, 220, 165, 330});
      // The loudest block of each quarter second, from the phasor's start.
      List<double> stepPeaks() {
        restart(phasor);
        loudness(1);
        final p = peaks(blockAt(1000));
        final q = blocksPer(250);
        // The first half of each step: the next step's attack rises late.
        return [
          for (var s = 0; s < 4; s++)
            p
                .sublist((s * q).round(), ((s + 0.5) * q).round())
                .reduce(math.max),
        ];
      }

      final even = stepPeaks();
      // Note 3: step 1 dies away sooner, step 2 starts at 0.3.
      click(at('.m', 200, 280)); // decay 1 4
      loudness(blockAt(1100));
      e = trace(scope, blockAt(1100)).max;
      expect(e.reduce(math.min), lessThan(0.1), reason: 'a quick decay');
      click(at('.m', 310, 280)); // amplitude 2 0.3
      loudness(blockAt(1100));
      final accent = stepPeaks();
      expect(accent[2] / even[2], lessThan(0.6), reason: '$accent / $even');
      expect(accent[0] / even[0], closeTo(1, 0.1));
      // A glide from 165 to 330 over step 3.
      click(at('.m', 460, 280)); // curve 3 1
      loudness(blockAt(1100));
      restart(phasor);
      loudness(blockAt(900));
      expect(shown(pitch), inExclusiveRange(180, 320), reason: 'gliding');
      // Note 4: swung pairs: step 1 starts two thirds of the way through the
      // first pair, then evenly again.
      // Where step 1 starts, in ms: its loudest block in the first pair.
      double stepOneStarts() {
        restart(phasor);
        loudness(1);
        final p = peaks(blockAt(450));
        final from = blockAt(150);
        var best = from;
        for (var i = from; i < p.length; i++) {
          if (p[i] > p[best]) best = i;
        }
        return (best + 1) * System.blockSize / 48;
      }

      expect(stepOneStarts(), closeTo(250, 10));
      click(at('.m', 200, 340)); // repeatpos 0.66
      loudness(blockAt(1100));
      expect(stepOneStarts(), closeTo(330, 10));
      click(at('.m', 340, 340)); // repeatpos 0.5
      loudness(blockAt(1100));
      expect(stepOneStarts(), closeTo(250, 10));
    });
  });

  test('every filter type libYSE 3.2 added has a tutorial (#581)', () {
    for (final type in [
      '~onepole',
      '~lores',
      '~reson',
      '~svf',
      '~biquad',
      '~cascade',
      '~allpass',
      '~fffb',
      '~hilbert',
      '~freqshift',
      '~phaseshift',
      '~cross',
      '~deltaclip',
      '~rampsmooth',
      '~slide',
      '~sah',
      '~sash',
      '~stash',
      '~filtercoeff',
      '~filtergraph',
      '~zplane',
      '.filterdesign',
      '.filterdetail',
    ]) {
      expect(index.hasTutorial(type), isTrue, reason: type);
    }
  });

  // Played the way the app plays a tutorial, as the delay group does: mounted
  // on master, one offline block at a time, listening on the master meter's
  // per-block peak. What a filter does to a spectrum is read off the
  // tutorials' own ~spectroscope, ~plot, ~number and list boxes, the way a
  // user sees it.
  group('filter tutorials (#581) sound the way their notes say', () {
    late int inst;
    late PatcherGraphSnapshot graph;

    List<double> peaks(int blocks) => [
      for (var i = 0; i < blocks; i++)
        (() {
          System.instance
            ..renderOffline(1)
            ..update();
          return Channel.master.peakLinearPost();
        })(),
    ];
    double loudness([int blocks = 60]) => peaks(blocks).reduce(math.max);
    double mean(List<double> p) => p.reduce((a, b) => a + b) / p.length;
    double level([int blocks = 400]) {
      loudness(20);
      return mean(peaks(blocks));
    }

    int blockAt(double ms) => (ms * 48 / System.blockSize).floor();

    void open(String slug) {
      inst = gateway.createInstance();
      gateway.parseJson(inst, jsonEncode(load(slug).payload.dump));
      graph = gateway.enumerate(inst);
      gateway.mountAsSource(inst);
      waitUntil(() => gateway.isSourceReady(inst), step: () => loudness(1));
      expect(gateway.isSourceReady(inst), isTrue, reason: '$slug mounted');
      loudness(20);
    }

    tearDown(() {
      gateway.disposeInstance(inst);
      loudness(20);
    });

    int at(String type, double x, double y) => graph.objects
        .firstWhere(
          (o) => o.type == type && o.position == Offset(x, y),
          orElse: () => throw StateError('no $type at ($x, $y)'),
        )
        .handleId;
    void click(int id) => gateway.sendBang(inst, id, 0);
    void toggle(int id, bool on) => gateway.sendInt(inst, id, 0, on ? 1 : 0);
    double shown(int number) => gateway.readSignalNumber(inst, number)!.value;
    List<double> numbers(int list) => [
      for (final w in gateway.guiValue(inst, list).trim().split(' '))
        double.parse(w),
    ];

    // A ~spectroscope's frame (4096 points at 48 kHz, so a bin is 11.7 Hz
    // wide) after [blocks] more blocks: the mean of [frames] frames 40 blocks
    // apart, each from samples of its own, so the spectrum of noise settles.
    List<double> spectrum(int scope, [int blocks = 100, int frames = 8]) {
      loudness(blocks);
      List<double>? sum;
      for (var i = 0; i < frames; i++) {
        if (i > 0) loudness(40);
        final f = gateway.readSpectrum(inst, scope)!;
        expect(f.bins, isNotEmpty, reason: 'the spectroscope drew a frame');
        sum = [
          for (var j = 0; j < f.bins.length; j++) (sum?[j] ?? 0) + f.bins[j],
        ];
      }
      return [for (final v in sum!) v / frames];
    }

    int bin(double hz) => (hz * 4096 / 48000).round();
    // The mean level of a spectrum between [lo] and [hi] Hz, in dB.
    double band(List<double> s, double lo, double hi) {
      final b = s.sublist(bin(lo), bin(hi) + 1);
      return 20 * math.log(mean(b)) / math.ln10;
    }

    // The level of a spectrum at [hz], the loudest bin within two, in dB.
    double dbAt(List<double> s, double hz) {
      final j = bin(hz);
      return 20 *
          math.log(s.sublist(j - 2, j + 3).reduce(math.max)) /
          math.ln10;
    }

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

    test('onepole and lores: highs rolled off up to a quarter of the rate, '
        'a resonant peak that leaves the bass alone', () {
      open('onepole-lores');
      expect(loudness(), lessThan(1e-4), reason: 'both toggles start off');
      // Notes 1 and 2: the lower the cutoff, the duller and quieter.
      toggle(at('.t', 60, 140), true);
      final spec = at('~spectroscope', 380, 200);
      final levels = <double>[];
      for (final x in [200.0, 310.0, 420.0, 530.0]) {
        click(at('.m', x, 140)); // 200, 1000, 5000, 12000 Hz
        levels.add(level(200));
      }
      for (var i = 0; i + 1 < levels.length; i++) {
        expect(levels[i + 1], greaterThan(levels[i]), reason: '$levels');
      }
      var s = spectrum(spec);
      expect(
        (band(s, 9000, 11000) - band(s, 900, 1100)).abs(),
        lessThan(3),
        reason: 'flat at 12000 Hz',
      );
      click(at('.m', 310, 140)); // 1000
      s = spectrum(spec);
      expect(
        band(s, 4500, 5500) - band(s, 9000, 11000),
        closeTo(6, 2),
        reason: 'half as loud an octave higher',
      );
      expect(band(s, 9000, 11000), lessThan(band(s, 80, 120) - 15));
      // Note 2: linear reads 0-1 up to a quarter of the rate.
      final onepole = at('~onepole', 60, 260);
      gateway.sendMessage(inst, onepole, 1, 'linear');
      gateway.sendFloat(inst, onepole, 1, 1);
      expect(level(200), closeTo(levels.last, 0.05 * levels.last));
      gateway.sendMessage(inst, onepole, 1, 'hz');
      gateway.sendFloat(inst, onepole, 1, 200);
      expect(level(200), closeTo(levels.first, 0.1 * levels.first));
      toggle(at('.t', 60, 140), false);
      // Notes 3 and 4: the harmonic nearest the cutoff stands up with the
      // resonance; the fundamental does not move.
      toggle(at('.t', 60, 540), true);
      final spec2 = at('~spectroscope', 380, 660);
      for (final (x, harmonic) in [(200.0, 3), (310.0, 7), (420.0, 18)]) {
        click(at('.m', x, 540)); // 300, 800, 2000 Hz
        click(at('.m', 200, 600)); // resonance 0
        final flat = spectrum(spec2);
        click(at('.m', 420, 600)); // 0.95
        final ringing = spectrum(spec2);
        final near = 110.0 * harmonic;
        expect(
          dbAt(ringing, near) - dbAt(flat, near),
          greaterThan(14),
          reason: 'a peak at $near Hz',
        );
        expect(
          (dbAt(ringing, 110) - dbAt(flat, 110)).abs(),
          lessThan(1.5),
          reason: 'the bass keeps its level at $near Hz',
        );
      }
      expect(loudness(), lessThan(0.5), reason: 'loud, not clipping');
    });

    test('reson and svf: a peak of the same height at any Q, four outputs '
        'from one filter', () {
      open('reson-svf');
      expect(loudness(), lessThan(1e-4), reason: 'both halves start off');
      toggle(at('.t', 60, 140), true);
      final spec = at('~spectroscope', 380, 260);
      // Notes 1 and 2: the center stays at the level of the input; the band
      // narrows, and the whole gets quieter.
      for (final (x, hz) in [(200.0, 400.0), (310.0, 700.0), (420.0, 1500.0)]) {
        click(at('.m', x, 140));
        click(at('.m', 200, 200)); // Q 3
        final wide = spectrum(spec);
        final wideLevel = level(200);
        click(at('.m', 310, 200)); // Q 30
        final narrow = spectrum(spec);
        final narrowLevel = level(200);
        // At 400 Hz a Q of 30 is narrower than a bin of the spectroscope.
        if (hz > 500) {
          expect(
            dbAt(narrow, hz),
            closeTo(dbAt(wide, hz), 2.5),
            reason: 'the same height at $hz Hz',
          );
        }
        expect(
          band(narrow, hz / 2 - 20, hz / 2 + 20),
          lessThan(band(wide, hz / 2 - 20, hz / 2 + 20) - 12),
          reason: 'narrower at $hz Hz',
        );
        expect(narrowLevel, lessThan(wideLevel / 2));
        expect(peakHz(narrow), closeTo(hz, 25), reason: 'centered on $hz');
      }
      click(at('.m', 420, 200)); // Q 100
      expect(level(200), greaterThan(1e-3), reason: 'quiet but there');
      toggle(at('.t', 60, 140), false);
      loudness(40);
      // Notes 3 and 4: each toggle lets one outlet through.
      final spec2 = at('~spectroscope', 380, 900);
      final outlets = [
        for (var k = 0; k < 4; k++) at('.t', 60.0 + 110 * k, 720),
      ];
      expect(loudness(), lessThan(1e-4), reason: 'every outlet starts off');
      List<double> only(int k) {
        toggle(outlets[k], true);
        final s = spectrum(spec2);
        toggle(outlets[k], false);
        return s;
      }

      var lp = only(0), hp = only(1), bp = only(2), notch = only(3);
      expect(dbAt(lp, 110) - dbAt(hp, 110), greaterThan(25), reason: 'bass');
      expect(
        dbAt(hp, 2200) - dbAt(lp, 2200),
        greaterThan(15),
        reason: 'treble',
      );
      expect(
        dbAt(notch, 770),
        lessThan(dbAt(lp, 770) - 15),
        reason: 'the notch at 800 Hz',
      );
      expect(dbAt(notch, 110), closeTo(dbAt(lp, 110), 1));
      // Note 5: the lowpass and the highpass add up to the notch.
      toggle(outlets[0], true);
      toggle(outlets[1], true);
      final sum = spectrum(spec2);
      toggle(outlets[0], false);
      toggle(outlets[1], false);
      for (final h in [1, 3, 7, 12, 20]) {
        expect(dbAt(sum, 110.0 * h), closeTo(dbAt(notch, 110.0 * h), 1.5));
      }
      // Note 4: at 0.9 the three ring at 800 Hz; the notch does not.
      click(at('.m', 420, 600)); // 0.9
      lp = only(0);
      hp = only(1);
      bp = only(2);
      notch = only(3);
      for (final s in [lp, hp, bp]) {
        expect(dbAt(s, 770), greaterThan(dbAt(s, 1320) + 6));
      }
      expect(dbAt(notch, 770), lessThan(dbAt(lp, 770) - 15));
      expect(dbAt(bp, 770), greaterThan(dbAt(bp, 110) + 10));
      click(at('.m', 420, 540)); // 2000
      bp = only(2);
      expect(peakHz(bp, 5000), closeTo(1980, 60), reason: 'moved up');
    });

    test('biquad and filtercoeff: silent until a list, a lowpass and a '
        'highpass by hand, a sine from stoke, a sweeping resonance', () {
      open('biquad-filtercoeff');
      expect(loudness(), lessThan(1e-4));
      // Note 1: all five at 0 pass nothing.
      toggle(at('.t', 60, 140), true);
      expect(loudness(100), lessThan(1e-4), reason: 'no coefficients yet');
      final spec = at('~spectroscope', 380, 260);
      click(at('.m', 200, 140)); // the lowpass
      var s = spectrum(spec);
      expect(band(s, 3800, 4200), lessThan(band(s, 400, 600) - 20));
      final lowLevel = level(200);
      click(at('.m', 200, 200)); // the highpass
      s = spectrum(spec);
      expect(band(s, 150, 250), lessThan(band(s, 3800, 4200) - 20));
      expect(level(200), greaterThan(3 * lowLevel), reason: 'brighter');
      toggle(at('.t', 60, 140), false);
      loudness(20);
      // Note 3: stoke starts a 440 Hz sine of 0.2 that does not die away;
      // clear stops it.
      expect(loudness(), lessThan(1e-4));
      click(at('.m', 60, 540)); // stoke 0.0115 0
      loudness(2);
      final ring = peaks(blockAt(5000));
      expect(ring.first, closeTo(0.2 * math.sqrt1_2, 0.005));
      expect(ring.last, closeTo(ring.first, 0.002), reason: 'for ever');
      final scope = gateway.readScope(inst, at('~scope', 380, 560))!;
      expect(scope.second.reduce(math.max), closeTo(0.2, 0.005));
      click(at('.m', 240, 540)); // clear
      loudness(2);
      expect(loudness(), lessThan(1e-4), reason: 'cleared');
      // Notes 4 and 5: the resonance follows the ~phasor from 300 Hz up to
      // 2300 Hz; a resonant peak is louder at a higher Q, a bandpass quieter.
      toggle(at('.t', 60, 760), true);
      final spec3 = at('~spectroscope', 380, 1080);
      final phasor = at('~phasor', 60, 820);
      click(at('.m', 420, 820)); // Q 20
      for (final (ms, hz) in [(1000.0, 700.0), (2500.0, 1300.0)]) {
        gateway.sendFloat(inst, phasor, 1, 0); // from the start
        expect(
          peakHz(spectrum(spec3, blockAt(ms), 1), 5000),
          closeTo(hz, 80),
          reason: '$ms ms into the sweep',
        );
      }

      double sweepLevel() => level(blockAt(5000));
      final q20 = sweepLevel();
      click(at('.m', 200, 820)); // Q 2
      final q2 = sweepLevel();
      expect(q20, greaterThan(q2), reason: 'resonant rings louder');
      click(at('.m', 420, 760)); // bandpass
      final bp2 = sweepLevel();
      click(at('.m', 420, 820)); // Q 20
      expect(sweepLevel(), lessThan(bp2 / 2), reason: 'bandpass gets quieter');
      expect(q20, lessThan(0.5), reason: 'loud, not clipping');
    });

    test('cascade, filterdesign and filterdetail: a designed band on load, '
        'the plot, order and topology, cleared before each design', () {
      open('cascade-filterdesign');
      expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
      final spec = at('~spectroscope', 440, 500);
      final plot = at('~plot', 200, 500);
      final count = at('.i', 500, 440);
      int counted() => int.parse(gateway.guiValue(inst, count));
      List<double> magnitude() {
        loudness(5);
        final f = gateway.readPlot(inst, plot)!;
        expect(f.points, 32);
        expect(f.subplots.single.range.start, 0);
        expect(f.subplots.single.range.end, closeTo(1.2, 1e-6));
        return f.subplots.single.values.take(32).toList();
      }

      // Note 1: three sections of a bandpass from 400 to 1200 Hz.
      expect(counted(), 15);
      toggle(at('.t', 60, 140), true);
      var s = spectrum(spec);
      expect(band(s, 650, 750), greaterThan(band(s, 80, 120) + 40));
      expect(band(s, 650, 750), greaterThan(band(s, 2800, 3200) + 30));
      // Note 2: the plot; 93.75 Hz a point.
      var m = magnitude();
      expect(m[7], closeTo(1, 0.02), reason: '656 Hz, in the band');
      expect(m[1], lessThan(0.01), reason: '94 Hz');
      expect(m[31], lessThan(0.05), reason: '2900 Hz');
      var loudest = 0.0;
      void listen() => loudest = math.max(loudest, loudness(40));
      click(at('.m', 200, 140)); // response lowpass
      listen();
      s = spectrum(spec);
      expect(band(s, 1400, 1600), lessThan(band(s, 80, 120) - 60));
      m = magnitude();
      expect(m[2], closeTo(1, 0.02));
      expect(m[8], lessThan(0.05), reason: 'past 400 Hz');
      expect(counted(), 15);
      // Note 3: order 8, four sections, steeper; Chebyshev steeper still,
      // with a ripple.
      final butter = magnitude()[5];
      click(at('.m', 310, 200)); // order 8
      listen();
      expect(counted(), 20);
      final eight = magnitude();
      expect(eight[5], lessThan(butter), reason: 'steeper');
      click(at('.m', 400, 260)); // topology chebyshev-1
      listen();
      final cheby = magnitude();
      expect(cheby[5], lessThan(eight[5] / 2), reason: 'steeper still');
      expect(
        cheby.sublist(0, 5).reduce(math.min),
        lessThan(0.93),
        reason: 'a ripple',
      );
      expect(cheby.sublist(0, 5).reduce(math.max), greaterThan(0.97));
      // Note 4: cleared first, nothing blows up switching design.
      click(at('.m', 360, 140)); // response highpass
      listen();
      s = spectrum(spec);
      expect(band(s, 80, 120), lessThan(band(s, 1400, 1600) - 60));
      click(at('.m', 200, 260)); // topology butterworth
      listen();
      final flat = magnitude().sublist(10);
      expect(flat.reduce(math.min), greaterThan(0.98), reason: 'flat again');
      click(at('.m', 200, 200)); // order 2
      listen();
      expect(counted(), 5);
      click(at('.m', 200, 140)); // response lowpass
      listen();
      click(at('.m', 520, 140)); // response bandpass
      listen();
      expect(loudest, lessThan(0.5), reason: 'no design blew up');
      click(at('.m', 420, 200)); // bypass 1
      s = spectrum(spec);
      expect(
        (band(s, 80, 120) - band(s, 9000, 11000)).abs(),
        lessThan(4),
        reason: 'unfiltered',
      );
      click(at('.m', 530, 200)); // bypass 0
      s = spectrum(spec);
      expect(band(s, 9000, 11000), lessThan(band(s, 650, 750) - 15));
    });

    test('filtergraph and zplane: a bell set by a message, dragged, its gain '
        'queried, its poles and zeroes dragged', () {
      open('filtergraph-zplane');
      expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
      final eq = at('~filtergraph', 60, 260);
      final plane = at('~zplane', 60, 460);
      final spec = at('~spectroscope', 380, 680);
      final query = at('.l', 380, 260);
      final zeroes = at('.l', 260, 470);
      final poles = at('.l', 260, 530);
      double radius(List<double> roots) =>
          math.sqrt(roots[0] * roots[0] + roots[1] * roots[1]);
      double hz(List<double> roots) =>
          math.atan2(roots[1], roots[0]) * 48000 / (2 * math.pi);
      // What the editors send for a drag step (issue #485): the band made
      // the edited one, its settings set silently, then a bang; a root moved
      // with its own message.
      void drag(FilterGraphEdit edit) {
        gateway
          ..sendMessage(inst, eq, 0, 'setfilter ${edit.band}')
          ..sendMessage(inst, eq, 0, edit.message)
          ..sendBang(inst, eq, 0);
      }

      FilterGraphState bands() =>
          FilterGraphState.parse(gateway.guiValue(inst, eq))!;
      // Note 1: the bell at 1 kHz from .loadbang, drawn as a handle at 4.
      toggle(at('.t', 60, 140), true);
      var s = spectrum(spec);
      expect(band(s, 950, 1050), greaterThan(band(s, 450, 550) + 8));
      expect(peakHz(s, 5000), closeTo(1000, 60));
      final bell = bands().bands.single;
      expect(bell.mode, FilterBandMode.peaknotch);
      expect(bell.frequency, closeTo(1000, 1e-3));
      expect(bell.readsGain, isTrue);
      expect(bands().magnitudeAt(1000, 48000), closeTo(4, 1e-3));
      // Note 3: a mirrored pair of each, at 1 kHz; poles nearer the circle.
      var z = numbers(zeroes), p = numbers(poles);
      expect(z, hasLength(4));
      expect(z[3], closeTo(-z[1], 1e-6), reason: 'mirrored');
      expect(p[3], closeTo(-p[1], 1e-6));
      expect(hz(p), closeTo(1000, 30));
      expect(radius(p), greaterThan(radius(z)), reason: 'a boost');
      expect(ZPlaneState.parse(gateway.guiValue(inst, plane))!.roots, [
        for (var i = 0; i < 2; i++)
          ZPlaneRoot(ZPlaneRootKind.zero, i, z[2 * i], z[2 * i + 1]),
        for (var i = 0; i < 2; i++)
          ZPlaneRoot(ZPlaneRootKind.pole, i, p[2 * i], p[2 * i + 1]),
      ]);
      // Note 2: query; the handle dragged sideways, then down into a cut.
      click(at('.m', 200, 200)); // query 1000
      loudness(2);
      expect(numbers(query)[0], closeTo(4, 1e-3));
      expect(numbers(query)[1], closeTo(0, 1e-3));
      drag(const FilterGraphEdit(band: 0, frequency: 4000, gain: 4, q: 2));
      s = spectrum(spec);
      expect(band(s, 3800, 4200), greaterThan(band(s, 950, 1050) + 8));
      expect(hz(numbers(poles)), closeTo(4000, 100), reason: 'sent on');
      drag(const FilterGraphEdit(band: 0, frequency: 1000, gain: 0.25, q: 2));
      s = spectrum(spec);
      expect(
        band(s, 950, 1050),
        lessThan(band(s, 450, 550) - 6),
        reason: 'cut',
      );
      click(at('.m', 200, 200)); // query 1000
      loudness(2);
      expect(numbers(query)[0], closeTo(0.25, 1e-3));
      z = numbers(zeroes);
      p = numbers(poles);
      expect(radius(z), greaterThan(radius(p)), reason: 'swapped for a cut');
      drag(const FilterGraphEdit(band: 0, frequency: 1000, gain: 4, q: 2));
      // Note 4: a pole dragged to about 3 kHz, then a zero to 0 Hz.
      gateway.sendMessage(
        inst,
        plane,
        0,
        const ZPlaneEdit(ZPlaneRootKind.pole, 0, 0.9, 0.38).message,
      );
      s = spectrum(spec);
      expect(numbers(poles), [
        closeTo(0.9, 1e-6),
        closeTo(0.38, 1e-6),
        closeTo(0.9, 1e-6),
        closeTo(-0.38, 1e-6),
      ]);
      expect(peakHz(s), closeTo(3050, 150));
      expect(band(s, 950, 1050), lessThan(band(s, 2950, 3150) - 25));
      gateway.sendMessage(
        inst,
        plane,
        0,
        const ZPlaneEdit(ZPlaneRootKind.zero, 1, 1, 0).message,
      );
      s = spectrum(spec);
      expect(numbers(zeroes)[2], closeTo(1, 1e-6), reason: 'the moved zero');
      expect(band(s, 80, 120), lessThan(band(s, 2950, 3150) - 20));
      // The stability check: a pole dragged past the circle stays inside.
      gateway.sendMessage(inst, plane, 0, 'pconstrain 1');
      gateway.sendMessage(
        inst,
        plane,
        0,
        const ZPlaneEdit(ZPlaneRootKind.pole, 0, 1.2, 0.5).message,
      );
      expect(radius(numbers(poles)), lessThan(1));
      expect(
        ZPlaneState.parse(gateway.guiValue(inst, plane))!.constrainPoles,
        isTrue,
      );
      // A band setting overrides the moves.
      click(at('.m', 200, 140)); // peaknotch 1000 4 2
      s = spectrum(spec);
      expect(peakHz(s, 5000), closeTo(1000, 60));
      expect(loudness(), lessThan(0.5));
      // The other band types.
      click(at('.m', 400, 140)); // lowpass 800 1 0.707
      s = spectrum(spec);
      expect(band(s, 9000, 11000), lessThan(band(s, 80, 120) - 30));
      expect(bands().bands.single.mode, FilterBandMode.lowpass);
      click(at('.m', 590, 140)); // resonant 1500 1 20
      s = spectrum(spec);
      expect(peakHz(s), closeTo(1500, 60));
    });

    test('allpass and phaseshift: a click as echoes g times the last, a '
        'notch where the copy cancels, swept', () {
      open('allpass-phaseshift');
      expect(loudness(), lessThan(1e-4));
      final button = at('.b', 60, 140);
      // The loudest block around each multiple of [ms] after a click.
      List<double> echoes(double ms, int count) {
        loudness(blockAt(3000));
        click(button);
        final p = peaks(blockAt(ms * (count + 1)));
        return [
          for (var k = 1; k <= count; k++)
            p
                .sublist(blockAt(k * ms) - 1, blockAt(k * ms) + 2)
                .reduce(math.max),
        ];
      }

      // Note 1: 20 ms apart, each 0.7 times the one before.
      var e = echoes(20, 5);
      expect(e.first, greaterThan(0.05));
      for (var k = 1; k < e.length; k++) {
        expect(e[k], closeTo(0.7 * e[k - 1], 0.02 * e[0]), reason: '$e');
      }
      click(at('.m', 420, 140)); // 0.95
      loudness(blockAt(3000));
      click(button);
      // Against the first echo: the click itself comes through at -0.95, far
      // louder than any echo.
      final p = peaks(blockAt(1000)).sublist(blockAt(10));
      expect(
        p.sublist(blockAt(690)).reduce(math.max),
        greaterThan(0.1 * p.reduce(math.max)),
        reason: 'rings on',
      );
      click(at('.m', 200, 140)); // 0
      e = echoes(20, 3);
      expect(e[0], closeTo(0.5 * math.sqrt1_2, 0.01), reason: 'one click');
      expect(e[1], lessThan(1e-4));
      expect(e[2], lessThan(1e-4));
      // Note 2: other spacings.
      click(at('.m', 310, 140)); // 0.7
      click(at('.m', 420, 200)); // 100
      e = echoes(100, 3);
      expect(e[1], closeTo(0.7 * e[0], 0.02 * e[0]));
      click(at('.m', 200, 200)); // 5
      e = echoes(5, 4);
      // The first one is so close that the click itself falls in its reading.
      expect(e[3], closeTo(0.49 * e[1], 0.05 * e[1]));
      // Notes 3 and 4: the notch at 1000 Hz, wide at Q 0.5, and swept.
      toggle(at('.t', 60, 480), true);
      final spec = at('~spectroscope', 380, 840);
      click(at('.m', 200, 480)); // Q 0.5
      final s = spectrum(spec);
      expect(dbAt(s, 990), lessThan(dbAt(s, 880) - 15), reason: 'the notch');
      expect(dbAt(s, 990), lessThan(dbAt(s, 1100) - 15));
      click(at('.m', 420, 480)); // Q 8
      final narrow = spectrum(spec);
      expect(dbAt(narrow, 990), lessThan(dbAt(narrow, 880) - 10));
      expect(
        dbAt(narrow, 770),
        greaterThan(dbAt(s, 770) + 3),
        reason: 'narrower: its neighbours come back',
      );
      // Note 4: the sweep between 300 and 1700 Hz, every five seconds. The
      // deepest harmonic, against the 1/n of a sawtooth, is where the notch
      // is; over one sweep it travels most of that range.
      click(at('.m', 310, 480)); // Q 2
      toggle(at('.t', 200, 540), true);
      double deepest(List<double> s) {
        var worst = 2;
        double depth(int h) =>
            dbAt(s, 110.0 * h) + 20 * math.log(h) / math.ln10;
        for (var h = 3; h <= 18; h++) {
          if (depth(h) < depth(worst)) worst = h;
        }
        return 110.0 * worst;
      }

      final notches = [
        for (var k = 0; k < 17; k++) deepest(spectrum(spec, blockAt(300), 1)),
      ];
      expect(notches.reduce(math.min), lessThan(600), reason: '$notches');
      expect(notches.reduce(math.max), greaterThan(1400), reason: '$notches');
    });

    test('hilbert and freqshift: harmonics moved by 37 Hz, a slow roll with '
        'the dry signal, a steady envelope', () {
      open('hilbert-freqshift');
      expect(loudness(), lessThan(1e-4));
      final spec = at('~spectroscope', 380, 300);
      // The first [n] peaks of a spectrum, in Hz.
      List<double> partials(List<double> s, int n) => [
        for (var j = 3; j < bin(1500); j++)
          if (s[j] > s[j - 1] && s[j] >= s[j + 1] && s[j] > 0.02)
            j * 48000 / 4096,
      ].take(n).toList();
      // Note 1: 37 up, 0 as it was, 37 down.
      toggle(at('.t', 60, 140), true);
      for (final (x, shift) in [(310.0, 37.0), (200.0, 0.0), (420.0, -37.0)]) {
        click(at('.m', x, 140));
        final found = partials(spectrum(spec), 5);
        expect(found, hasLength(5), reason: 'shift $shift');
        for (var h = 1; h <= 5; h++) {
          expect(found[h - 1], closeTo(110 * h + shift, 12), reason: '$found');
        }
      }
      // Note 2: with the dry sawtooth, 0.5 Hz rolls round every two seconds.
      toggle(at('.t', 200, 200), true);
      click(at('.m', 200, 140)); // 0
      loudness(40);
      // The mean peak of each quarter second over four seconds.
      List<double> quarters() {
        final quarter = blockAt(250);
        final p = peaks(16 * quarter);
        return [
          for (var i = 0; i < 16; i++)
            mean(p.sublist(i * quarter, (i + 1) * quarter)),
        ];
      }

      final still = quarters();
      expect(
        still.reduce(math.max) - still.reduce(math.min),
        lessThan(0.05 * mean(still)),
        reason: 'steady at 0: $still',
      );
      click(at('.m', 530, 140)); // 0.5
      loudness(40);
      final roll = quarters();
      expect(
        roll.reduce(math.max),
        greaterThan(1.4 * roll.reduce(math.min)),
        reason: 'it rolls: $roll',
      );
      // Two seconds later, the same.
      for (var i = 0; i + 8 < roll.length; i++) {
        expect(roll[i + 8], closeTo(roll[i], 0.1 * roll[i]), reason: '$roll');
      }
      toggle(at('.t', 60, 140), false);
      toggle(at('.t', 200, 200), false);
      loudness(40);
      // Notes 3 and 4: a circle on the scope, the envelope on the ~number.
      final number = at('~number', 200, 900);
      final scope = at('~scope', 380, 760);
      expect(loudness(), lessThan(1e-4), reason: 'the lower toggle is off');
      toggle(at('.t', 60, 600), true);
      for (final (x, a) in [(310.0, 0.3), (200.0, 0.1), (420.0, 0.6)]) {
        click(at('.m', x, 600));
        // A trace is 128 points of 256 samples: two of them.
        loudness(blockAt(1500));
        final t = gateway.readScope(inst, scope)!;
        for (var i = 0; i < t.first.length; i++) {
          final r = math.sqrt(
            t.first[i] * t.first[i] + t.second[i] * t.second[i],
          );
          expect(r, closeTo(a, 0.02 * a), reason: 'a circle of $a');
        }
        for (var k = 0; k < 5; k++) {
          loudness(3);
          expect(shown(number), closeTo(a, 0.01 * a), reason: 'steady');
        }
        expect(level(100), closeTo(0.7 * a, 0.05 * a), reason: 'noise at $a');
      }
    });

    test('rampsmooth, slide and deltaclip: a fixed time, ever slower, and a '
        'fixed speed', () {
      open('rampsmooth-slide-deltaclip');
      expect(loudness(), lessThan(1e-4), reason: 'silent at 0');
      final ramp = at('~number', 300, 260);
      final slide = at('~number', 300, 380);
      final clip = at('~number', 300, 500);
      // The three values [ms] after a click on the box at [x].
      List<double> after(double x, double ms) {
        click(at('.m', x, 140));
        loudness(blockAt(ms));
        return [shown(ramp), shown(slide), shown(clip)];
      }

      // Notes 1-3: up.
      var v = after(60, 250);
      expect(v[0], closeTo(0.5, 0.06), reason: 'halfway in 0.25 s');
      expect(v[1], greaterThan(0.99), reason: 'slide is nearly there');
      expect(v[2], closeTo(0.24, 0.04), reason: '0.96 a second');
      v = after(60, 300);
      expect(v[0], 1, reason: 'arrived after half a second');
      expect(v[2], closeTo(0.53, 0.05));
      v = after(60, 600);
      expect(v[2], 1, reason: 'after just over a second');
      // Down.
      v = after(170, 70);
      expect(v[0], closeTo(0.3, 0.2), reason: 'a tenth of a second');
      expect(v[1], greaterThan(0.6), reason: 'a long fade');
      expect(v[2], closeTo(0.66, 0.1), reason: 'a fifth of a second');
      v = after(170, 200);
      expect(v[0], 0);
      expect(v[2], 0);
      expect(v[1], inExclusiveRange(0.05, 0.4));
      loudness(blockAt(2000));
      // Note 4: 0.5 takes rampsmooth as long as 1 did, deltaclip half.
      v = after(280, 250);
      expect(v[0], closeTo(0.25, 0.05));
      expect(v[2], closeTo(0.24, 0.04));
      v = after(280, 300);
      expect(v[0], 0.5, reason: 'half a second again');
      expect(v[2], 0.5, reason: 'about half the time of a jump of 1');
      expect(level(100), greaterThan(0.01), reason: 'the chord sounds');
    });

    test('sah and sash: four new notes a second, a loop of eight, frozen, '
        'backwards and at random, recording again', () {
      open('sah-sash');
      expect(loudness(), lessThan(1e-4), reason: 'both toggles start off');
      // Note 4 first, before the recording phasor first passes 0.5: frozen,
      // the eight places keep the list .loadbang filled them with.
      click(at('.m', 200, 720)); // samplelevel 2
      // Notes 1 and 2: a new value at every wrap.
      final latched = at('~number', 200, 260);
      toggle(at('.t', 60, 140), true);
      expect(level(200), greaterThan(0.05));
      expect(changes(latched, blockAt(2000)).length, inInclusiveRange(7, 9));
      click(at('.m', 420, 140)); // 8
      expect(changes(latched, blockAt(2000)).length, inInclusiveRange(15, 17));
      click(at('.m', 200, 140)); // 2
      expect(changes(latched, blockAt(2000)).length, inInclusiveRange(3, 5));
      toggle(at('.t', 60, 140), false);
      // Note 3: the eight values, in order, four a second.
      const list = [0.1, -0.5, 0.8, -0.2, 0.4, -0.7, 0.3, 0.0];
      int place(double v) => list.indexWhere((x) => (x - v).abs() < 1e-6);
      final played = at('~number', 240, 900);
      toggle(at('.t', 60, 720), true);
      expect(level(200), greaterThan(0.05));
      var c = changes(played, blockAt(4000)).sublist(1);
      expect(c.length, inInclusiveRange(15, 17));
      for (var i = 0; i + 1 < c.length; i++) {
        expect(place(c[i]), isNonNegative, reason: 'from the list: $c');
        expect(place(c[i + 1]), (place(c[i]) + 1) % 8, reason: 'in turn: $c');
      }
      // Note 4: backwards, at random, forwards and recording again.
      click(at('.m', 310, 780)); // dir 1
      c = changes(played, blockAt(2000)).sublist(1);
      for (var i = 0; i + 1 < c.length; i++) {
        expect(place(c[i + 1]), (place(c[i]) + 7) % 8, reason: 'back: $c');
      }
      click(at('.m', 420, 780)); // dir 2
      c = changes(played, blockAt(4000));
      expect(c.map(place), everyElement(isNonNegative), reason: '$c');
      expect(c.length, greaterThan(8), reason: 'at random, some repeat');
      click(at('.m', 200, 780)); // dir 0
      click(at('.m', 340, 720)); // samplelevel 0.5
      loudness(blockAt(4500));
      c = changes(played, blockAt(2000));
      expect(c.where((v) => place(v) < 0), isNotEmpty, reason: 'new notes');
    });

    test('stash: a list played as steps, backwards, at random, and written '
        'into one note at a time', () {
      open('stash');
      expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
      final number = at('~number', 400, 380);
      List<double> loop(int blocks) => changes(number, blocks);
      // Note 1: the list from .loadbang, four steps a second.
      toggle(at('.t', 60, 140), true);
      expect(level(200), greaterThan(0.05));
      var c = loop(blockAt(2000));
      expect(c.length, inInclusiveRange(8, 9));
      expect(c.toSet(), {220.0, 277.0, 330.0, 392.0});
      const notes = [220.0, 277.0, 330.0, 392.0];
      double step(double from, int by) =>
          notes[(notes.indexOf(from) + by) % notes.length];
      for (var i = 0; i + 1 < c.length; i++) {
        expect(c[i + 1], step(c[i], 1), reason: 'forwards: $c');
      }
      // Note 2: backwards, at random.
      click(at('.m', 310, 200)); // dir 1
      c = loop(blockAt(2000)).sublist(1);
      for (var i = 0; i + 1 < c.length; i++) {
        expect(c[i + 1], step(c[i], -1), reason: 'backwards: $c');
      }
      click(at('.m', 420, 200)); // dir 2
      c = loop(blockAt(4000));
      expect(c.toSet(), {220.0, 277.0, 330.0, 392.0});
      click(at('.m', 200, 200)); // dir 0
      // Note 3: 880 written at 2, then at 0.
      click(at('.m', 310, 260)); // 2
      click(at('.m', 420, 260)); // 880
      c = loop(blockAt(2000)).sublist(1);
      expect(c.toSet(), {220.0, 277.0, 880.0, 392.0});
      click(at('.m', 420, 260)); // 880 again: the same place
      c = loop(blockAt(2000)).sublist(1);
      expect(c.toSet(), {220.0, 277.0, 880.0, 392.0});
      click(at('.m', 200, 260)); // 0
      click(at('.m', 420, 260)); // 880
      c = loop(blockAt(2000)).sublist(1);
      expect(c.toSet(), {880.0, 277.0, 392.0});
      // The six-note list.
      click(at('.m', 380, 140));
      loudness(blockAt(300));
      c = loop(blockAt(3000));
      expect(c.toSet(), {440.0, 330.0, 262.0, 196.0});
      expect(c.length, inInclusiveRange(11, 13), reason: 'six steps a loop');
      // Note 4: mode 2 and interp 1 glide between the places.
      final stash = at('~stash', 60, 320);
      gateway.sendMessage(inst, stash, 0, 'mode 2');
      gateway.sendMessage(inst, stash, 0, 'interp 1');
      c = loop(blockAt(1000));
      final between = c.where((v) => !{440.0, 330.0, 262.0, 196.0}.contains(v));
      expect(between.length, greaterThan(5), reason: 'gliding: $c');
      expect(c.every((v) => v >= 196 - 1e-3 && v <= 440 + 1e-3), isTrue);
    });

    test('cross and fffb: two bands that add up to the whole, the harmonics '
        'of a sawtooth picked apart', () {
      open('cross-fffb');
      expect(loudness(), lessThan(1e-4), reason: 'both toggles start off');
      final spec = at('~spectroscope', 380, 320);
      // Note 1: flat with both bands on.
      toggle(at('.t', 60, 140), true);
      var s = spectrum(spec);
      expect((band(s, 80, 120) - band(s, 9000, 11000)).abs(), lessThan(4));
      final whole = level(200);
      click(at('.m', 200, 260)); // treble 0
      s = spectrum(spec);
      expect(band(s, 9000, 11000), lessThan(band(s, 80, 120) - 50));
      click(at('.m', 310, 260)); // treble 1
      click(at('.m', 200, 200)); // bass 0
      s = spectrum(spec);
      expect(band(s, 80, 120), lessThan(band(s, 9000, 11000) - 50));
      click(at('.m', 310, 200)); // bass 1
      // Note 2: the cutoff moves, the whole stays flat. The bands add up with
      // their phase turned, which makes the noise's peaks up to 15% higher or
      // lower, depending on the cutoff.
      for (final x in [200.0, 420.0]) {
        click(at('.m', x, 140)); // 200, 5000
        s = spectrum(spec);
        expect((band(s, 80, 120) - band(s, 9000, 11000)).abs(), lessThan(4));
        expect(level(200), closeTo(whole, 0.2 * whole));
      }
      click(at('.m', 200, 260)); // treble 0, at 5000 Hz
      s = spectrum(spec);
      expect(band(s, 900, 1100), closeTo(band(s, 80, 120), 4));
      expect(band(s, 15000, 18000), lessThan(band(s, 900, 1100) - 20));
      toggle(at('.t', 60, 140), false);
      loudness(40);
      // Notes 3 and 4: four harmonics, one, the fourth, octaves.
      toggle(at('.t', 60, 660), true);
      final spec2 = at('~spectroscope', 380, 900);
      s = spectrum(spec2);
      for (var h = 1; h <= 4; h++) {
        expect(dbAt(s, 110.0 * h), greaterThan(dbAt(s, 110.0 * (h + 4)) + 15));
      }
      click(at('.m', 200, 660)); // gain 0 1 0 0 0
      s = spectrum(spec2);
      expect(dbAt(s, 110), greaterThan(dbAt(s, 220) + 30), reason: 'only 110');
      click(at('.m', 350, 660)); // gain 0 0 0 0 1
      s = spectrum(spec2);
      expect(dbAt(s, 440), greaterThan(dbAt(s, 110) + 20), reason: 'only 440');
      expect(dbAt(s, 440), greaterThan(dbAt(s, 330) + 15));
      click(at('.m', 500, 660)); // gainall 1
      click(at('.m', 200, 720)); // freqratio 110 2
      s = spectrum(spec2);
      expect(dbAt(s, 880), greaterThan(dbAt(s, 330) + 20), reason: 'octaves');
      expect(dbAt(s, 880), greaterThan(dbAt(s, 990) + 15));
      click(at('.m', 360, 720)); // freqratio 110 H
      s = spectrum(spec2);
      final q30 = dbAt(s, 660);
      click(at('.m', 200, 780)); // qall 3
      s = spectrum(spec2);
      expect(dbAt(s, 660), greaterThan(q30 + 10), reason: 'wider bands leak');
      click(at('.m', 310, 780)); // qall 30
      s = spectrum(spec2);
      expect(dbAt(s, 660), closeTo(q30, 3));
    });
  });

  test('every dynamics type libYSE 3.2 added has a tutorial (#582)', () {
    for (final type in [
      '~comp',
      '~limi',
      '~peaklim',
      '~gain',
      '~normalize',
      '~multiband',
    ]) {
      expect(index.hasTutorial(type), isTrue, reason: type);
    }
  });

  // Played the way the app plays a tutorial, as the delay group does: mounted
  // on master, one offline block at a time, listening on the master meter's
  // per-block peak. The gain reductions are read off the tutorials' own
  // number boxes, the way a user reads them.
  group('dynamics tutorials (#582) sound the way their notes say', () {
    late int inst;
    late PatcherGraphSnapshot graph;

    List<double> peaks(int blocks) => [
      for (var i = 0; i < blocks; i++)
        (() {
          System.instance
            ..renderOffline(1)
            ..update();
          return Channel.master.peakLinearPost();
        })(),
    ];
    double loudness([int blocks = 60]) => peaks(blocks).reduce(math.max);
    double mean(List<double> p) => p.reduce((a, b) => a + b) / p.length;
    // The loudest master peak once a change has settled: the amplitude of a
    // steady tone.
    double level([int blocks = 100]) {
      loudness(100);
      return loudness(blocks);
    }

    int blockAt(double ms) => (ms * 48 / System.blockSize).floor();

    // A patch reaches each side of the master at √½ of its level.
    const panned = math.sqrt1_2;

    void open(String slug) {
      inst = gateway.createInstance();
      gateway.parseJson(inst, jsonEncode(load(slug).payload.dump));
      graph = gateway.enumerate(inst);
      gateway.mountAsSource(inst);
      waitUntil(() => gateway.isSourceReady(inst), step: () => loudness(1));
      expect(gateway.isSourceReady(inst), isTrue, reason: '$slug mounted');
      loudness(20);
    }

    tearDown(() {
      gateway.disposeInstance(inst);
      loudness(20);
    });

    int at(String type, double x, double y) => graph.objects
        .firstWhere(
          (o) => o.type == type && o.position == Offset(x, y),
          orElse: () => throw StateError('no $type at ($x, $y)'),
        )
        .handleId;
    void click(int id) => gateway.sendBang(inst, id, 0);
    void toggle(int id, bool on) => gateway.sendInt(inst, id, 0, on ? 1 : 0);
    double number(int id) => double.parse(gateway.guiValue(inst, id));
    // The largest value on a ~scope's newest trace, once a release has
    // settled. The comp's scope draws a beat, half a second, from a hit, so
    // a trace that started after a change is finished after 1.2 s.
    double scope(int id) {
      loudness(blockAt(1200));
      final t = gateway.readScope(inst, id)!;
      expect(t.isEmpty, isFalse, reason: 'the scope drew a trace');
      return [...t.first, ...t.second].map((v) => v.abs()).reduce(math.max);
    }

    // A reduction number box over half a second, read every 25 ms after a
    // second to settle: the deepest and the shallowest reduction it showed.
    ({double deepest, double shallowest}) watch(int box) {
      loudness(blockAt(1000));
      var deepest = 0.0;
      var shallowest = -200.0;
      for (var i = 0; i < 20; i++) {
        loudness(blockAt(25));
        deepest = math.min(deepest, number(box));
        shallowest = math.max(shallowest, number(box));
      }
      return (deepest: deepest, shallowest: shallowest);
    }

    // A hit's loudest sample is read off the tutorial's ~scope, which keeps
    // every sample's extreme; the master meter's per-block peak of a few-ms
    // transient varies from read to read.
    test('comp: threshold and ratio set the reduction, the attack lets the '
        'hit through, the release holds it down, a sidechain ducks', () {
      open('comp');
      expect(loudness(), lessThan(1e-4), reason: 'the toggles start off');
      toggle(at('.t', 60, 140), true);
      final red = at('.f', 300, 620);
      final hit = at('~scope', 400, 560);
      // Note 1: threshold -18, ratio 4: a 0 dB hit 13.5 dB down.
      var w = watch(red);
      expect(w.deepest, closeTo(-13.5, 0.5));
      expect(w.shallowest, greaterThan(-1), reason: 'near 0 between hits');
      final squashed = scope(hit);
      // Note 2: threshold 0 leaves the hits alone, -30 takes 22.5 dB off.
      click(at('.m', 500, 140)); // threshold 0
      expect(watch(red).deepest, greaterThan(-0.1));
      final dry = scope(hit);
      expect(dry, greaterThan(0.95), reason: 'a full-scale hit');
      expect(squashed / dry, inInclusiveRange(0.2, 0.28), reason: '-13.5 dB');
      click(at('.m', 200, 140)); // threshold -30
      expect(watch(red).deepest, closeTo(-22.5, 1));
      click(at('.m', 350, 140)); // threshold -18
      click(at('.m', 200, 200)); // ratio 1
      expect(watch(red).deepest, greaterThan(-0.1));
      click(at('.m', 420, 200)); // ratio 20
      expect(watch(red).deepest, closeTo(-17.1, 0.5));
      click(at('.m', 310, 200)); // ratio 4
      click(at('.m', 330, 380)); // makeup 9
      expect(scope(hit), closeTo(squashed * 2.818, 0.02 * squashed));
      click(at('.m', 460, 380)); // makeup 0
      expect(scope(hit), closeTo(squashed, 0.01 * squashed));
      // Note 3: a slower attack lets the start of each hit through.
      click(at('.m', 330, 260)); // attack 10
      expect(watch(red).deepest, greaterThan(-10), reason: 'less reduction');
      final punch = scope(hit);
      expect(punch, greaterThan(3 * squashed), reason: 'the punch');
      click(at('.m', 460, 260)); // attack 50
      expect(scope(hit), greaterThan(punch));
      click(at('.m', 200, 260)); // attack 0.1
      // Note 4: release 20 lets go between hits, release 1000 holds on.
      click(at('.m', 200, 320)); // release 20
      expect(watch(red).shallowest, greaterThan(-0.1));
      click(at('.m', 460, 320)); // release 1000
      w = watch(red);
      expect(w.shallowest, lessThan(-6), reason: 'never back up');
      expect(w.deepest, closeTo(-13.5, 0.5));
      click(at('.m', 330, 320)); // release 100
      toggle(at('.t', 60, 140), false);
      loudness(100);
      // Note 5: the drone ducks under every hit of the kick it never hears.
      toggle(at('.t', 60, 840), true);
      final ducked = at('.f', 420, 1080);
      loudness(blockAt(1000));
      final p = peaks(blockAt(1000));
      final windows = [
        for (var i = 0; i + 8 <= p.length; i += 8)
          p.sublist(i, i + 8).reduce(math.max),
      ];
      expect(windows.reduce(math.max), greaterThan(0.75 * 0.3 * 0.5 * panned));
      expect(
        windows.reduce(math.min),
        lessThan(0.25 * 0.3 * 0.5 * panned),
        reason: 'ducked on the hits',
      );
      expect(watch(ducked).deepest, lessThan(-15));
    });

    test(
      'limi and peaklim: a sine held at the threshold, unclipped and '
      'without overshoot, the lookahead heard as latency, peaklim metered',
      () {
        open('limi-peaklim');
        expect(loudness(), lessThan(1e-4), reason: 'the toggles start off');
        toggle(at('.t', 60, 140), true);
        final sc = at('~scope', 400, 320);
        // Note 1: amplitude 1 comes out at 0.5, 0.25 as it is, 4 at 0.5.
        expect(scope(sc), closeTo(0.5, 0.01));
        expect(level(), closeTo(0.5 * 0.3 * panned, 0.003));
        click(at('.m', 200, 140)); // 0.25
        expect(scope(sc), closeTo(0.25, 0.01));
        loudness(blockAt(500));
        click(at('.m', 420, 140)); // 4
        expect(
          loudness(40),
          lessThan(0.5 * 0.3 * panned * 1.01),
          reason: 'no overshoot on the jump',
        );
        expect(scope(sc), closeTo(0.5, 0.01));
        // Note 2: the threshold is the ceiling; preamp drives into it.
        click(at('.m', 200, 200)); // threshold -12
        expect(scope(sc), closeTo(0.251, 0.01));
        click(at('.m', 500, 200)); // threshold 0
        expect(scope(sc), closeTo(1, 0.01));
        click(at('.m', 350, 200)); // threshold -6
        click(at('.m', 200, 140)); // 0.25
        loudness(blockAt(1000));
        click(at('.m', 200, 260)); // preamp 12
        expect(scope(sc), closeTo(0.5, 0.01));
        click(at('.m', 330, 260)); // preamp 0
        expect(scope(sc), closeTo(0.25, 0.01));
        // ...and the release brings a quiet sine back up after a loud one.
        click(at('.m', 420, 140)); // 4
        loudness(100);
        click(at('.m', 200, 140)); // 0.25
        loudness(2);
        const quiet = 0.25 * 0.3 * panned;
        expect(loudness(8), lessThan(0.6 * quiet), reason: 'still held down');
        loudness(blockAt(600));
        expect(loudness(8), closeTo(quiet, 0.03 * quiet), reason: 'released');
        toggle(at('.t', 60, 140), false);
        loudness(100);
        // Note 3: a click, then the same click 24000 samples later.
        final button = at('.b', 60, 600);
        click(button);
        var p = peaks(blockAt(700));
        expect(p.first, closeTo(0.5 * panned, 0.01), reason: 'straight out');
        final late = blockAt(500);
        expect(
          p.sublist(late - 1, late + 2).reduce(math.max),
          closeTo(0.5 * panned, 0.01),
          reason: 'half a second late',
        );
        expect(p.sublist(2, late - 1).reduce(math.max), lessThan(1e-4));
        click(at('.m', 200, 600)); // lookahead 100
        loudness(2);
        click(button);
        p = peaks(blockAt(700));
        // 100 samples apart: within the first two blocks, no echo after.
        expect(p.first, closeTo(0.5 * panned, 0.01));
        expect(p.sublist(2).reduce(math.max), lessThan(1e-4), reason: '2 ms');
        // Notes 4 and 5: ~peaklim's reduction in the number box.
        toggle(at('.t', 60, 940), true);
        final red = at('.f', 300, 1180);
        const ceiling = 0.708 * 0.3 * panned; // -3 dB
        expect(level(), closeTo(0.5 * 0.3 * panned, 0.003));
        expect(watch(red).deepest, greaterThan(-0.1), reason: 'under it');
        click(at('.m', 330, 940)); // ingain 12
        expect(watch(red).deepest, closeTo(-9, 0.1));
        expect(level(), closeTo(ceiling, 0.003));
        click(at('.m', 460, 940)); // ingain 24
        expect(watch(red).deepest, closeTo(-21, 0.1));
        expect(level(), closeTo(ceiling, 0.003));
        click(at('.m', 200, 1000)); // outgain -6
        expect(level(), closeTo(ceiling / 2, 0.003));
        click(at('.m', 330, 1000)); // outgain 0
        click(at('.m', 460, 1000)); // bypass 1
        expect(
          level(),
          closeTo(0.5 * 0.3 * panned, 0.003),
          reason: 'as it came',
        );
        click(at('.m', 570, 1000)); // bypass 0
        expect(level(), closeTo(ceiling, 0.003));
        click(at('.m', 200, 940)); // ingain 0
        expect(watch(red).deepest, greaterThan(-0.1));
      },
    );

    test('gain and normalize: positions 0.6 dB apart, a glide, the fader; '
        'the loudest sample so far scaled to the amplitude', () {
      open('gain-normalize');
      expect(loudness(), lessThan(1e-4), reason: 'a fader starts at 0');
      final shown = at('.i', 200, 540);
      final fader = at('~gain', 60, 380);
      const unity = 0.1 * panned;
      // Note 1: 128 is unity, ten steps are 6 dB, 0 is silence.
      click(at('.m', 420, 140)); // 128
      expect(level(), closeTo(unity, 0.002));
      expect(number(shown), 128, reason: 'the position sent');
      click(at('.m', 310, 140)); // 118
      expect(level(), closeTo(unity / 2, 0.002));
      click(at('.m', 530, 140)); // 138
      expect(level(), closeTo(unity * 2, 0.004));
      click(at('.m', 200, 140)); // 0
      loudness(10);
      expect(loudness(), lessThan(1e-4));
      // The fader Phi draws (#598): its GUI value is `<position> <size>`,
      // and a drag sends the position to the left inlet as an int.
      expect(gateway.guiValue(inst, fader), '0 158');
      gateway.sendInt(inst, fader, 0, 128);
      expect(gateway.guiValue(inst, fader), '128 158');
      expect(number(shown), 128);
      expect(level(), closeTo(unity, 0.002));
      // Note 2: interp 1000 glides for a second; interp 10 nearly jumps.
      click(at('.m', 200, 200)); // interp 1000
      click(at('.m', 310, 140)); // 118
      final p = peaks(blockAt(1200));
      expect(
        p[blockAt(500)],
        closeTo(0.75 * unity, 0.05 * unity),
        reason: 'halfway down',
      );
      expect(p.last, closeTo(unity / 2, 0.02 * unity));
      click(at('.m', 350, 200)); // interp 10
      click(at('.m', 420, 140)); // 128
      loudness(blockAt(12));
      expect(loudness(4), closeTo(unity, 0.02 * unity), reason: 'in 10 ms');
      click(at('.m', 200, 140)); // 0
      loudness(20);
      // Notes 3 and 4: ~normalize 0.5.
      toggle(at('.t', 60, 600), true);
      final sc = at('~scope', 400, 780);
      const out = 0.5 * 0.3 * panned;
      expect(level(), closeTo(out, 0.003), reason: '0.05 brought up to 0.5');
      expect(scope(sc), closeTo(0.5, 0.01));
      click(at('.m', 310, 600)); // 0.2
      expect(level(), closeTo(out, 0.003));
      click(at('.m', 200, 600)); // 0.05
      expect(level(), closeTo(out / 4, 0.002), reason: 'the peak stays up');
      expect(scope(sc), closeTo(0.125, 0.005));
      click(at('.m', 200, 660)); // reset
      expect(level(), closeTo(out, 0.003));
      click(at('.m', 310, 660)); // reset 1
      expect(scope(sc), closeTo(0.025, 0.002));
      click(at('.m', 200, 660)); // reset
      click(at('.m', 200, 720)); // 0.25
      expect(level(), closeTo(out / 2, 0.003));
      click(at('.m', 310, 720)); // 0.5
      expect(level(), closeTo(out, 0.003));
    });

    test('multiband: the bass compressed on its own, the hiss left alone, a '
        'band word for one band, a band level, bypass', () {
      open('multiband');
      expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
      toggle(at('.t', 60, 140), true);
      final spec = at('~spectroscope', 380, 680);
      final bands = [
        for (final x in [200.0, 290.0, 380.0, 470.0]) at('.f', x, 620),
      ];
      // The deepest reduction each band's number box shows over half a
      // second.
      List<double> reductions() {
        final r = [0.0, 0.0, 0.0, 0.0];
        loudness(blockAt(500));
        for (var i = 0; i < 10; i++) {
          loudness(blockAt(50));
          for (var k = 0; k < 4; k++) {
            r[k] = math.min(r[k], number(bands[k]));
          }
        }
        return r;
      }

      // The spectrum, the mean of eight frames 40 blocks apart.
      List<double> spectrum() {
        loudness(100);
        List<double>? sum;
        for (var i = 0; i < 8; i++) {
          loudness(40);
          final f = gateway.readSpectrum(inst, spec)!;
          expect(f.bins, isNotEmpty, reason: 'the spectroscope drew a frame');
          sum = [
            for (var j = 0; j < f.bins.length; j++) (sum?[j] ?? 0) + f.bins[j],
          ];
        }
        return [for (final v in sum!) v / 8];
      }

      int bin(double hz) => (hz * 4096 / 48000).round();
      double db(double a) => 20 * math.log(a) / math.ln10;
      double bass(List<double> s) =>
          db(s.sublist(bin(82) - 2, bin(82) + 3).reduce(math.max));
      double band(List<double> s, double lo, double hi) =>
          db(mean(s.sublist(bin(lo), bin(hi) + 1)));
      double hiss(List<double> s) => band(s, 15000, 20000);

      // Note 1: the bass 12 dB over loses about 8 dB; the hiss nothing.
      var r = reductions();
      expect(r[0], closeTo(-7.7, 0.5));
      expect(r.sublist(1).every((v) => v > -0.1), isTrue, reason: '$r');
      var s = spectrum();
      final squashed = bass(s);
      final hissed = hiss(s);
      // Note 2: threshold 0 lets it all through.
      click(at('.m', 350, 140)); // threshold 0
      r = reductions();
      expect(r.every((v) => v > -0.1), isTrue, reason: '$r');
      s = spectrum();
      final full = bass(s);
      expect(full - squashed, closeTo(7.5, 1));
      expect(hiss(s), closeTo(hissed, 1), reason: 'the hiss unchanged');
      click(at('.m', 480, 140)); // threshold1 -30
      r = reductions();
      expect(r[0], closeTo(-16.2, 0.7));
      expect(r.sublist(1).every((v) => v > -0.1), isTrue, reason: '$r');
      expect(hiss(spectrum()), closeTo(hissed, 1));
      click(at('.m', 200, 200)); // ratio 20
      expect(reductions()[0], closeTo(-20.2, 0.7));
      click(at('.m', 310, 200)); // ratio 4
      click(at('.m', 200, 140)); // threshold -18
      expect(reductions()[0], closeTo(-7.7, 0.5));
      // Note 3: level4 -24 takes the hiss down, not the bass.
      click(at('.m', 200, 260)); // level4 -24
      s = spectrum();
      expect(hiss(s), closeTo(hissed - 24, 2));
      expect(bass(s), closeTo(squashed, 0.5));
      click(at('.m', 330, 260)); // level4 0
      expect(hiss(spectrum()), closeTo(hissed, 1));
      // Note 4: bypass.
      click(at('.m', 330, 320)); // bypass 1
      expect(bass(spectrum()), closeTo(full, 0.5));
      click(at('.m', 440, 320)); // bypass 0
      expect(bass(spectrum()), closeTo(squashed, 0.5));
    });
  });

  test('every sampling type libYSE 3.2 added that works in memory has a '
      'tutorial (#583)', () {
    for (final type in [
      '~buffer',
      '~info',
      '~play',
      '~record',
      '~groove',
      '~phasegroove',
      '~peek',
      '~index',
      '~poke',
      '~wave',
      '~2d.wave',
      '~lookup',
    ]) {
      expect(index.hasTutorial(type), isTrue, reason: type);
    }
  });

  // Played the way the app plays a tutorial, as the delay group does: mounted
  // on master, one offline block at a time, listening on the master meter's
  // per-block peak. That peak is a magnitude, so the sign of a wave is read off
  // a ~scope. A buffer's contents are read through the tutorial's ~waveform, or
  // straight from the buffer where a recording writes it. Opened in the
  // scratch folder, as the app opens a tutorial (#566).
  group('sampling tutorials (#583) sound the way their notes say', () {
    late int inst;
    late PatcherGraphSnapshot graph;

    List<double> peaks(int blocks) => [
      for (var i = 0; i < blocks; i++)
        (() {
          System.instance
            ..renderOffline(1)
            ..update();
          return Channel.master.peakLinearPost();
        })(),
    ];
    double loudness([int blocks = 60]) => peaks(blocks).reduce(math.max);
    double level([int blocks = 100]) {
      loudness(100);
      return loudness(blocks);
    }

    int blockAt(double ms) => (ms * 48 / System.blockSize).floor();
    const panned = math.sqrt1_2;
    // Background work (a buffer message, a file) runs on a worker thread in
    // wall-clock time: render with real pauses until [done] holds.
    void until(bool Function() done, {String reason = ''}) {
      waitUntil(done, step: () => loudness(1));
      expect(done(), isTrue, reason: reason);
    }

    // A buffer message — one a loadbang sends, or a click — changes the
    // buffer on the worker thread: render with real pauses until the
    // patch's buffer [name] is there and [done] holds for it, read from the
    // buffer itself.
    void filled(String name, bool Function(SampleBuffer b) done) {
      until(() {
        final b = SampleBuffer.find(name);
        if (b == null) return false;
        try {
          return done(b);
        } finally {
          b.dispose();
        }
      }, reason: '$name filled');
    }

    // Loaded with `fill sin 220`, then `apply hanning half`: full at the
    // start, faded out by the end. The worker runs a patch's buffer jobs in
    // order, so the last one done means all are.
    bool fadingTone(SampleBuffer b) {
      final m = b.peaks(0, buckets: 4).maxima;
      return m.length == 4 && m.first > 0.99 && m.last < 0.2;
    }

    // A file a patch reads or writes is resolved by a Dart callback (#566):
    // wait with the event loop running.
    Future<void> settle(bool Function() done, {String reason = ''}) async {
      await waitUntilAsync(done, step: () => loudness(1));
      expect(done(), isTrue, reason: reason);
    }

    void open(String slug) {
      inst = gateway.createInstance(files: PatchFileScope.scratch);
      gateway.parseJson(inst, jsonEncode(load(slug).payload.dump));
      graph = gateway.enumerate(inst);
      gateway.mountAsSource(inst);
      until(() => gateway.isSourceReady(inst), reason: '$slug mounted');
      loudness(20);
    }

    tearDown(() {
      gateway.disposeInstance(inst);
      loudness(20);
    });

    int at(String type, double x, double y) => graph.objects
        .firstWhere(
          (o) => o.type == type && o.position == Offset(x, y),
          orElse: () => throw StateError('no $type at ($x, $y)'),
        )
        .handleId;
    void click(int id) => gateway.sendBang(inst, id, 0);
    String shown(int id) => gateway.guiValue(inst, id).trim();
    double number(int id) => double.parse(shown(id).split(' ').first);
    ({double length, double peak, List<double> maxima}) wave(int id) {
      final v = gateway.readWaveform(inst, id)!;
      return (
        length: v.bufferLengthMs,
        peak: [...v.maxima, ...v.minima.map((m) => -m)].reduce(math.max),
        maxima: v.maxima.toList(),
      );
    }

    test('buffer-info: fill, a window, normalize, resize, query, write and '
        'read back, and ~info reporting the file', () async {
      open('buffer-info');
      final wf = at('~waveform', 60, 560);
      final answer = at('.l', 200, 500);
      // Waits until every buffer message sent so far has been carried out.
      // The worker runs them one at a time, in the order they were sent, so
      // the answer to a question comes after them all. (Up to yse 0.3.0 a
      // message sent while four were on their way was lost, #634.)
      void drain() {
        loudness(1);
        gateway.sendMessage(inst, answer, 0, 'pending');
        click(at('.m', 540, 260)); // getsamps
        until(() => shown(answer).startsWith('samps '), reason: 'drained');
      }

      expect(wave(wf).length, 1000, reason: 'one second');
      expect(wave(wf).peak, 0, reason: 'of silence');
      // Note 1: a 220 Hz sine across the second, played once.
      click(at('.m', 200, 140)); // fill sin 220
      until(() => wave(wf).peak > 0.99, reason: 'filled');
      click(at('.m', 60, 700)); // 1
      final p = peaks(blockAt(1100));
      expect(p.reduce(math.max), closeTo(0.3 * panned, 0.002));
      expect(
        p.sublist(blockAt(1010)).reduce(math.max),
        lessThan(1e-4),
        reason: 'played once',
      );
      click(at('.m', 440, 140)); // clear
      until(() => wave(wf).peak == 0, reason: 'cleared');
      // Note 2: a window swells the tone in and out, half a window fades it.
      drain();
      click(at('.m', 200, 140)); // fill sin 220
      click(at('.m', 200, 200)); // apply hanning
      until(() {
        final m = wave(wf).maxima;
        return m[128] > 0.99 && m[16] < 0.1;
      }, reason: 'windowed');
      var m = wave(wf).maxima;
      expect(m[128], closeTo(1, 0.01), reason: 'full in the middle');
      expect(m.last, lessThan(0.01));
      drain();
      click(at('.m', 200, 140)); // fill sin 220
      click(at('.m', 320, 200)); // apply hanning half
      until(() => wave(wf).maxima[128] < 0.6, reason: 'half a window');
      m = wave(wf).maxima;
      expect(m.first, greaterThan(0.99), reason: 'full at the start');
      expect(m[128], closeTo(0.5, 0.02), reason: 'half way down');
      expect(m.last, lessThan(0.01));
      drain();
      click(at('.m', 480, 200)); // normalize 0.3
      until(() => (wave(wf).peak - 0.3).abs() < 0.001, reason: 'normalized');
      // Note 3: resized, keeping what fits; the size in ms and in samples.
      drain();
      click(at('.m', 200, 140)); // fill sin 220
      click(at('.m', 200, 260)); // setsize 500
      click(at('.m', 430, 260)); // getsize
      until(() => shown(answer) == 'size 500', reason: shown(answer));
      expect(wave(wf).length, 500);
      click(at('.m', 540, 260)); // getsamps
      until(() => shown(answer) == 'samps 24000', reason: shown(answer));
      click(at('.m', 310, 260)); // setsize 2000
      click(at('.m', 430, 260)); // getsize
      until(() => shown(answer) == 'size 2000', reason: shown(answer));
      m = wave(wf).maxima;
      expect(m.sublist(0, 60).reduce(math.min), greaterThan(0.99));
      expect(
        m.sublist(68).reduce(math.max),
        0,
        reason:
            'a second and a half '
            'of silence after the tone',
      );
      // Note 5: ~info on a buffer no file was loaded into.
      final rate = at('.f', 400, 780);
      final length = at('.f', 480, 780);
      final chans = at('.i', 560, 780);
      final name = at('.l', 400, 840);
      click(at('.b', 400, 640));
      until(() => number(rate) == 48000, reason: 'reported');
      expect(number(rate), 48000);
      expect(number(length), 2000);
      expect(number(chans), 1);
      expect(shown(name), isEmpty, reason: 'no file');
      // Note 4: written to the scratch folder and read back, which bangs
      // ~info.
      click(at('.m', 200, 320)); // write tone.wav
      final file = File(path.join(scratch.path, 'tone.wav'));
      await settle(
        () => file.existsSync() && file.lengthSync() > 100000,
        reason: 'written',
      );
      drain();
      click(at('.m', 440, 140)); // clear
      click(at('.m', 200, 260)); // setsize 500
      click(at('.m', 330, 320)); // read tone.wav
      await settle(() => shown(name) == 'tone.wav', reason: 'read');
      expect(number(length), 2000, reason: 'the file\'s length');
      expect(wave(wf).length, 2000);
      expect(wave(wf).peak, closeTo(1, 0.01), reason: 'the tone is back');
      // The header note: every message is carried out, in order. Five sent
      // with no render between them are one more than the patcher has room
      // for at a time, and the fifth, normalize, waits its turn.
      drain();
      click(at('.m', 200, 140)); // fill sin 220
      click(at('.m', 200, 200)); // apply hanning
      click(at('.m', 200, 140)); // fill sin 220
      click(at('.m', 320, 200)); // apply hanning half
      click(at('.m', 480, 200)); // normalize 0.3
      drain();
      expect(wave(wf).peak, closeTo(0.3, 0.001), reason: 'the fifth ran');
      // Read back, the middle was silent: half a window leaves it at half.
      expect(wave(wf).maxima[128], closeTo(0.15, 0.01), reason: 'the fourth');
    });

    test('play: whole, part, backward, over a time, a loop with no bang, '
        'pause and resume, and a position signal', () {
      open('play');
      // The buffer fills on load, in the background.
      filled('pluck', fadingTone);
      const full = 0.3 * panned;
      final count = at('.i', 240, 780);
      // The envelope of a play: per block, the loudest peak of it and the
      // next [w - 1], as a block is shorter than one cycle of the tone.
      // [blockAt] indexes it.
      List<double> env(double ms, [int w = 4]) {
        final p = peaks(blockAt(ms) + w - 1);
        return [
          for (var i = 0; i + w <= p.length; i++)
            p.sublist(i, i + w).reduce(math.max),
        ];
      }

      // When a play banged its end, in ms from now; null if it did not
      // within [ms].
      double? ended(double ms) {
        final before = number(count);
        for (var b = 1; b <= blockAt(ms); b++) {
          loudness(1);
          if (number(count) != before) return b * System.blockSize / 48;
        }
        return null;
      }

      // Note 1: the whole tone dying away, its first half, backward.
      expect(loudness(), lessThan(1e-4), reason: 'starts stopped');
      click(at('.m', 60, 400)); // 1
      var e = env(600);
      expect(e.first, closeTo(full, 0.003));
      expect(e[blockAt(500)], lessThan(0.75 * full), reason: 'dying away');
      expect(ended(600), closeTo(400, 12), reason: 'after a second');
      expect(number(count), 1);
      click(at('.m', 280, 400)); // start 0 500
      expect(loudness(4), closeTo(full, 0.003));
      expect(ended(600), closeTo(500, 12), reason: 'half a second');
      expect(number(count), 2);
      click(at('.m', 390, 400)); // start 1000 0
      e = env(900);
      expect(e.first, lessThan(0.01), reason: 'swelling');
      expect(e.last, greaterThan(0.9 * full));
      expect(ended(300), closeTo(100, 12), reason: 'after a second');
      expect(number(count), 3);
      click(at('.m', 60, 400)); // 1
      loudness(blockAt(300));
      click(at('.m', 170, 400)); // 0
      loudness(2);
      expect(loudness(), lessThan(1e-4), reason: 'stopped');
      expect(number(count), 3, reason: 'a stop is not an end');
      // Note 2: over two seconds, and over half a second.
      click(at('.m', 60, 460)); // start 0 1000 2000
      expect(ended(2300), closeTo(2000, 12), reason: 'two seconds');
      click(at('.m', 210, 460)); // start 0 1000 500
      expect(ended(700), closeTo(500, 12), reason: 'half a second');
      expect(number(count), 5);
      // Note 3: a loop never ends; pause holds, resume goes on.
      click(at('.m', 60, 520)); // loop 1
      click(at('.m', 280, 400)); // start 0 500
      e = env(2000);
      expect(e.every((v) => v > 0.1 * full), isTrue, reason: 'never stops');
      expect(
        [
          for (final t in [0, 500, 1000, 1500]) e[blockAt(t + 2.0)],
        ].every((v) => (v - full).abs() < 0.005),
        isTrue,
        reason: 'from the start every half second',
      );
      expect(number(count), 5, reason: 'a loop does not bang');
      click(at('.m', 390, 520)); // pause
      loudness(2);
      expect(loudness(), lessThan(1e-4), reason: 'paused');
      click(at('.m', 500, 520)); // resume
      expect(loudness(4), greaterThan(0.1 * full), reason: 'resumed');
      click(at('.m', 280, 520)); // stop
      click(at('.m', 170, 520)); // loop 0
      loudness(2);
      expect(loudness(), lessThan(1e-4), reason: 'stopped');
      // Note 4: a ramp from 0 to 1000 over four seconds, and back in 0.5.
      click(at('.m', 170, 840)); // 1000 4000
      // A quarter of 220 Hz: a cycle is 18 ms.
      e = env(4300, 8);
      expect(e[blockAt(100)], closeTo(full, 0.01), reason: 'the start');
      expect(
        e[blockAt(2000)],
        inInclusiveRange(0.4 * full, 0.8 * full),
        reason: 'half way in, half way down',
      );
      expect(e.last, lessThan(1e-4), reason: 'holding the last sample');
      click(at('.m', 280, 840)); // 0 500
      e = env(700);
      expect(e.reduce(math.max), closeTo(full, 0.01));
      expect(e.last, lessThan(1e-4), reason: 'holding the first sample');
      expect(number(count), 5, reason: 'a position never ends');
    });

    test('record: the whole buffer once, between two points, in a loop, '
        'appended, with its sync signal, played back', () {
      open('record');
      filled('take', (b) => b.frames == 96000);
      final sync = at('~number', 60, 620);
      // The ~number shows the sync signal a few ms late.
      double syncNow() => gateway.readSignalNumber(inst, sync)!.value;
      // The loudest sample in each [n]th of the buffer, read from the buffer
      // itself.
      final take = SampleBuffer.find('take')!;
      addTearDown(take.dispose);
      List<double> parts([int n = 4]) {
        final m = take.peaksMs(0, buckets: n, startMs: 0, lengthMs: 2000);
        return [
          for (var q = 0; q < n; q++) math.max(m.maxima[q], -m.minima[q]),
        ];
      }

      // The same in each quarter of what the ~waveform shows.
      final view = at('~waveform', 330, 460);
      List<double> shown() {
        final w = gateway.readWaveform(inst, view)!;
        final n = w.maxima.length ~/ 4;
        return [
          for (var q = 0; q < 4; q++)
            w.maxima.sublist(q * n, (q + 1) * n).reduce(math.max),
        ];
      }

      const siren = 0.5;
      expect(parts(), [0, 0, 0, 0], reason: 'an empty take');
      expect(shown(), [0, 0, 0, 0], reason: 'an empty view');
      expect(syncNow(), 0);
      // Note 1: two seconds, then it stops; the sync signal rises meanwhile.
      click(at('.m', 200, 140)); // 1
      loudness(blockAt(1000));
      var q = parts();
      expect(q[0], closeTo(siren, 0.01));
      expect(q[1], closeTo(siren, 0.01));
      expect(q[3], 0, reason: 'not there yet');
      var seen = shown();
      expect(seen[0], closeTo(siren, 0.01), reason: 'drawn as it is made');
      expect(seen[3], 0);
      expect(syncNow(), closeTo(0.5, 0.06));
      loudness(blockAt(1100));
      expect(parts().every((v) => (v - siren).abs() < 0.01), isTrue);
      expect(shown().every((v) => (v - siren).abs() < 0.01), isTrue);
      expect(syncNow(), 0, reason: 'stopped at the end');
      // Note 2: only the middle second.
      click(at('.m', 200, 340)); // clear
      until(() => parts().every((v) => v == 0), reason: 'cleared');
      click(at('.m', 200, 200)); // loopstart 500
      click(at('.m', 320, 200)); // loopend 1500
      click(at('.m', 200, 140)); // 1
      loudness(blockAt(1100));
      q = parts();
      expect(q.first, 0);
      expect(q[1], closeTo(siren, 0.01));
      expect(q[2], closeTo(siren, 0.01));
      expect(q.last, 0);
      seen = shown();
      expect(seen.first, 0, reason: 'the view shows the silence kept');
      expect(seen[1], closeTo(siren, 0.01));
      expect(seen.last, 0);
      expect(syncNow(), 0, reason: 'stopped at the end point');
      // ...played back: silence, the siren, silence.
      click(at('.m', 60, 680)); // 1
      const heard = siren * 0.3 * panned;
      expect(loudness(blockAt(400)), lessThan(1e-4));
      loudness(blockAt(200));
      expect(loudness(blockAt(800)), closeTo(heard, 0.003));
      loudness(blockAt(200));
      expect(loudness(blockAt(300)), lessThan(1e-4));
      // A loop goes on until 0, and plays back while it records.
      click(at('.m', 440, 200)); // reset
      click(at('.m', 200, 260)); // loop 1
      click(at('.m', 200, 140)); // 1
      loudness(blockAt(2500));
      expect(syncNow(), closeTo(0.25, 0.06), reason: 'round again');
      click(at('.m', 170, 680)); // loop 1, below
      click(at('.m', 60, 680)); // 1
      expect(level(blockAt(2000)), closeTo(heard, 0.003));
      expect(loudness(blockAt(1000)), closeTo(heard, 0.003));
      click(at('.m', 280, 680)); // 0, below
      click(at('.m', 310, 140)); // 0
      loudness(blockAt(100));
      expect(syncNow(), 0);
      click(at('.m', 310, 260)); // loop 0
      // append 1 carries on where the last recording stopped.
      click(at('.m', 200, 340)); // clear
      until(() => parts().every((v) => v == 0), reason: 'cleared');
      click(at('.m', 200, 140)); // 1
      loudness(blockAt(500));
      click(at('.m', 310, 140)); // 0
      click(at('.m', 420, 260)); // append 1
      loudness(blockAt(500));
      click(at('.m', 200, 140)); // 1
      loudness(blockAt(400));
      final tenths = parts(20);
      expect(
        tenths.sublist(0, 9).every((v) => (v - siren).abs() < 0.01),
        isTrue,
      );
      expect(
        tenths.sublist(9).every((v) => v == 0),
        isTrue,
        reason: 'half a second, then 0.4 s more',
      );
      expect(syncNow(), closeTo(0.45, 0.06));
    });

    test('groove-phasegroove: speeds, loop modes, loop points and the sync '
        'signal; a ramp playing the loop once per cycle', () {
      open('groove-phasegroove');
      filled('loop', fadingTone);
      const full = 0.3 * panned;
      // The ~number boxes show the sync signals about every 100 ms.
      double sync(int id) => gateway.readSignalNumber(inst, id)!.value;
      // The sync signal every [step] ms for [ms], and the loudest peak of each
      // step.
      ({List<double> sync, List<double> level}) follow(
        int id,
        double ms, [
        double step = 100,
      ]) {
        final s = <double>[];
        final l = <double>[];
        for (var t = 0.0; t < ms; t += step) {
          l.add(loudness(blockAt(step)));
          s.add(sync(id));
        }
        return (sync: s, level: l);
      }

      // Rising (or falling) by [by] each step, round the loop, give or take
      // one update of the number box.
      Matcher steps(double by) => predicate<List<double>>((s) {
        for (var i = 1; i < s.length; i++) {
          var d = s[i] - s[i - 1];
          d -= d.roundToDouble();
          if ((d - by).abs() > 0.06 && (d - 2 * by).abs() > 0.06 && d != 0) {
            return false;
          }
        }
        return true;
      }, 'moving by $by per step');

      expect(loudness(), lessThan(1e-4), reason: 'speed 0, phase 0');
      // Note 1: speed 1 plays the second once and stops.
      final s1 = at('~number', 200, 640);
      click(at('.m', 60, 400)); // 1
      var f = follow(s1, 1300);
      expect(f.level.first, closeTo(full, 0.003));
      expect(f.sync.sublist(0, 9), steps(0.1));
      expect(f.level.last, lessThan(1e-4), reason: 'stopped at the end');
      expect(f.sync.last, 0, reason: 'no sync once stopped');
      click(at('.m', 200, 460)); // startloop
      f = follow(s1, 300);
      expect(f.level.first, closeTo(full, 0.003), reason: 'from the start');
      expect(f.sync.last, closeTo(0.25, 0.12));
      click(at('.m', 310, 460)); // stop
      loudness(4);
      expect(loudness(), lessThan(1e-4), reason: 'stopped');
      // Note 2: loop 1 goes round once a second; twice at speed 2; backward.
      click(at('.m', 310, 520)); // loop 1
      click(at('.m', 200, 460)); // startloop
      f = follow(s1, 2400);
      expect(f.level.every((v) => v > 1e-3), isTrue, reason: 'never stops');
      expect(
        [
          f.level[0],
          f.level[10],
          f.level[20],
        ].every((v) => (v - full).abs() < 0.005),
        isTrue,
        reason: 'from the loop start every second',
      );
      click(at('.m', 170, 400)); // 2
      f = follow(s1, 1000);
      expect(f.sync, steps(0.2));
      click(at('.m', 390, 400)); // -1
      f = follow(s1, 1000);
      expect(f.sync, steps(-0.1));
      // loop 2 swings back and forth.
      click(at('.m', 420, 520)); // loop 2
      click(at('.m', 60, 400)); // 1
      f = follow(s1, 2000);
      final top = f.sync.indexOf(f.sync.reduce(math.max));
      expect(f.sync[top], greaterThan(0.85));
      expect(top, inInclusiveRange(1, 18), reason: 'turned round');
      expect(
        f.sync.sublist(top + 1, math.min(top + 6, f.sync.length)),
        everyElement(lessThan(f.sync[top])),
        reason: 'going back',
      );
      // setloop 250 750: half a second round and round.
      click(at('.m', 310, 520)); // loop 1
      click(at('.m', 200, 580)); // setloop 250 750
      f = follow(s1, 1000);
      expect(f.sync, steps(0.2), reason: 'half a second a loop');
      expect(
        f.level.reduce(math.max),
        lessThan(0.95 * full),
        reason: 'past the loudest start',
      );
      click(at('.m', 340, 580)); // reset
      click(at('.m', 310, 460)); // stop
      loudness(4);
      expect(loudness(), lessThan(1e-4));
      // Note 4: the ramp plays the loop once per cycle.
      final s2 = at('~number', 200, 1020);
      click(at('.m', 170, 780)); // 1 Hz
      f = follow(s2, 2000);
      expect(f.sync, steps(0.1));
      expect(
        [f.level[0], f.level[10]].every((v) => (v - full).abs() < 0.005),
        isTrue,
        reason: 'from the start once a second',
      );
      click(at('.m', 280, 780)); // 2 Hz
      f = follow(s2, 1000);
      expect(f.sync, steps(0.2));
      click(at('.m', 390, 780)); // -1 Hz
      f = follow(s2, 1000);
      expect(f.sync, steps(-0.1));
      // Note 5: a quarter second loop stretched over the whole cycle.
      click(at('.m', 170, 780)); // 1 Hz
      click(at('.m', 200, 900)); // setloop 0 250
      f = follow(s2, 2000);
      expect(f.sync, steps(0.1), reason: 'still once a second');
      expect(
        f.level.every((v) => v > 0.85 * full),
        isTrue,
        reason: 'the first quarter second never dies away',
      );
      click(at('.m', 320, 900)); // reset
      click(at('.m', 60, 780)); // 0 Hz
      f = follow(s2, 500);
      expect(f.sync.last, f.sync[2], reason: 'standing still');
    });

    test('peek-index-poke: lists write, an index reads, a value then an '
        'index writes; a counter plays the steps; a signal written in', () {
      open('peek-index-poke');
      // Sized to eight samples, then each set to 440.
      filled(
        'steps',
        (b) =>
            b.frames == 8 &&
            b.peaks(0, buckets: 8).minima.every((v) => v == 440),
      );
      final index = at('.i', 60, 440);
      final value = at('.f', 200, 440);
      final read = at('.f', 60, 560);
      double peek(int i) {
        gateway.sendInt(inst, index, 0, i);
        return number(read);
      }

      // Note 1: every step starts at 440; the lists write a melody.
      expect([for (var i = 0; i < 8; i++) peek(i)], everyElement(440));
      expect(peek(8), 440, reason: 'outside the buffer: nothing sent');
      final lists = [
        for (final y in [320.0, 380.0])
          for (final x in [60.0, 170.0, 280.0, 390.0]) at('.m', x, y),
      ];
      lists.forEach(click);
      const melody = [220.0, 330.0, 440.0, 550.0, 660.0, 550.0, 440.0, 330.0];
      expect([for (var i = 0; i < 8; i++) peek(i)], melody);
      // A value in the middle inlet is written at the next index.
      gateway.sendFloat(inst, value, 0, 880);
      expect(
        peek(2),
        330,
        reason:
            'nothing sent on a write: the box keeps '
            'the last sample read',
      );
      expect(peek(2), 880, reason: 'the value was used once');
      // Note 2: ~index plays them in turn, a quarter second each.
      final freq = at('~number', 200, 760);
      double now() => gateway.readSignalNumber(inst, freq)!.value;
      final seen = <double>[];
      for (var i = 0; i < 16; i++) {
        loudness(blockAt(125));
        seen.add(now());
      }
      // Each step shows twice, for a quarter second, in the melody's order.
      final steps = [
        for (var i = 0; i < seen.length; i++)
          if (i == 0 || seen[i] != seen[i - 1]) seen[i],
      ];
      expect(steps.length, inInclusiveRange(8, 9), reason: '$seen');
      final written = [...melody]..[2] = 880.0;
      final round = [
        ...written,
        ...written,
        ...written,
      ].map((v) => '$v').join(' ');
      expect(
        round,
        contains(steps.map((v) => '$v').join(' ')),
        reason: '$seen',
      );
      expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
      gateway.sendInt(inst, at('.t', 200, 820), 0, 1);
      expect(level(), closeTo(0.2 * panned, 0.002));
      // Note 3: ~poke at 3 follows the ~cycle; -1 stops.
      click(at('.m', 200, 1280)); // 3
      final s3 = <double>[];
      for (var i = 0; i < 36; i++) {
        loudness(blockAt(125));
        s3.add(peek(3));
      }
      // An eighth of a second apart, over more than a cycle of the 0.25 Hz
      // ~cycle: its top and bottom, whatever its phase when the buffer was
      // filled.
      expect(s3.reduce(math.max), closeTo(640, 5));
      expect(s3.reduce(math.min), closeTo(240, 5));
      expect(peek(2), 880, reason: 'only step 3');
      click(at('.m', 420, 1280)); // -1
      final held = peek(3);
      loudness(blockAt(500));
      expect(peek(3), held, reason: 'the last value written');
      click(at('.m', 310, 1280)); // 7
      loudness(blockAt(300));
      expect(peek(7), isNot(330), reason: 'written');
      expect(peek(7), inInclusiveRange(240, 640));
      expect(peek(3), held);
    });

    test('wave-2d-wave: a cycle in a buffer scanned by a phasor, its region, '
        'its interpolation; rows morphed by a second phase', () {
      open('wave-2d-wave');
      // The buffers fill on load, in the background. cyc: the 48 samples of
      // fill sin 1, every one of its first half at or above 0.
      bool oneCycle(SampleBuffer b) {
        final h = b.peaks(0, buckets: 2);
        return h.maxima.length == 2 &&
            h.maxima.first > 0.99 &&
            h.minima.first > -0.01;
      }

      filled('cyc', oneCycle);
      // morph: 256 samples, eight cycles, a hanning window over them all,
      // which leaves the first eighth all but silent.
      filled('morph', (b) {
        if (b.frames != 256) return false;
        final m = b.peaks(0, buckets: 8).maxima;
        return m.first < 0.5 && m.reduce(math.max) > 0.9;
      });
      // The newest trace of a ~scope, 2 samples a point, triggered on a rise
      // (through 0.5 on the first, which keeps the old trace of a wave that
      // never rises through it; through 0 on the second): each point's
      // minimum, and each point's maximum.
      ({List<double> min, List<double> max}) trace(int id) {
        loudness(blockAt(200));
        final t = gateway.readScope(inst, id)!;
        return (min: [...t.first], max: [...t.second]);
      }

      // Rising zero crossings in a trace of 256 samples: about 1.2 for a
      // 220 Hz cycle.
      int cycles(int id) {
        final m = trace(id).min;
        var n = 0;
        for (var i = 1; i < m.length; i++) {
          if (m[i - 1] < 0 && m[i] >= 0) n++;
        }
        return n;
      }

      // How many different values a trace's 256 numbers hold.
      int distinct(({List<double> min, List<double> max}) t) =>
          [...t.min, ...t.max].map((x) => x.toStringAsFixed(4)).toSet().length;

      final sc = at('~scope', 300, 520);
      // Note 1: a sine from the table, heard with the toggle on.
      expect(loudness(), lessThan(1e-4), reason: 'the toggles start off');
      var t = trace(sc);
      expect(t.max.reduce(math.max), closeTo(1, 0.01));
      expect(t.min.reduce(math.min), closeTo(-1, 0.01));
      expect(cycles(sc), inInclusiveRange(1, 2), reason: '220 Hz');
      gateway.sendInt(inst, at('.t', 200, 500), 0, 1);
      expect(level(), closeTo(0.2 * panned, 0.002));
      click(at('.m', 200, 200)); // fill sin 2
      // Two cycles: the first half dips to -1.
      filled('cyc', (b) => b.peaks(0, buckets: 2).minima.first < -0.99);
      expect(cycles(sc), inInclusiveRange(2, 3), reason: 'an octave up');
      click(at('.m', 310, 200)); // apply hanning
      filled('cyc', (b) => b.peaks(0, buckets: 8).maxima.first < 0.5);
      expect(level(), lessThan(0.9 * 0.2 * panned), reason: 'rounded off');
      click(at('.m', 60, 200)); // fill sin 1
      filled('cyc', oneCycle);
      // Note 2: the upper half of the sine as the whole cycle.
      click(at('.m', 200, 380)); // 0 0.5
      t = trace(sc);
      expect(t.min.reduce(math.min), closeTo(0, 0.01), reason: 'never below');
      expect(t.max.reduce(math.max), closeTo(1, 0.01));
      expect(cycles(sc), lessThanOrEqualTo(2), reason: 'the same pitch');
      click(at('.m', 310, 380)); // 0.25 0.75
      t = trace(sc);
      expect(t.max.reduce(math.max), closeTo(1, 0.02));
      expect(t.min.reduce(math.min), closeTo(-1, 0.02));
      click(at('.m', 420, 380)); // 0 0
      // Note 3: a staircase of the 48 samples, or smooth lines and curves.
      expect(distinct(trace(sc)), greaterThan(200));
      click(at('.m', 200, 440)); // interp 0
      expect(distinct(trace(sc)), lessThan(60), reason: 'steps');
      click(at('.m', 420, 440)); // interp 4
      expect(distinct(trace(sc)), greaterThan(200));
      click(at('.m', 310, 440)); // interp 1
      gateway.sendInt(inst, at('.t', 200, 500), 0, 0);
      loudness(10);
      expect(loudness(), lessThan(1e-4));
      // Note 4: the rows swell and fade every four seconds.
      final sc2 = at('~scope', 300, 1000);
      gateway.sendInt(inst, at('.t', 560, 900), 0, 1);
      final levels = [for (var i = 0; i < 16; i++) loudness(blockAt(250))];
      final loudest = levels.reduce(math.max);
      expect(loudest, closeTo(0.2 * panned, 0.01), reason: 'the middle rows');
      final top = levels.indexOf(loudest);
      // The middle rows span more than one reading, so the loudest one can sit
      // beside the exact middle: take the quietest around two seconds on.
      expect(
        [for (var i = 7; i <= 9; i++) levels[(top + i) % 16]].reduce(math.min),
        lessThan(0.25 * loudest),
        reason: 'two seconds on, the outer rows',
      );
      expect(cycles(sc2), inInclusiveRange(1, 2), reason: 'a cycle per row');
      // Note 5: rows 1, the eight cycles in one pass.
      click(at('.m', 340, 900)); // rows 1
      expect(cycles(sc2), inInclusiveRange(8, 11), reason: '1760 Hz');
      click(at('.m', 450, 900)); // rows 8
      expect(cycles(sc2), inInclusiveRange(1, 2));
    });

    test('lookup: a soft curve bending a sine more as it is driven harder, '
        'a curve an octave up, half a table, the offset filtered out', () {
      open('lookup');
      // The curve is drawn on load, in the background: half a cosine, then
      // turned the right way up, from -1 to 1.
      bool rising(SampleBuffer b) {
        final m = b.peaks(0, buckets: 4).maxima;
        return m.length == 4 && m.first < -0.5 && m.last > 0.99;
      }

      filled('curve', rising);
      final sc = at('~scope', 300, 660);
      // The ~scope's newest trace (4 samples a point, free running): its
      // top and bottom, how full it is (the mean of |x| over the peak: 0.64
      // for a sine, more for a rounder wave), and how many times it rises
      // through its middle: 512 samples hold 2.3 cycles of 220 Hz.
      ({double top, double bottom, double fullness, int rises}) shape() {
        loudness(blockAt(200));
        final t = gateway.readScope(inst, sc)!;
        final v = [...t.first, ...t.second];
        final top = v.reduce(math.max);
        final bottom = v.reduce(math.min);
        final peak = math.max(top, -bottom);
        final mean = v.map((x) => x.abs()).reduce((a, b) => a + b) / v.length;
        final mid = (top + bottom) / 2;
        var n = 0;
        for (var i = 1; i < t.first.length; i++) {
          if (t.first[i - 1] < mid && t.first[i] >= mid) n++;
        }
        return (top: top, bottom: bottom, fullness: mean / peak, rises: n);
      }

      const out = 0.2 * panned;
      expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
      gateway.sendInt(inst, at('.t', 200, 640), 0, 1);
      // Notes 1 and 2: sin(pi/2 x) at 0.5, 0.25 and 1.
      var s = shape();
      expect(s.top, closeTo(0.707, 0.01));
      expect(level(), closeTo(0.707 * out, 0.003));
      click(at('.m', 200, 400)); // 0.25
      final clean = shape();
      expect(clean.top, closeTo(0.383, 0.01), reason: 'a little louder');
      expect(level(), closeTo(0.383 * out, 0.003));
      click(at('.m', 420, 400)); // 1
      s = shape();
      expect(s.top, closeTo(1, 0.01));
      expect(s.bottom, closeTo(-1, 0.01));
      expect(s.fullness, greaterThan(clean.fullness + 0.05), reason: 'rounded');
      click(at('.m', 310, 400)); // 0.5
      // Note 3: a whole cosine, an octave up.
      click(at('.m', 440, 260)); // fill cos 1
      // A whole cosine: from 1, down to -1 and back.
      filled('curve', (b) => b.peaks(0, buckets: 4).maxima.first > 0.99);
      s = shape();
      expect(s.rises, inInclusiveRange(4, 5), reason: 'twice as many cycles');
      expect(s.top, lessThan(0.05), reason: 'all below 0');
      // Note 4: the offset filtered out, the tone heard.
      expect(level(), greaterThan(0.6 * 0.5 * out));
      click(at('.m', 200, 260)); // fill cos 1 2
      click(at('.m', 320, 260)); // apply gain -1
      filled('curve', rising);
      s = shape();
      expect(s.rises, inInclusiveRange(2, 3));
      expect(s.top, closeTo(0.707, 0.01));
      // Half the table: bent one way only.
      click(at('.m', 200, 520)); // size 240
      s = shape();
      expect(s.top, lessThan(-0.3), reason: 'the lower half of the curve');
      expect(s.bottom, closeTo(-0.92, 0.02));
      click(at('.m', 310, 520)); // size 512
      expect(shape().top, closeTo(0.707, 0.01));
    });
  });

  test('every spectral type that works outside a ~pfft has a tutorial '
      '(#584)', () {
    for (final type in [
      '~fft',
      '~ifft',
      '~vectral',
      '~frameaverage',
      '~framesmooth',
      '~frame',
      '~framesnap',
    ]) {
      expect(index.hasTutorial(type), isTrue, reason: type);
    }
  });

  // Played the way the app plays a tutorial, as the delay group does: mounted
  // on master, one offline block at a time. A spectrum streams out of a ~fft a
  // bin per sample, so the tutorials draw a frame on a ~scope of 256 points,
  // two bins a point: the frames are read off those scopes, the sound off the
  // master meter's per-block peak.
  group('spectral tutorials (#584) sound the way their notes say', () {
    late int inst;
    late PatcherGraphSnapshot graph;

    List<double> peaks(int blocks) => [
      for (var i = 0; i < blocks; i++)
        (() {
          System.instance
            ..renderOffline(1)
            ..update();
          return Channel.master.peakLinearPost();
        })(),
    ];
    double loudness([int blocks = 60]) => peaks(blocks).reduce(math.max);
    double level([int blocks = 100]) {
      loudness(100);
      return loudness(blocks);
    }

    int blockAt(double ms) => (ms * 48 / System.blockSize).floor();
    // A patch reaches each side of the master at √½ of its level.
    const panned = math.sqrt1_2;

    void open(String slug) {
      inst = gateway.createInstance();
      gateway.parseJson(inst, jsonEncode(load(slug).payload.dump));
      graph = gateway.enumerate(inst);
      gateway.mountAsSource(inst);
      waitUntil(() => gateway.isSourceReady(inst), step: () => loudness(1));
      expect(gateway.isSourceReady(inst), isTrue, reason: '$slug mounted');
      loudness(20);
    }

    tearDown(() {
      gateway.disposeInstance(inst);
      loudness(20);
    });

    int at(String type, double x, double y) => graph.objects
        .firstWhere(
          (o) => o.type == type && o.position == Offset(x, y),
          orElse: () => throw StateError('no $type at ($x, $y)'),
        )
        .handleId;
    void click(int id) => gateway.sendBang(inst, id, 0);
    void toggle(int id, bool on) => gateway.sendInt(inst, id, 0, on ? 1 : 0);
    // The newest trace of a waveform ~scope: every point's maximum, and its
    // minimum.
    List<double> tops(int scope) => gateway.readScope(inst, scope)!.second;
    List<double> bottoms(int scope) => gateway.readScope(inst, scope)!.first;
    // The points of a spectrum scope above [floor]: a frame's peaks.
    Map<int, double> peaksOf(int scope, [double floor = 0.5]) {
      final t = tops(scope);
      return {
        for (var i = 0; i < t.length; i++)
          if (t[i] > floor) i: t[i],
      };
    }

    // Point [point] of two scopes, read every block for [ms].
    ({List<double> a, List<double> b}) follow(
      int a,
      int b,
      int point,
      double ms,
    ) {
      final ra = <double>[];
      final rb = <double>[];
      for (var i = 0; i < blockAt(ms); i++) {
        loudness(1);
        ra.add(tops(a)[point]);
        rb.add(tops(b)[point]);
      }
      return (a: ra, b: rb);
    }

    // The first block of [a] that drops below [low] after it was above
    // [high], or -1.
    int edge(List<double> a, {double low = 0.05, double high = 0.95}) {
      for (var i = 1; i < a.length; i++) {
        if (a[i] < low && a.sublist(0, i).any((v) => v > high)) return i;
      }
      return -1;
    }

    // How many blocks [b] stays above [high] after [a] stops, and how many
    // it takes to reach [top] after [a] starts again (-1 when [a] does not
    // within the reading): how long a smoothed bin takes to fall and to
    // rise.
    ({int fall, int rise}) lag(
      ({List<double> a, List<double> b}) r, {
      double high = 0.05,
      double top = 0.95,
    }) {
      final full = r.a.reduce(math.max);
      final off = edge(r.a, high: 0.95 * full);
      expect(off, greaterThan(0), reason: 'the beep stopped');
      var fall = 0;
      while (off + fall < r.b.length && r.b[off + fall] > high) {
        fall++;
      }
      final on = r.a.indexWhere((v) => v > 0.95 * full, off);
      var rise = -1;
      if (on >= 0) {
        rise = 0;
        while (on + rise < r.b.length && r.b[on + rise] < top) {
          rise++;
        }
        if (on + rise == r.b.length) rise = -1;
      }
      return (fall: fall, rise: rise);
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

    test('fft and ifft: a peak on its bin and its mirror, between two bins '
        'a leak, the round trip at its own level, bins kept above a '
        'threshold', () {
      open('fft-ifft');
      expect(loudness(), lessThan(1e-4), reason: 'the toggles start off');
      final frame = at('~scope', 380, 260);
      // Note 1: 750 Hz is bin 8, point 4, mirrored at bin 504; 1500 is 16.
      loudness(40);
      var p = peaksOf(frame);
      expect(p.keys, [4, 252]);
      expect(p.values, everyElement(closeTo(1, 0.01)));
      click(at('.m', 310, 140)); // 1500
      loudness(40);
      p = peaksOf(frame);
      expect(p.keys, [8, 248]);
      expect(p.values, everyElement(closeTo(1, 0.01)));
      toggle(at('.t', 60, 140), true);
      expect(level(), closeTo(0.1 * panned, 0.002));
      toggle(at('.t', 60, 140), false);
      // Note 2: 820 Hz falls between bins 8 and 9 and leaks.
      click(at('.m', 420, 140)); // 820
      loudness(40);
      final t = tops(frame);
      expect(t[4], inInclusiveRange(0.8, 0.95), reason: 'off its bin');
      expect(t[3], greaterThan(0.1), reason: 'the leak below');
      expect(t[5], greaterThan(0.1), reason: 'the leak above');
      loudness(40);
      // Notes 3 and 4: a 187.5 Hz sawtooth, its harmonics on the
      // spectroscope (16 of its bins apart), at its own level.
      toggle(at('.t', 60, 520), true);
      final spec = at('~spectroscope', 380, 880);
      List<double> harmonics() {
        loudness(100);
        final b = gateway.readSpectrum(inst, spec)!.bins;
        return [
          for (var n = 1; n <= 10; n++)
            b.sublist(16 * n - 2, 16 * n + 3).reduce(math.max),
        ];
      }

      expect(level(), closeTo(0.2 * panned, 0.005), reason: 'its own level');
      var h = harmonics();
      expect(h, everyElement(greaterThan(0.05)), reason: 'all ten');
      click(at('.m', 310, 520)); // 30
      h = harmonics();
      expect(h.sublist(0, 5), everyElement(greaterThan(0.1)), reason: '$h');
      expect(h.sublist(5), everyElement(lessThan(1e-3)), reason: '$h');
      click(at('.m', 420, 520)); // 60
      h = harmonics();
      expect(h.sublist(0, 2), everyElement(greaterThan(0.25)), reason: '$h');
      expect(h.sublist(2), everyElement(lessThan(1e-3)), reason: '$h');
      click(at('.m', 200, 520)); // 0
      expect(harmonics(), everyElement(greaterThan(0.05)));
    });

    test('vectral: frames passed through, a straight ten-frame ramp that '
        'curves once noise comes in, a slide that lingers into a tail, '
        'clipped steps, clear', () {
      open('vectral');
      expect(loudness(), lessThan(1e-4), reason: 'the toggles start off');
      final raw = at('~scope', 380, 520);
      final smooth = at('~scope', 380, 680);
      // The beep is bin 16, point 8. Note 1: rampsmooth 1 passes it through.
      var r = follow(raw, smooth, 8, 1100);
      for (var i = 0; i < r.a.length; i++) {
        expect(r.b[i], closeTo(r.a[i], 0.01), reason: 'block $i');
      }
      // Note 2: ten frames of 512 samples, four blocks each, each way.
      click(at('.m', 350, 140)); // rampsmooth 10
      r = follow(raw, smooth, 8, 1100);
      var l = lag(r);
      expect(l.fall, inInclusiveRange(32, 44), reason: 'ten frames down');
      expect(l.rise, inInclusiveRange(32, 44), reason: 'ten frames up');
      toggle(at('.t', 60, 200), true); // noise
      r = follow(raw, smooth, 8, 1100);
      expect(
        lag(r).fall,
        greaterThan(80),
        reason: 'every frame starts a new ramp: a curve',
      );
      // Note 3: slide 1 20 rises at once and lingers.
      click(at('.m', 500, 140)); // slide 1 20
      r = follow(raw, smooth, 8, 2100);
      l = lag(r, top: 0.9);
      expect(l.fall, greaterThan(150), reason: 'still there a beep later');
      expect(l.rise, lessThanOrEqualTo(8), reason: 'up at once');
      // ...and on the toggle the beep rings on into the silence after it.
      toggle(at('.t', 60, 140), true);
      var top = 0.0;
      var beeping = false;
      for (var i = 0; i < blockAt(1100); i++) {
        top = math.max(top, loudness(1));
        if (tops(raw)[8] > 0.95) beeping = true;
        if (beeping && tops(raw)[8] < 0.05) break;
      }
      expect(tops(raw)[8], lessThan(0.05), reason: 'the beep stopped');
      expect(top, greaterThan(0.1 * panned), reason: 'the beep heard');
      final tail = peaks(blockAt(100));
      expect(
        tail.sublist(tail.length - 8).reduce(math.max),
        greaterThan(top / 4),
        reason: 'still ringing a tenth of a second later',
      );
      toggle(at('.t', 60, 140), false);
      // Clear sets every stored value to 0: caught in a lingering peak.
      for (var i = 0; i < blockAt(1000); i++) {
        loudness(1);
        if (tops(raw)[8] < 0.05 && tops(smooth)[8] > 0.5) break;
      }
      expect(tops(smooth)[8], greaterThan(0.5), reason: 'a lingering peak');
      click(at('.m', 370, 200)); // clear
      loudness(12);
      expect(tops(smooth)[8], lessThan(0.15), reason: 'cleared');
      // Note 4: deltaclip -16 8: 32 frames up, 16 down.
      click(at('.m', 200, 200)); // deltaclip -16 8
      r = follow(raw, smooth, 8, 2100);
      l = lag(r, high: 0.05, top: 0.95);
      expect(l.fall, inInclusiveRange(56, 72), reason: '16 frames down');
      expect(l.rise, inInclusiveRange(116, 136), reason: '32 frames up');
    });

    test('frameaverage and framesmooth: a burst built up and let go over '
        'eight frames, swelling in on the toggle; harmonics merged into a '
        'curve that only looks back', () {
      open('frameaverage-framesmooth');
      expect(loudness(), lessThan(1e-4), reason: 'the toggles start off');
      final raw = at('~scope', 380, 320);
      final avg = at('~scope', 380, 440);
      final smooth = at('~scope', 380, 560);
      // Note 1: the first harmonic, bin 4, point 2, averaged over eight
      // frames (32 blocks) each way.
      final r = follow(raw, avg, 2, 1100);
      final full = r.a.reduce(math.max);
      expect(full, closeTo(0.635, 0.01), reason: 'a sawtooth at 1');
      expect(r.b.reduce(math.max), closeTo(full, 0.01), reason: 'all of it');
      final l = lag(r, high: 0.02, top: 0.98 * full);
      expect(l.fall, inInclusiveRange(24, 36), reason: 'eight frames down');
      expect(l.rise, inInclusiveRange(24, 36), reason: 'eight frames up');
      // Note 2: heard, at the sawtooth's own level once it has built up,
      // and clear starting the average again from 0.
      // The master peak of every block where the burst has built up: the
      // sawtooth at its own level. (After a burst, its last frames come back
      // with the phases of silence, a louder noisy tail.)
      toggle(at('.t', 60, 140), true);
      final steady = <double>[];
      for (var i = 0; i < blockAt(1000); i++) {
        final heard = loudness(1);
        if (tops(avg)[2] > 0.98 * full && tops(raw)[2] > 0.98 * full) {
          steady.add(heard);
        }
      }
      steady.sort();
      expect(steady.length, greaterThan(40), reason: 'a burst built up');
      expect(steady[steady.length ~/ 2], closeTo(0.2 * panned, 0.005));
      for (var i = 0; i < blockAt(1000); i++) {
        loudness(1);
        if (tops(avg)[2] > 0.98 * full && tops(raw)[2] > 0.98 * full) break;
      }
      loudness(4);
      click(at('.m', 280, 140)); // clear
      loudness(8);
      expect(tops(raw)[2], closeTo(full, 0.01), reason: 'still sounding');
      expect(tops(avg)[2], lessThan(0.5 * full), reason: 'built up again');
      toggle(at('.t', 60, 140), false);
      // Note 3: the comb of harmonics, every other point, merged; the
      // average looks back only, so bin 4 is the mean of bins 0 to 4.
      for (var i = 0; i < blockAt(1000); i++) {
        loudness(1);
        if (tops(raw)[2] > 0.98 * full) break;
      }
      loudness(8);
      final comb = tops(raw);
      final curve = tops(smooth);
      for (final gap in [3, 5, 7, 9]) {
        expect(comb[gap], lessThan(0.01), reason: 'between harmonics');
        expect(curve[gap], greaterThan(0.04), reason: 'filled in');
      }
      expect(curve[2], closeTo(full / 5, 0.01), reason: 'bins 0 to 4');
      expect(curve[12], lessThan(curve[4]), reason: 'falling');
      toggle(at('.t', 170, 140), true);
      expect(loudness(blockAt(1000)), greaterThan(0.02));
    });

    test('frame and framesnap: lists as harmonics of 375 Hz, a fill value, '
        'a block frozen and held, a snapshot every quarter second', () {
      open('frame-framesnap');
      expect(loudness(), lessThan(1e-4), reason: 'the toggles start off');
      final wave = at('~scope', 380, 380);
      // Note 1: 0 1 is a cosine at 375 Hz, two cycles on the scope, starting
      // at its top as a block starts.
      click(at('.m', 200, 140)); // 0 1
      loudness(8);
      expect(tops(wave).first, closeTo(0.3, 0.005));
      expect(tops(wave).reduce(math.max), closeTo(0.3, 0.005));
      expect(bottoms(wave).reduce(math.min), closeTo(-0.3, 0.005));
      expect(cycles(wave), 2);
      toggle(at('.t', 60, 140), true);
      expect(level(), closeTo(0.3 * 0.2 * panned, 0.002));
      click(at('.m', 310, 140)); // 0 0 1
      loudness(8);
      expect(cycles(wave), 4);
      click(at('.m', 420, 140)); // 0 0 0 0 1
      loudness(8);
      expect(cycles(wave), 8);
      // Note 2: harmonics in cosine phase add up at the start of a block.
      click(at('.m', 200, 200)); // the sawtooth's
      loudness(8);
      expect(tops(wave).first, closeTo(0.3 * 2.45, 0.01));
      click(at('.m', 200, 260)); // the square's
      loudness(8);
      final odd = tops(wave).first;
      expect(odd, closeTo(0.3 * 1.67, 0.01));
      click(at('.m', 200, 320)); // fill 0.005
      loudness(8);
      // The 120 bins after the eight of the list, 0.005 each.
      expect(tops(wave).first, closeTo(odd + 0.3 * 0.6, 0.01));
      click(at('.m', 330, 320)); // fill 0
      loudness(8);
      expect(tops(wave).first, closeTo(odd, 0.01));
      toggle(at('.t', 60, 140), false);
      // Note 3: nothing frozen yet; a bang freezes the next whole block.
      final frozen = at('~scope', 380, 880);
      loudness(8);
      expect(tops(frozen).reduce(math.max), 0);
      click(at('.b', 280, 680));
      loudness(8);
      final held = tops(frozen);
      expect(held.reduce(math.max), greaterThan(0.9), reason: 'a triangle');
      expect(cycles(frozen), 2, reason: 'one cycle a block');
      loudness(blockAt(1000));
      expect(tops(frozen), held, reason: 'held while the source moves');
      toggle(at('.t', 60, 680), true);
      expect(level(), closeTo(0.2 * panned, 0.005), reason: 'the live wave');
      toggle(at('.t', 60, 680), false);
      toggle(at('.t', 170, 680), true);
      expect(level(), closeTo(0.2 * panned, 0.005), reason: 'the frozen one');
      // Note 4: interval 250 moves it on in steps; stop holds it again.
      click(at('.m', 390, 680)); // interval 250
      loudness(blockAt(300));
      final step = tops(frozen);
      expect(step, isNot(held), reason: 'a new snapshot');
      loudness(blockAt(300));
      expect(tops(frozen), isNot(step), reason: 'and another');
      click(at('.m', 530, 680)); // stop
      loudness(8);
      final stopped = tops(frozen);
      loudness(blockAt(600));
      expect(tops(frozen), stopped, reason: 'held again');
    });

    // Inside a ~pfft (#652), what comes out of the box is drawn on a
    // ~spectroscope of 4096 points, 11.7 Hz a bin at 48000 Hz.

    // The newest frame of [scope] after 300 ms: long enough for its 4096
    // sample window to hold only what plays now.
    PatchSpectrumFrame spectrum(int scope) {
      loudness(blockAt(300));
      final f = gateway.readSpectrum(inst, scope)!;
      expect(f.isEmpty, isFalse, reason: 'the spectroscope drew a frame');
      return f;
    }

    // The magnitude of [f] at [hz]: its largest bin within one of [hz].
    double mag(PatchSpectrumFrame f, double hz) {
      final bin = (hz / f.binFrequency(1)).round();
      return f.bins.sublist(bin - 1, bin + 2).reduce(math.max);
    }

    test('frameaverage and framesmooth inside a ~pfft (#652): bursts built '
        'up and let go over eight hops; harmonics spread evenly to both '
        'sides, on multiples of the hop rate', () {
      open('frameaverage-framesmooth');
      expect(loudness(), lessThan(1e-4), reason: 'the toggles start off');
      // Note 4: smooth, the bursts through ~frameaverage 8 on the magnitudes
      // of 2048 sample frames, a hop of 512 samples (four blocks).
      toggle(at('.t', 560, 700), true);
      final p = peaks(blockAt(1500));
      final steady = p.reduce(math.max);
      expect(
        p.where((v) => v > 0.95 * 0.2 * panned).length,
        greaterThan(40),
        reason: 'a burst at the sawtooth level: $steady',
      );
      // From the first sound of a burst to its full level, and from the
      // last full block to silence: eight hops, and a frame, each way.
      // (The toggle comes on wherever the bursts are: start at a gap.)
      final start = p.indexWhere(
        (v) => v > 0.01,
        p.indexWhere((v) => v < 1e-3),
      );
      final full = p.indexWhere((v) => v > 0.95 * 0.2 * panned, start);
      expect(full - start, inInclusiveRange(28, 48), reason: 'swelling in');
      final last = p.lastIndexWhere(
        (v) => v > 0.95 * 0.2 * panned,
        p.indexWhere((v) => v < 0.001, full) - 1,
      );
      final quiet = p.indexWhere((v) => v < 0.005, last);
      expect(quiet - last, inInclusiveRange(28, 52), reason: 'dying away');
      toggle(at('.t', 560, 700), false);
      loudness(blockAt(300));
      expect(loudness(), lessThan(1e-4));
      // ...envelope, ~framesmooth 9 centred: each harmonic on its bin, with
      // four 11.7 Hz bins (46.875 Hz) to either side at the same level, and
      // nothing where a trailing window would have put it.
      final spec = at('~spectroscope', 460, 880);
      final f = spectrum(spec);
      for (final hz in [375.0, 750.0, 1125.0]) {
        final below = mag(f, hz - 46.875);
        final above = mag(f, hz + 46.875);
        expect(mag(f, hz), greaterThan(0.05), reason: '$hz Hz on its bin');
        expect(below, closeTo(above, 0.005), reason: '$hz Hz: evenly');
        expect(below, greaterThan(0.3 * mag(f, hz)), reason: '$hz: spread');
        expect(mag(f, hz + 93.75), lessThan(0.005), reason: '$hz: centred');
        expect(mag(f, hz - 93.75), lessThan(0.005), reason: '$hz: centred');
      }
      // What the smoothing fills in sounds only on multiples of 46.875 Hz,
      // every fourth spectroscope bin (its window spreads each to the next
      // bin on either side): nothing halfway between.
      for (var b = 26; b < 128; b += 4) {
        expect(f.bins[b], lessThan(0.005), reason: 'bin $b');
      }
      toggle(at('.t', 580, 820), true);
      expect(level(), inInclusiveRange(0.05, 0.15), reason: 'heard, safely');
      toggle(at('.t', 580, 820), false);
      loudness(blockAt(300));
      expect(loudness(), lessThan(1e-4));
    });

    test('frame and framesnap inside a ~pfft (#652): a spectrum drawn on '
        'every fourth bin at half level until mirror 1, a bin between '
        'harmonics on the hop rate, a spectrum frozen whole and held', () {
      open('frame-framesnap');
      expect(loudness(), lessThan(1e-4), reason: 'the toggles start off');
      final spec = at('~spectroscope', 440, 1060);
      void heard(PatchSpectrumFrame f, List<double> levels) {
        for (var n = 1; n <= levels.length; n++) {
          expect(
            mag(f, 187.5 * n),
            closeTo(levels[n - 1], 0.004),
            reason: '${187.5 * n} Hz',
          );
        }
      }

      // Note 5: 96 48 32 on bins 4, 8 and 12 are 187.5 Hz and its
      // harmonics; the full spectrum's upper bins are 0, so at half level
      // (768 a cosine of 1) until mirror 1 (384).
      toggle(at('.t', 620, 800), true);
      click(at('.m', 200, 520));
      heard(spectrum(spec), [96 / 768, 48 / 768, 32 / 768, 0]);
      final half = level();
      click(at('.m', 330, 580)); // mirror 1
      heard(spectrum(spec), [96 / 384, 48 / 384, 32 / 384, 0]);
      expect(level(), closeTo(2 * half, 0.003), reason: 'twice as loud');
      expect(level(), closeTo(0.2 * panned * 176 / 384, 0.004));
      // Note 6: bin 5, 234 Hz, comes out on 187.5 Hz at half the level.
      click(at('.m', 200, 580)); // 0 0 0 0 0 96
      var f = spectrum(spec);
      expect(mag(f, 187.5), closeTo(96 / 384 / 2, 0.004));
      expect(mag(f, 234.375), lessThan(0.004), reason: 'not on its bin');
      click(at('.m', 440, 580)); // mirror 0
      expect(mag(spectrum(spec), 187.5), closeTo(96 / 768 / 2, 0.004));
      click(at('.m', 550, 580)); // 0
      loudness(blockAt(300));
      // ...and the button reaches freeze too: nothing before it, then the
      // triangle's spectrum held, at the triangle's level.
      expect(loudness(), lessThan(1e-4), reason: 'nothing frozen yet');
      gateway.sendBang(inst, at('.b', 280, 680), 0);
      expect(level(), closeTo(0.2 * panned, 0.006), reason: 'the triangle');
      f = spectrum(spec);
      expect(mag(f, 375), greaterThan(0.5), reason: 'on 375 Hz');
      List<double> harmonics(PatchSpectrumFrame f) => [
        for (var n = 1; n <= 6; n++) mag(f, 375.0 * n),
      ];
      final held = harmonics(f);
      loudness(blockAt(1000));
      final later = harmonics(spectrum(spec));
      for (var n = 0; n < 6; n++) {
        expect(later[n], closeTo(held[n], 1e-3), reason: 'held: ${n + 1}');
      }
      // Between the harmonics of 375 Hz, nothing: a hop holds two cycles.
      for (final hz in [187.5, 562.5, 937.5]) {
        expect(mag(f, hz), lessThan(0.01), reason: 'steady: no $hz Hz');
      }
      // interval 250 moves it on; stop holds it again.
      click(at('.m', 390, 680)); // interval 250
      var moved = false;
      var before = harmonics(spectrum(spec));
      for (var k = 0; k < 4 && !moved; k++) {
        final now = harmonics(spectrum(spec));
        for (var n = 0; n < 6; n++) {
          if ((now[n] - before[n]).abs() > 0.01) moved = true;
        }
        before = now;
      }
      expect(moved, isTrue, reason: 'new snapshots');
      click(at('.m', 530, 680)); // stop
      loudness(blockAt(300));
      final stopped = harmonics(spectrum(spec));
      loudness(blockAt(600));
      final still = harmonics(spectrum(spec));
      for (var n = 0; n < 6; n++) {
        expect(still[n], closeTo(stopped[n], 1e-3), reason: 'held again');
      }
      toggle(at('.t', 620, 800), false);
      loudness(blockAt(300));
      expect(loudness(), lessThan(1e-4));
    });
  });

  test('every analysis type that turns a signal into numbers or a level '
      'has a tutorial (#585)', () {
    for (final type in [
      '~snapshot',
      '~number',
      '~peakamp',
      '~meter',
      '~avg',
      '~average',
      '~minmax',
      '~levelmeter',
      '~loudness',
    ]) {
      expect(index.hasTutorial(type), isTrue, reason: type);
    }
  });

  // Played the way the app plays a tutorial, as the delay group does: mounted
  // on master, one offline block at a time. These objects report numbers, so
  // the tutorials are read off their number boxes, signal number boxes,
  // meters and scope, and the sound off the master meter.
  group('analysis tutorials (#585) report the way their notes say', () {
    late int inst;
    late PatcherGraphSnapshot graph;

    List<double> peaks(int blocks) => [
      for (var i = 0; i < blocks; i++)
        (() {
          System.instance
            ..renderOffline(1)
            ..update();
          return Channel.master.peakLinearPost();
        })(),
    ];
    double loudness([int blocks = 60]) => peaks(blocks).reduce(math.max);
    double level([int blocks = 100]) {
      loudness(100);
      return loudness(blocks);
    }

    int blockAt(double ms) => (ms * 48 / System.blockSize).floor();
    // A patch reaches each side of the master at √½ of its level.
    const panned = math.sqrt1_2;

    void open(String slug) {
      inst = gateway.createInstance();
      gateway.parseJson(inst, jsonEncode(load(slug).payload.dump));
      graph = gateway.enumerate(inst);
      gateway.mountAsSource(inst);
      waitUntil(() => gateway.isSourceReady(inst), step: () => loudness(1));
      expect(gateway.isSourceReady(inst), isTrue, reason: '$slug mounted');
      loudness(20);
    }

    tearDown(() {
      gateway.disposeInstance(inst);
      loudness(20);
    });

    int at(String type, double x, double y) => graph.objects
        .firstWhere(
          (o) => o.type == type && o.position == Offset(x, y),
          orElse: () => throw StateError('no $type at ($x, $y)'),
        )
        .handleId;
    void click(int id) => gateway.sendBang(inst, id, 0);
    void toggle(int id, bool on) => gateway.sendInt(inst, id, 0, on ? 1 : 0);
    double number(int id) => double.parse(gateway.guiValue(inst, id));
    double shown(int id) => gateway.readSignalNumber(inst, id)!.value;
    // A number box read every [ms] for [times] readings.
    List<double> every(int box, double ms, int times) => [
      for (var i = 0; i < times; i++)
        (() {
          loudness(blockAt(ms));
          return number(box);
        })(),
    ];

    test('snapshot and number: a ramp in steps of an eighth, held, read on '
        'a click, faster; a level that glides, slowly after a list, and a '
        'monitor that follows it', () {
      open('snapshot-number');
      expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
      final f = at('.f', 60, 320);
      // Note 1: four reports a second of a ramp that takes two seconds.
      var r = every(f, 62.5, 32).toSet().toList()..sort();
      expect(r.length, 8, reason: '$r');
      for (var i = 1; i < r.length; i++) {
        expect(r[i] - r[i - 1], closeTo(0.125, 0.005), reason: '$r');
      }
      click(at('.m', 200, 140)); // stop
      loudness(blockAt(300));
      final held = number(f);
      expect(every(f, 100, 6), everyElement(held), reason: 'held');
      click(at('.b', 60, 140));
      expect(number(f), isNot(held), reason: 'a click reports at once');
      click(at('.m', 310, 140)); // start
      click(at('.m', 420, 140)); // interval 50
      loudness(blockAt(100));
      r = every(f, 25, 40).toSet().toList()..sort();
      expect(r.length, inInclusiveRange(19, 21), reason: 'twenty a second');
      // Note 2: output mode glides to 0.2 in 50 ms.
      final out = at('~number', 200, 500);
      final mon = at('~number', 330, 560);
      expect(gateway.readSignalNumber(inst, out)!.monitoring, isFalse);
      expect(gateway.readSignalNumber(inst, mon)!.monitoring, isTrue);
      toggle(at('.t', 60, 440), true);
      expect(loudness(), lessThan(1e-4), reason: 'it puts out 0');
      click(at('.m', 200, 440)); // 0.2
      expect(shown(out), closeTo(0.2, 1e-6));
      final glide = peaks(blockAt(100));
      expect(glide.first, lessThan(0.05), reason: 'it glides');
      expect(glide.last, closeTo(0.2 * panned, 0.002), reason: 'in 50 ms');
      click(at('.m', 310, 440)); // 0
      loudness(blockAt(60));
      expect(loudness(5), lessThan(1e-3), reason: 'faded out');
      // 0.2 2000: two seconds, and the next numbers glide that slowly too.
      click(at('.m', 420, 440));
      expect(loudness(blockAt(1000)), closeTo(0.1 * panned, 0.01));
      expect(loudness(blockAt(1100)), closeTo(0.2 * panned, 0.002));
      click(at('.m', 310, 440)); // 0
      loudness(blockAt(1000));
      expect(loudness(5), closeTo(0.1 * panned, 0.01), reason: 'slowly');
      loudness(blockAt(1100));
      expect(loudness(5), lessThan(1e-3));
      click(at('.m', 200, 440)); // 0.2
      loudness(blockAt(1000));
      expect(loudness(5), closeTo(0.1 * panned, 0.01), reason: 'slowly');
      loudness(blockAt(1100));
      // 0 50, once it is up: out in 50 ms.
      click(at('.m', 530, 440)); // 0 50
      loudness(blockAt(60));
      expect(loudness(5), lessThan(1e-3), reason: 'quick again');
      click(at('.m', 200, 440)); // 0.2
      expect(loudness(blockAt(60)), closeTo(0.2 * panned, 0.002));
      click(at('.m', 310, 440)); // 0
      loudness(blockAt(60));
      // Note 3: the monitor shows the glide, ten times a second, and sends
      // it on to the number box.
      click(at('.m', 420, 440)); // 0.2 2000
      final seen = <double>[];
      for (var i = 0; i < 20; i++) {
        loudness(blockAt(100));
        seen.add(shown(mon));
      }
      for (var i = 1; i < seen.length; i++) {
        expect(seen[i], greaterThanOrEqualTo(seen[i - 1]), reason: '$seen');
      }
      expect(seen.toSet().length, greaterThan(15), reason: '$seen');
      loudness(blockAt(200));
      expect(shown(mon), closeTo(0.2, 1e-6));
      expect(number(at('.f', 330, 620)), closeTo(0.2, 1e-6));
    });

    test('peakamp and meter: the peak as a number and as lights, a clip '
        'light until clear, a held peak, a report on a click, signed', () {
      open('peakamp-meter');
      expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
      final pk = at('.f', 60, 380);
      final mf = at('.f', 540, 340);
      final meter = at('~meter', 540, 200);
      // Note 1.
      loudness(blockAt(200));
      expect(number(pk), closeTo(0.5, 1e-4));
      expect(number(mf), closeTo(0.5, 1e-4));
      expect(gateway.readMeter(inst, meter)!.level, closeTo(0.5, 1e-4));
      click(at('.m', 200, 140)); // 0.1
      loudness(blockAt(200));
      expect(number(pk), closeTo(0.1, 1e-4));
      expect(number(mf), closeTo(0.1, 1e-4));
      click(at('.m', 310, 140)); // 0.5
      toggle(at('.t', 60, 140), true);
      expect(level(), closeTo(0.5 * 0.2 * panned, 0.002));
      toggle(at('.t', 60, 140), false);
      // Note 2: the clip light stays until clear; the held peak 1500 ms.
      click(at('.m', 420, 140)); // 1.5
      loudness(blockAt(200));
      var m = gateway.readMeter(inst, meter)!;
      expect(m.level, closeTo(1.5, 1e-4));
      expect(m.clip, isTrue);
      click(at('.m', 200, 140)); // 0.1
      loudness(blockAt(1200));
      m = gateway.readMeter(inst, meter)!;
      expect(m.level, closeTo(0.1, 1e-4));
      expect(m.heldPeak, closeTo(1.5, 1e-4), reason: 'held');
      expect(m.clip, isTrue, reason: 'still lit');
      loudness(blockAt(600));
      m = gateway.readMeter(inst, meter)!;
      expect(m.heldPeak, closeTo(0.1, 1e-4), reason: 'dropped');
      expect(m.clip, isTrue, reason: 'still lit');
      click(at('.m', 540, 140)); // clear
      loudness(2);
      expect(gateway.readMeter(inst, meter)!.clip, isFalse);
      // Note 3: reports on a click only, the loudest since the last.
      click(at('.m', 310, 260)); // 0
      loudness(blockAt(200));
      click(at('.m', 420, 140)); // 1.5
      loudness(blockAt(300));
      expect(number(pk), closeTo(0.1, 1e-4), reason: 'no reports');
      click(at('.m', 310, 140)); // 0.5
      loudness(blockAt(300));
      click(at('.b', 200, 260));
      loudness(1);
      expect(number(pk), closeTo(1.5, 1e-4), reason: 'the loudest since');
      loudness(blockAt(100));
      click(at('.b', 200, 260));
      loudness(1);
      expect(number(pk), closeTo(0.5, 1e-4));
      click(at('.m', 200, 140)); // 0.1
      click(at('.m', 420, 260)); // 100
      loudness(blockAt(300));
      expect(number(pk), closeTo(0.1, 1e-4), reason: 'reporting again');
      // Note 4: 0.7 and 0.3 by turns, and with signed 1, -0.7.
      final f2 = at('.f', 60, 840);
      var r = every(f2, 250, 12).map((v) => v.toStringAsFixed(2)).toSet();
      expect(r, {'0.70', '0.30'});
      click(at('.m', 200, 660)); // signed 1
      loudness(blockAt(600));
      r = every(f2, 250, 12).map((v) => v.toStringAsFixed(2)).toSet();
      expect(r, {'-0.70', '0.30'});
      click(at('.m', 330, 660)); // signed 0
      loudness(blockAt(600));
      r = every(f2, 250, 12).map((v) => v.toStringAsFixed(2)).toSet();
      expect(r, {'0.70', '0.30'});
    });

    test('avg and average: 2/pi on a click, a mixed report after a change, '
        'rms, absolute and bipolar, an interval of less than a cycle', () {
      open('avg-average');
      final f = at('.f', 60, 380);
      final b = at('.b', 200, 140);
      // Note 1.
      loudness(blockAt(100));
      click(b);
      loudness(1);
      expect(number(f), closeTo(2 / math.pi, 0.003));
      click(at('.m', 420, 140)); // 0.5
      loudness(blockAt(100));
      click(b);
      loudness(1);
      final mixed = number(f);
      expect(mixed, inExclusiveRange(1 / math.pi, 2 / math.pi));
      loudness(blockAt(100));
      click(b);
      loudness(1);
      expect(number(f), closeTo(1 / math.pi, 0.003));
      // The metro bangs at once as it starts.
      click(at('.m', 310, 140)); // 1
      loudness(blockAt(100));
      toggle(at('.t', 60, 140), true);
      loudness(1);
      expect(number(f), closeTo(2 / math.pi, 0.01), reason: 'a report');
      toggle(at('.t', 60, 140), false);
      // Notes 2 and 3.
      final num = at('~number', 60, 680);
      final scope = at('~scope', 200, 640);
      ({double low, double high}) swing() {
        loudness(100);
        final t = gateway.readScope(inst, scope)!;
        return (low: t.first.reduce(math.min), high: t.second.reduce(math.max));
      }

      loudness(100);
      expect(shown(num), closeTo(math.sqrt1_2, 1e-3), reason: 'rms');
      click(at('.m', 310, 500)); // absolute
      loudness(100);
      expect(shown(num), closeTo(2 / math.pi, 1e-3));
      click(at('.m', 200, 500)); // bipolar
      loudness(100);
      expect(shown(num), closeTo(0, 1e-3));
      click(at('.m', 420, 500)); // rms
      click(at('.m', 310, 560)); // 100
      var s = swing();
      expect(s.low, closeTo(math.sqrt1_2, 1e-3), reason: 'steady');
      expect(s.high, closeTo(math.sqrt1_2, 1e-3), reason: 'steady');
      click(at('.m', 420, 560)); // 30
      s = swing();
      expect(s.low, closeTo(0.5, 0.01), reason: 'wobbles');
      expect(s.high, closeTo(0.87, 0.01), reason: 'wobbles');
      click(at('.m', 200, 500)); // bipolar
      s = swing();
      expect(s.low, closeTo(-0.86, 0.01), reason: 'a softened sine');
      expect(s.high, closeTo(0.86, 0.01), reason: 'a softened sine');
      click(at('.m', 420, 500)); // rms
      click(at('.m', 200, 560)); // 1000
      loudness(100);
      expect(shown(num), closeTo(math.sqrt1_2, 1e-3));
    });

    test('minmax: the extremes so far, widened, kept, started over, and '
        'following the signal while the reset is held', () {
      open('minmax');
      final low = at('~number', 60, 340);
      final high = at('~number', 200, 340);
      final lowF = at('.f', 330, 340);
      final highF = at('.f', 440, 340);
      final b = at('.b', 200, 200);
      // Note 1.
      loudness(blockAt(600));
      expect(shown(low), closeTo(-0.2, 1e-4));
      expect(shown(high), closeTo(0.2, 1e-4));
      expect(number(lowF), 0, reason: 'no bang yet');
      click(b);
      loudness(1);
      expect(number(lowF), closeTo(-0.2, 1e-4));
      expect(number(highF), closeTo(0.2, 1e-4));
      // Note 2.
      click(at('.m', 310, 140)); // 0.8
      loudness(blockAt(1100));
      click(b);
      loudness(1);
      expect([number(lowF), number(highF)], [-0.8, 0.8]);
      click(at('.m', 420, 140)); // 0.5
      loudness(blockAt(1100));
      click(b);
      loudness(1);
      expect([number(lowF), number(highF)], [-0.8, 0.8], reason: 'kept');
      click(at('.m', 310, 200)); // reset
      loudness(1);
      click(b);
      loudness(1);
      expect(number(highF) - number(lowF), lessThan(0.05), reason: 'over');
      loudness(blockAt(1100));
      click(b);
      loudness(1);
      expect([number(lowF), number(highF)], [-0.5, 0.5]);
      // Note 3: held, both follow the signal.
      toggle(at('.t', 420, 200), true);
      final follow = <double>[];
      for (var i = 0; i < 8; i++) {
        loudness(blockAt(125));
        expect(shown(low), shown(high));
        follow.add(shown(low));
      }
      expect(
        follow.reduce(math.max) - follow.reduce(math.min),
        1,
        reason: '$follow',
      );
      toggle(at('.t', 420, 200), false);
      loudness(blockAt(1100));
      expect(shown(low), -0.5);
      expect(shown(high), 0.5);
    });

    test('levelmeter and loudness: a VU, a fast and a DIN reading, the '
        'momentary, short-term, gated integrated loudness and range, a true '
        'peak between the samples', () {
      open('levelmeter-loudness');
      expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
      final lm = at('.f', 540, 340);
      final meter = at('~levelmeter', 540, 200);
      // Note 1: the VU meter climbs to 11 over a second.
      loudness(blockAt(250));
      expect(number(lm), lessThan(10), reason: 'still climbing');
      loudness(blockAt(1750));
      expect(number(lm), closeTo(11, 0.1));
      expect(gateway.readLevelMeter(inst, meter)!.level, closeTo(11, 0.1));
      click(at('.m', 200, 200)); // mode 0
      loudness(blockAt(100));
      expect(number(lm), closeTo(-9.03, 0.01));
      click(at('.m', 420, 200)); // mode 2
      loudness(blockAt(100));
      expect(number(lm), closeTo(4.97, 0.01));
      click(at('.m', 310, 200)); // mode 1
      toggle(at('.t', 60, 140), true);
      expect(level(), closeTo(0.5 * 0.2 * panned, 0.002));
      toggle(at('.t', 60, 140), false);
      // Note 2.
      final momentary = at('.f', 60, 380);
      final short = at('.f', 160, 380);
      final integrated = at('.f', 260, 380);
      final range = at('.f', 360, 380);
      loudness(blockAt(3000));
      expect(number(momentary), closeTo(-9, 0.1));
      expect(number(short), closeTo(-9, 0.1));
      expect(number(integrated), closeTo(-9, 0.1));
      expect(number(range), closeTo(0, 0.1));
      click(at('.m', 310, 140)); // 0.1
      loudness(blockAt(600));
      expect(number(momentary), closeTo(-23, 0.1), reason: 'at once');
      expect(number(short), greaterThan(-20), reason: 'follows');
      loudness(blockAt(3000));
      expect(number(short), closeTo(-23, 0.1), reason: 'three seconds on');
      expect(number(integrated), closeTo(-9, 0.5), reason: 'gated');
      expect(number(range), greaterThan(10), reason: 'the range grew');
      click(at('.m', 260, 320)); // reset
      loudness(blockAt(1000));
      expect(number(integrated), closeTo(-23, 0.1));
      // Note 3: on the samples both read 0; beside them the sample peak
      // reads -3 and the true peak still about 0.
      final sample = at('.f', 200, 780);
      final truePeak = at('.f', 330, 780);
      expect(number(sample), closeTo(0, 0.01));
      expect(number(truePeak), closeTo(0, 0.1));
      click(at('.m', 200, 660)); // 0.125
      loudness(blockAt(100));
      expect(number(truePeak), greaterThan(0.2), reason: 'the jump');
      click(at('.m', 420, 660)); // reset
      loudness(blockAt(500));
      expect(number(sample), closeTo(-3.01, 0.01));
      expect(number(truePeak), closeTo(0, 0.1));
      click(at('.m', 310, 660)); // 0
      loudness(blockAt(100));
      click(at('.m', 420, 660)); // reset
      loudness(blockAt(500));
      expect(number(sample), closeTo(0, 0.01));
      expect(number(truePeak), closeTo(0, 0.1));
    });
  });

  test('every signal arithmetic and comparison type libYSE 3.2 added has a '
      'tutorial (#586)', () {
    for (final type in [
      '~!-',
      '~!/',
      '~%',
      '~+=',
      '~delta',
      '~==',
      '~!=',
      '~<',
      '~<=',
      '~>',
      '~>=',
      '~maximum',
      '~minimum',
      '~abs',
      '~round',
      '~trunc',
      '~pong',
      '~phasewrap',
      '~scale',
    ]) {
      expect(index.hasTutorial(type), isTrue, reason: type);
    }
  });

  // Played the way the app plays a tutorial, as the analysis group does:
  // mounted on master, one offline block at a time. The numbers are read off
  // the tutorials' signal number boxes, the shapes off their scopes, and the
  // sound off the master meter.
  group('signal arithmetic and comparison tutorials (#586) work the way '
      'their notes say', () {
    late int inst;
    late PatcherGraphSnapshot graph;

    List<double> peaks(int blocks) => [
      for (var i = 0; i < blocks; i++)
        (() {
          System.instance
            ..renderOffline(1)
            ..update();
          return Channel.master.peakLinearPost();
        })(),
    ];
    double loudness([int blocks = 60]) => peaks(blocks).reduce(math.max);
    double level([int blocks = 100]) {
      loudness(100);
      return loudness(blocks);
    }

    int blockAt(double ms) => (ms * 48 / System.blockSize).floor();
    // A patch reaches each side of the master at √½ of its level.
    const panned = math.sqrt1_2;

    void open(String slug) {
      inst = gateway.createInstance();
      gateway.parseJson(inst, jsonEncode(load(slug).payload.dump));
      graph = gateway.enumerate(inst);
      gateway.mountAsSource(inst);
      waitUntil(() => gateway.isSourceReady(inst), step: () => loudness(1));
      expect(gateway.isSourceReady(inst), isTrue, reason: '$slug mounted');
      loudness(20);
    }

    tearDown(() {
      gateway.disposeInstance(inst);
      loudness(20);
    });

    int at(String type, double x, double y) => graph.objects
        .firstWhere(
          (o) => o.type == type && o.position == Offset(x, y),
          orElse: () => throw StateError('no $type at ($x, $y)'),
        )
        .handleId;
    void click(int id) => gateway.sendBang(inst, id, 0);
    void toggle(int id, bool on) => gateway.sendInt(inst, id, 0, on ? 1 : 0);
    double shown(int id) => gateway.readSignalNumber(inst, id)!.value;
    // Clicks the message box at ([x], [y]) and reads [boxes] once the signal
    // number boxes, which update every 100 ms, have caught up.
    List<double> answers(double x, double y, List<int> boxes) {
      click(at('.m', x, y));
      loudness(blockAt(150));
      return [for (final b in boxes) shown(b)];
    }

    PatchScopeTrace trace(int scope) => gateway.readScope(inst, scope)!;
    // The share of a scope's points that reach above [threshold].
    double above(int scope, double threshold) {
      final t = trace(scope);
      return t.second.where((v) => v > threshold).length / t.second.length;
    }

    // [above], averaged over ten traces 100 ms apart: a trace need not hold
    // whole cycles.
    double share(int scope, double threshold) {
      var sum = 0.0;
      for (var i = 0; i < 10; i++) {
        loudness(blockAt(100));
        sum += above(scope, threshold);
      }
      return sum / 10;
    }

    // How often a scope's trace crosses 0 going up, by the middle of each
    // point's span.
    int risingCrossings(int scope) {
      final t = trace(scope);
      var n = 0;
      for (var i = 1; i < t.first.length; i++) {
        final a = (t.first[i - 1] + t.second[i - 1]) / 2;
        final b = (t.first[i] + t.second[i]) / 2;
        if (a < 0 && b >= 0) n++;
      }
      return n;
    }

    test('signal-arithmetic: 1 - x, 1 / x, a remainder; a count that holds, '
        'resets and is set, and its slope; one ramp cut into plucks', () {
      open('signal-arithmetic');
      expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
      // Note 1: ~!- 1, ~!/ 1 and ~% 3 of 4, 0.25, -7 and 0.
      final ops = [
        for (final x in [60.0, 200.0, 330.0]) at('~number', x, 320),
      ];
      for (final (x, want) in [
        (60.0, [-3.0, 0.25, 1.0]),
        (170.0, [0.75, 4.0, 0.25]),
        (280.0, [8.0, -1 / 7, -1.0]),
        (390.0, [1.0, 0.0, 0.0]),
      ]) {
        final got = answers(x, 140, ops);
        for (var i = 0; i < 3; i++) {
          expect(got[i], closeTo(want[i], 1e-4), reason: 'at $x: $got');
        }
      }
      // Note 2: ~+= counts 48000 a second; ~delta shows the slope.
      final count = at('~number', 60, 540);
      final slope = at('~number', 200, 600);
      loudness(blockAt(200));
      expect([shown(count), shown(slope)], [0, 0], reason: 'nothing added');
      click(at('.m', 60, 420)); // 1
      loudness(blockAt(1000));
      // A second's count, less up to one 100 ms update of the box.
      expect(shown(count), inInclusiveRange(42000, 48000), reason: 'a second');
      expect(shown(slope), 1);
      click(at('.m', 170, 420)); // 0
      loudness(blockAt(200));
      final held = shown(count);
      loudness(blockAt(500));
      expect(shown(count), held, reason: 'it holds');
      expect(shown(slope), 0);
      click(at('.b', 280, 420));
      loudness(blockAt(200));
      expect(shown(count), 0, reason: 'the button resets it');
      click(at('.m', 330, 420)); // set 48000
      loudness(blockAt(200));
      expect(shown(count), 48000);
      click(at('.m', 60, 420)); // 1
      loudness(blockAt(500));
      expect(
        shown(count),
        inInclusiveRange(66000, 72000),
        reason: 'on from 48000',
      );
      // Note 3: plucks, one, three or four a second.
      final scope = at('~scope', 380, 860);
      // The times the level jumps back up within 2 s of 20 ms slices.
      // The time in ms between the jumps back up, over 3 s, block by block.
      double pluckGap() {
        final blocks = blockAt(3000);
        final p = peaks(blocks);
        final jumps = [
          for (var i = 1; i < p.length; i++)
            if (p[i] - p[i - 1] > 0.05) i,
        ];
        expect(jumps.length, greaterThan(1), reason: '$p');
        final gap = (jumps.last - jumps.first) / (jumps.length - 1);
        return gap * System.blockSize / 48;
      }

      toggle(at('.t', 60, 680), true);
      expect(level(), closeTo(0.2 * panned, 0.003));
      expect(pluckGap(), closeTo(1000, 25), reason: 'one a second');
      final ramp = trace(scope);
      expect(ramp.first.reduce(math.min), greaterThanOrEqualTo(0));
      expect(ramp.second.reduce(math.max), lessThanOrEqualTo(1));
      click(at('.m', 310, 680)); // 3
      loudness(blockAt(100));
      expect(pluckGap(), closeTo(1000 / 3, 25), reason: 'three a second');
      click(at('.m', 420, 680)); // 4
      loudness(blockAt(100));
      expect(pluckGap(), closeTo(250, 25), reason: 'four a second');
      toggle(at('.t', 60, 680), false);
      loudness(blockAt(100));
      expect(loudness(), lessThan(1e-4));
    });

    test('signal-comparison: six answers, a tolerance, a pulse wave whose '
        'width a number sets, a sine cut off from below and above', () {
      open('signal-comparison');
      expect(loudness(), lessThan(1e-4), reason: 'the toggles start off');
      // Note 1: ~== 5 0.1, ~!= 5, ~< 5, ~<= 5, ~> 5 and ~>= 5.
      final ops = [
        for (final x in [60.0, 150.0, 240.0, 330.0, 420.0, 510.0])
          at('~number', x, 340),
      ];
      expect(answers(60, 160, ops), [0, 1, 1, 1, 0, 0], reason: '3');
      expect(answers(170, 160, ops), [1, 0, 0, 1, 0, 1], reason: '5');
      expect(answers(280, 160, ops), [1, 1, 0, 0, 1, 1], reason: '5.05');
      expect(answers(390, 160, ops), [0, 1, 0, 0, 1, 1], reason: '8');
      // Note 2: ~< on a ramp, a square and narrower pulses.
      final pulse = at('~scope', 330, 540);
      toggle(at('.t', 60, 420), true);
      expect(level(), closeTo(0.2 * panned, 0.003));
      expect(share(pulse, 0.5), closeTo(0.5, 0.03), reason: 'a square');
      click(at('.m', 310, 420)); // 0.25
      expect(share(pulse, 0.5), closeTo(0.25, 0.03));
      click(at('.m', 420, 420)); // 0.1
      expect(share(pulse, 0.5), closeTo(0.1, 0.03));
      expect(level(), closeTo(0.2 * panned, 0.003), reason: 'as loud');
      toggle(at('.t', 60, 420), false);
      loudness(blockAt(100));
      expect(loudness(), lessThan(1e-4));
      // Note 3: ~maximum 0, then -1; ~minimum 1, then 0.3.
      final cut = at('~scope', 420, 980);
      void range(double low, double high, String why) {
        // A trace is 256 * 128 samples, 0.68 s: wait for one that starts
        // after the click.
        loudness(blockAt(1500));
        final t = trace(cut);
        expect(t.first.reduce(math.min), closeTo(low, 1e-4), reason: why);
        expect(t.second.reduce(math.max), closeTo(high, 1e-4), reason: why);
      }

      toggle(at('.t', 60, 860), true);
      range(0, 1, 'the upper half');
      click(at('.m', 310, 860)); // -1
      range(-1, 1, 'the whole sine');
      click(at('.m', 200, 920)); // 0.3
      range(-1, 0.3, 'the tops cut flat');
      expect(level(), closeTo(0.2 * panned, 0.003), reason: 'the bottoms');
      click(at('.m', 310, 920)); // 1
      range(-1, 1, 'the tops back');
      click(at('.m', 200, 860)); // 0
      range(0, 1, 'the upper half again');
    });

    test('signal-rounding: abs, trunc, round to 1 and to halves, rounding '
        'down; a staircase of five and nine steps; an octave up', () {
      open('signal-rounding');
      expect(loudness(), lessThan(1e-4), reason: 'the toggles start off');
      // Note 1: ~abs, ~trunc, ~round and ~round 0.5 of -1.7, 0.37 and 2.5.
      final ops = [
        for (final x in [60.0, 150.0, 240.0, 330.0]) at('~number', x, 320),
      ];
      void row(List<List<double>> want) {
        for (final (i, x) in [60.0, 170.0, 280.0].indexed) {
          final got = answers(x, 140, ops);
          for (var j = 0; j < 4; j++) {
            expect(got[j], closeTo(want[i][j], 1e-4), reason: 'at $x: $got');
          }
        }
      }

      row([
        [1.7, -1, -2, -1.5],
        [0.37, 0, 0, 0.5],
        [2.5, 2, 3, 2.5],
      ]);
      click(at('.m', 330, 200)); // nearest 0
      row([
        [1.7, -1, -2, -2],
        [0.37, 0, 0, 0],
        [2.5, 2, 3, 2.5],
      ]);
      click(at('.m', 440, 200)); // nearest 1
      row([
        [1.7, -1, -2, -1.5],
        [0.37, 0, 0, 0.5],
        [2.5, 2, 3, 2.5],
      ]);
      // Note 2: the steps a scope sees.
      final stairs = at('~scope', 330, 520);
      Set<double> steps() {
        loudness(blockAt(100));
        final t = trace(stairs);
        return {
          for (final v in [...t.first, ...t.second]) v,
        };
      }

      toggle(at('.t', 60, 400), true);
      expect(level(), closeTo(0.2 * panned, 0.003));
      expect(steps().length, greaterThan(100), reason: 'a sine');
      click(at('.m', 310, 400)); // 0.5
      expect(steps(), {-1, -0.5, 0, 0.5, 1});
      click(at('.m', 420, 400)); // 0.25
      expect(steps(), {-1, -0.75, -0.5, -0.25, 0, 0.25, 0.5, 0.75, 1});
      click(at('.m', 200, 400)); // 0
      expect(steps().length, greaterThan(100), reason: 'a sine again');
      toggle(at('.t', 60, 400), false);
      loudness(blockAt(100));
      // Note 3: two humps a cycle, between -0.5 and 0.5.
      final humps = at('~scope', 330, 900);
      toggle(at('.t', 60, 780), true);
      expect(level(), closeTo(0.5 * 0.4 * panned, 0.003));
      final t = trace(humps);
      expect(t.first.reduce(math.min), closeTo(-0.5, 0.01));
      expect(t.second.reduce(math.max), closeTo(0.5, 1e-4));
      // A trace is 1024 samples: 4.7 cycles of 220 Hz, 9.4 of 440 Hz.
      var troughs = 0;
      var up = true;
      for (final v in t.first) {
        if (up && v < -0.45) {
          troughs++;
          up = false;
        } else if (v > 0) {
          up = true;
        }
      }
      expect(troughs, inInclusiveRange(9, 10), reason: 'an octave up');
    });

    test('signal-ranges: fold, wrap, clip and a wrapped angle; a sine '
        'folded over itself; a siren, straight and curved', () {
      open('signal-ranges');
      expect(loudness(), lessThan(1e-4), reason: 'the toggles start off');
      // Note 1: ~pong, ~pong 1, ~pong 2 and ~phasewrap.
      final ops = [
        for (final x in [60.0, 170.0, 280.0, 390.0]) at('~number', x, 360),
      ];
      for (final (x, want) in [
        (60.0, [0.3, 0.7, 0.0, -0.3]),
        (170.0, [0.75, 0.25, 1.0, 1.25]),
        (280.0, [0.6, 0.6, 1.0, 2.6]),
        (390.0, [1.0, 0.0, 1.0, 7 - 2 * math.pi]),
      ]) {
        final got = answers(x, 180, ops);
        for (var i = 0; i < 4; i++) {
          expect(got[i], closeTo(want[i], 1e-4), reason: 'at $x: $got');
        }
      }
      // Note 2: folding adds crossings; clipping squares the sine off.
      final folded = at('~scope', 330, 620);
      int crossings() {
        loudness(blockAt(100));
        return risingCrossings(folded);
      }

      toggle(at('.t', 60, 440), true);
      expect(level(), closeTo(0.2 * panned, 0.003));
      // A trace is 1024 samples, 2.35 cycles of 110 Hz.
      final plain = inInclusiveRange(2, 3);
      expect(crossings(), plain, reason: 'a sine');
      expect(above(folded, 0.99), lessThan(0.1));
      click(at('.m', 420, 440)); // 4
      expect(crossings(), greaterThan(6), reason: 'folded over');
      expect(level(), closeTo(0.2 * panned, 0.003), reason: 'kept in range');
      click(at('.m', 310, 500)); // mode wrap
      expect(crossings(), greaterThan(6), reason: 'wrapped');
      click(at('.m', 420, 500)); // mode clip
      expect(crossings(), plain, reason: 'clipped, not folded');
      expect(above(folded, 0.99), greaterThan(0.3), reason: 'squared off');
      click(at('.m', 200, 500)); // mode fold
      click(at('.m', 200, 440)); // 1
      expect(crossings(), plain);
      toggle(at('.t', 60, 440), false);
      loudness(blockAt(100));
      // Note 3: 200 to 800 Hz every four seconds; curved, it lingers low.
      final hz = at('~number', 330, 1060);
      List<double> sweep() => [
        for (var i = 0; i < 40; i++)
          (() {
            loudness(blockAt(100));
            return shown(hz);
          })(),
      ];
      toggle(at('.t', 60, 880), true);
      expect(level(), closeTo(0.2 * panned, 0.003));
      var s = sweep();
      expect(s.reduce(math.min), closeTo(200, 1));
      expect(s.reduce(math.max), closeTo(800, 1));
      expect(s.where((v) => v < 500).length, inInclusiveRange(17, 23));
      click(at('.m', 370, 880)); // 3
      s = sweep();
      expect(s.reduce(math.min), closeTo(200, 1));
      expect(s.reduce(math.max), closeTo(800, 1));
      expect(s.where((v) => v < 500).length, greaterThan(25), reason: 'low');
      click(at('.m', 260, 880)); // 1
      s = sweep();
      expect(s.where((v) => v < 500).length, inInclusiveRange(17, 23));
    });
  });

  test('every signal routing, subpatch switching and DSP I/O type libYSE 3.2 '
      'added has a tutorial (#587)', () {
    for (final type in [
      '~gate',
      '~selector',
      '~matrix',
      '~send',
      '~receive',
      '~typeroute',
      '~mute',
      '~pass',
      '~begin',
      '~ezdac',
      '~ezadc',
      '~dspstate',
      '~dsptime',
      '~dspstress',
    ]) {
      expect(index.hasTutorial(type), isTrue, reason: type);
    }
  });

  // Played the way the app plays a tutorial, as the signal math group does:
  // mounted on master, one offline block at a time. The sound is read off the
  // master meter, the shapes off the tutorials' scopes and level meters, and
  // the numbers off their number boxes. The ~poly voice objects have a group
  // of their own (#623).
  group('signal routing and DSP I/O tutorials (#587) work the way their '
      'notes say', () {
    late int inst;
    late PatcherGraphSnapshot graph;

    List<double> peaks(int blocks) => [
      for (var i = 0; i < blocks; i++)
        (() {
          System.instance
            ..renderOffline(1)
            ..update();
          return Channel.master.peakLinearPost();
        })(),
    ];
    double loudness([int blocks = 60]) => peaks(blocks).reduce(math.max);
    double level([int blocks = 100]) {
      loudness(100);
      return loudness(blocks);
    }

    int blockAt(double ms) => (ms * 48 / System.blockSize).floor();
    // A patch reaches each side of the master at √½ of its level.
    const panned = math.sqrt1_2;

    void open(String slug) {
      inst = gateway.createInstance();
      gateway.parseJson(inst, jsonEncode(load(slug).payload.dump));
      graph = gateway.enumerate(inst);
      gateway.mountAsSource(inst);
      waitUntil(() => gateway.isSourceReady(inst), step: () => loudness(1));
      expect(gateway.isSourceReady(inst), isTrue, reason: '$slug mounted');
      loudness(20);
    }

    tearDown(() {
      gateway.disposeInstance(inst);
      loudness(20);
    });

    int at(String type, double x, double y) => graph.objects
        .firstWhere(
          (o) => o.type == type && o.position == Offset(x, y),
          orElse: () => throw StateError('no $type at ($x, $y)'),
        )
        .handleId;
    void click(int id) => gateway.sendBang(inst, id, 0);
    void message(double x, double y) => click(at('.m', x, y));
    void toggle(int id, bool on) => gateway.sendInt(inst, id, 0, on ? 1 : 0);
    String shown(String type, double x, double y) =>
        gateway.guiValue(inst, at(type, x, y));

    test('signal-gate-selector: an outlet chosen, closed, stepped and faded '
        'across; three waves picked by number; a trill picked by a signal', () {
      open('signal-gate-selector');
      expect(loudness(), lessThan(1e-4), reason: 'all closed at first');
      // Note 1: outlet 1 plays at 0.2, outlet 2 at 0.05.
      const loud = 0.2 * panned;
      const quiet = 0.05 * panned;
      message(170, 160); // 1
      expect(level(), closeTo(loud, 0.002));
      message(280, 160); // 2
      expect(level(), closeTo(quiet, 0.002));
      message(60, 160); // 0
      expect(level(), lessThan(1e-4), reason: '0 closes both');
      message(390, 160); // next: from none to outlet 1
      expect(level(), closeTo(loud, 0.002));
      message(390, 160); // next
      expect(level(), closeTo(quiet, 0.002));
      message(390, 160); // next, round to outlet 1
      expect(level(), closeTo(loud, 0.002));
      message(60, 220); // ramptime 500
      message(280, 160); // 2
      final fade = [for (var i = 0; i < 10; i++) loudness(blockAt(50))];
      expect(fade[2], inExclusiveRange(quiet + 0.02, loud - 0.01));
      expect(fade[6], inExclusiveRange(quiet + 0.01, loud - 0.03));
      for (var i = 1; i < fade.length; i++) {
        expect(fade[i], lessThan(fade[i - 1]), reason: 'a fade: $fade');
      }
      expect(level(), closeTo(quiet, 0.002), reason: 'across in 500 ms');
      message(200, 220); // ramptime 0
      message(170, 160); // 1
      expect(loudness(2), closeTo(loud, 0.002), reason: 'at once again');
      message(60, 160); // 0
      loudness(20);
      // Note 2: a saw, a square and a triangle, seen on the scope.
      final scope = at('~scope', 330, 660);
      // The share of the scope's points at full scale, and the largest jump
      // within one point's span or from one point to the next: a saw drops
      // from 1 to -1 at once.
      (double, double) wave() {
        loudness(blockAt(1500));
        final t = gateway.readScope(inst, scope)!;
        final full = t.second.where((v) => v > 0.95).length;
        var jump = 0.0;
        for (var i = 0; i < t.first.length; i++) {
          jump = math.max(jump, t.second[i] - t.first[i]);
          if (i == 0) continue;
          jump = math.max(jump, (t.second[i - 1] - t.first[i]).abs());
          jump = math.max(jump, (t.second[i] - t.first[i - 1]).abs());
        }
        return (full / t.second.length, jump);
      }

      message(170, 480); // 1
      var (full, jump) = wave();
      expect(full, lessThan(0.1), reason: 'the saw');
      expect(jump, greaterThan(1.5), reason: 'the saw drops at once');
      expect(level(), closeTo(loud, 0.003));
      message(280, 480); // 2
      (full, jump) = wave();
      expect(full, greaterThan(0.4), reason: 'the square sits at 1 and -1');
      message(390, 480); // 3
      (full, jump) = wave();
      expect(full, lessThan(0.1), reason: 'the triangle');
      expect(jump, lessThan(0.3), reason: 'the triangle never jumps');
      message(500, 480); // next, round to the saw
      (full, jump) = wave();
      expect(jump, greaterThan(1.5), reason: 'the saw again');
      message(60, 480); // 0
      expect(level(), lessThan(1e-4));
      // Note 3: a signal chooses, and the trill plays at 0.2.
      toggle(at('.t', 60, 820), true);
      expect(level(), closeTo(loud, 0.003));
      toggle(at('.t', 60, 820), false);
      loudness(20);
      expect(loudness(), lessThan(1e-4));
    });

    test('sig-matrix: connections at their gains, one input to two outputs, '
        'a one-second fade, exclusive outputs', () {
      open('sig-matrix');
      double meter(double x) =>
          gateway.readMeter(inst, at('~meter', x, 460))!.level;
      // The two meters, rounded to a thousandth, once a 10 ms ramp is done.
      List<double> after(double x, double y) {
        message(x, y);
        loudness(blockAt(300));
        return [
          for (final m in [meter(330), meter(440)])
            (m * 1000).roundToDouble() / 1000,
        ];
      }

      expect(loudness(), lessThan(1e-4), reason: 'nothing connected');
      // Note 1.
      expect(after(60, 160), [1, 0], reason: 'connect 0 0');
      expect(level(), closeTo(0.2 * panned, 0.002));
      expect(after(200, 160), [1.5, 0], reason: 'connect 1 0 0.5');
      expect(after(360, 160), [0.5, 0], reason: 'disconnect 0 0');
      expect(level(), closeTo(0.5 * 0.2 * panned, 0.002));
      // Note 2.
      expect(after(60, 220), [0.5, 1], reason: 'connect 0 1');
      expect(level(), closeTo(0.5 * 0.2 * panned, 0.002), reason: 'unheard');
      expect(after(200, 220), [0, 0], reason: 'clear');
      expect(loudness(), lessThan(1e-4));
      // Note 3: ramp 1000, then connect 0 0 fades in over a second.
      message(310, 220);
      message(60, 160);
      final fade = [for (var i = 0; i < 10; i++) loudness(blockAt(100))];
      expect(fade[0], lessThan(0.03), reason: '$fade');
      expect(fade[4], closeTo(0.5 * 0.2 * panned, 0.02), reason: '$fade');
      expect(level(), closeTo(0.2 * panned, 0.002), reason: 'in a second');
      message(420, 220); // ramp 10
      // Note 4: exclusive 2, then connect 1 0 replaces the 220.
      message(60, 280);
      expect(after(200, 280), [1, 0], reason: 'one input at a time');
      expect(after(330, 280), [1, 0], reason: 'exclusive 0');
      expect(after(60, 160), [2, 0], reason: 'connect 0 0: both mix');
      expect(level(), closeTo(2 * 0.2 * panned, 0.003));
    });

    test('signal-send-receive: a name chosen, two sends added up, none; a '
        'loop through a name settles on 2, then 10', () {
      open('signal-send-receive');
      expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
      // Note 1.
      toggle(at('.t', 60, 300), true);
      const one = 0.2 * panned;
      expect(level(), closeTo(one, 0.002), reason: 'low');
      // A set takes effect once the engine's background worker has rebound
      // the name, in wall-clock time, while an offline render runs far ahead
      // of it: render with real pauses until the level is [want], then
      // measure.
      void listen(double x, double want, double within, String why) {
        message(x, 300);
        waitUntil(
          () => (loudness(40) - want).abs() <= within,
          pause: const Duration(milliseconds: 10),
        );
        expect(level(), closeTo(want, within), reason: why);
      }

      listen(170, one, 0.002, 'high');
      listen(280, 2 * one, 0.004, 'both, added up');
      listen(390, one, 0.002, 'low again');
      listen(500, 0, 1e-4, 'no name: nothing');
      // Note 2: the loop.
      final loop = at('~number', 200, 820);
      double settled() {
        loudness(blockAt(500));
        return gateway.readSignalNumber(inst, loop)!.value;
      }

      expect(settled(), closeTo(2, 1e-4));
      message(310, 640); // 0.9
      expect(settled(), closeTo(10, 1e-3));
      message(200, 640); // 0.5
      expect(settled(), closeTo(2, 1e-4));
    });

    test('typeroute: the sine on the left, every message on the right as it '
        'arrived', () {
      open('typeroute');
      expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
      toggle(at('.t', 330, 280), true);
      const one = 0.2 * panned;
      expect(level(), closeTo(one, 0.002));
      message(200, 160); // 330
      expect(double.parse(shown('.f', 200, 340)), 330);
      expect(level(), closeTo(one, 0.002), reason: 'the sine unchanged');
      message(310, 160); // 0.25
      expect(double.parse(shown('.f', 200, 340)), 0.25);
      expect(level(), closeTo(one, 0.002), reason: 'no number in the signal');
      message(420, 160); // 1 2 3
      expect(shown('.l', 310, 340), '1 2 3');
      expect(double.parse(shown('.f', 200, 340)), 1, reason: 'first item');
      click(at('.b', 530, 160));
      expect(shown('.b', 450, 340), 'on', reason: 'the bang came through');
      expect(level(), closeTo(one, 0.002));
    });

    test('mute-pass: chord muted and back; the nested fifth muted with it '
        'and left muted by a plain 0; ~begin adds nothing', () {
      open('mute-pass');
      expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
      toggle(at('.t', 200, 340), true);
      // Two sines at 0.1 that line up now and then.
      const both = 0.2 * panned;
      const fifth = 0.1 * panned;
      expect(level(), closeTo(both, 0.005), reason: '220 and 330');
      message(60, 160); // 1
      expect(level(), lessThan(1e-4), reason: 'chord and its ~outlet muted');
      message(170, 160); // 0
      expect(level(), closeTo(both, 0.005), reason: 'fifth never stopped');
      message(280, 160); // 1 1
      expect(level(), lessThan(1e-4));
      message(170, 160); // 0
      expect(level(), closeTo(fifth, 0.003), reason: 'fifth stays muted');
      message(390, 160); // 0 1
      expect(level(), closeTo(both, 0.005), reason: 'everything back');
      // Note 4.
      expect(
        gateway.readSignalNumber(inst, at('~number', 60, 680))!.value,
        0.5,
      );
    });

    test('ezdac-dspstate: one switch for the patch from ~ezdac or ~ezadc, '
        'reported by ~dspstate, timed by ~dsptime, costed by ~dspstress', () {
      open('ezdac-dspstate');
      expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
      final ezdac = at('~ezdac', 60, 340);
      final ezadc = at('~ezadc', 420, 400);
      // A click on the button sends the opposite of what it shows, as a
      // number, the way Phi's button does (#624).
      void clickSwitch(int id) => gateway.sendInt(
        inst,
        id,
        0,
        gateway.guiValue(inst, id) == 'on' ? 0 : 1,
      );
      toggle(at('.t', 200, 160), true);
      expect(level(), closeTo(0.2 * panned, 0.002));
      expect(gateway.guiValue(inst, ezdac), 'on');
      // Note 2: right to left, the block sizes, the rate and the switch.
      click(at('.b', 60, 480));
      loudness(2);
      expect(shown('.i', 60, 600), '1');
      expect(double.parse(shown('.f', 170, 600)), 48000);
      expect(shown('.i', 280, 600), '128');
      expect(shown('.i', 390, 600), '128');
      // Note 3: the time processed, in samples' worth of milliseconds.
      final timeButton = at('.b', 60, 700);
      double processed() {
        click(timeButton);
        loudness(1);
        return double.parse(shown('.f', 60, 820));
      }

      final t0 = processed();
      loudness(blockAt(1000));
      expect(processed() - t0, closeTo(1000, 6), reason: 'a second');
      // Note 4: a load reported, small and above 0.
      final load = double.parse(shown('.f', 280, 820));
      expect(load, inExclusiveRange(0, 100));
      // Note 1: a click on ~ezdac switches the patch off, and both buttons.
      clickSwitch(ezdac);
      expect(level(), lessThan(1e-4), reason: 'silent');
      expect(gateway.guiValue(inst, ezdac), 'off');
      expect(gateway.guiValue(inst, ezadc), 'off');
      expect(shown('.i', 60, 600), '0', reason: '~dspstate reports by itself');
      final stopped = processed();
      loudness(blockAt(1000));
      expect(processed(), stopped, reason: '~dsptime stands still');
      clickSwitch(ezdac);
      expect(level(), closeTo(0.2 * panned, 0.002), reason: 'back on');
      expect(gateway.guiValue(inst, ezdac), 'on');
      expect(shown('.i', 60, 600), '1');
      expect(processed(), lessThan(1000), reason: 'counted from 0 again');
      // stop and start into ~ezadc work the same one switch.
      message(420, 280); // stop
      expect(level(), lessThan(1e-4));
      expect(gateway.guiValue(inst, ezdac), 'off');
      message(420, 340); // start
      expect(level(), closeTo(0.2 * panned, 0.002));
      expect(gateway.guiValue(inst, ezdac), 'on');
      // The title note: ~ezadc is a button on the same switch too.
      clickSwitch(ezadc);
      expect(level(), lessThan(1e-4));
      expect(gateway.guiValue(inst, ezdac), 'off');
      clickSwitch(ezadc);
      expect(level(), closeTo(0.2 * panned, 0.002));
    });
  });

  test('every other sampling type libYSE 3.2 added that works in memory has '
      'a tutorial (#600)', () {
    for (final type in [
      '~table',
      '~buffir',
      '~stretch',
      '~stutter',
      '~polybuffer',
      '~waveform',
    ]) {
      expect(index.hasTutorial(type), isTrue, reason: type);
    }
  });

  // Played as the #583 group plays the first sampling tutorials: mounted on
  // master, one offline block at a time, opened in the scratch folder. A
  // buffer's samples are read straight from the engine (SampleBuffer), a
  // pitch is counted in zero crossings, and every wait on background work
  // (a buffer filled at load, a ~stretch job) has a wall-clock deadline.
  group(
    'the other sampling tutorials (#600) sound the way their notes say',
    () {
      late int inst;
      late PatcherGraphSnapshot graph;

      List<double> peaks(int blocks) => [
        for (var i = 0; i < blocks; i++)
          (() {
            System.instance
              ..renderOffline(1)
              ..update();
            return Channel.master.peakLinearPost();
          })(),
      ];
      double loudness([int blocks = 60]) => peaks(blocks).reduce(math.max);
      double level([int blocks = 100]) {
        loudness(100);
        return loudness(blocks);
      }

      int blockAt(double ms) => (ms * 48 / System.blockSize).floor();
      const panned = math.sqrt1_2;
      void until(bool Function() done, {String reason = ''}) {
        waitUntil(done, step: () => loudness(1));
        expect(done(), isTrue, reason: reason);
      }

      void open(String slug) {
        inst = gateway.createInstance(files: PatchFileScope.scratch);
        gateway.parseJson(inst, jsonEncode(load(slug).payload.dump));
        graph = gateway.enumerate(inst);
        gateway.mountAsSource(inst);
        until(() => gateway.isSourceReady(inst), reason: '$slug mounted');
        loudness(20);
      }

      tearDown(() {
        gateway.disposeInstance(inst);
        loudness(20);
      });

      int at(String type, double x, double y) => graph.objects
          .firstWhere(
            (o) => o.type == type && o.position == Offset(x, y),
            orElse: () => throw StateError('no $type at ($x, $y)'),
          )
          .handleId;
      void click(int id) => gateway.sendBang(inst, id, 0);
      void message(double x, double y) => click(at('.m', x, y));
      void toggle(int id, bool on) => gateway.sendInt(inst, id, 0, on ? 1 : 0);
      String shown(int id) => gateway.guiValue(inst, id).trim();
      double signal(int id) => gateway.readSignalNumber(inst, id)!.value;
      // The first channel of the named buffer, as the engine holds it; empty
      // when there is no such buffer.
      List<double> samples(String name) {
        final buffer = SampleBuffer.find(name);
        if (buffer == null) return const [];
        try {
          return buffer.copyOut(0).toList();
        } finally {
          buffer.dispose();
        }
      }

      // Rising zero crossings: cycles, give or take one.
      int rises(List<double> s) {
        var n = 0;
        for (var i = 1; i < s.length; i++) {
          if (s[i - 1] < 0 && s[i] >= 0) n++;
        }
        return n;
      }

      double top(List<double> s) => s.fold(0.0, (a, v) => math.max(a, v.abs()));
      // The minima of a ~scope's newest trace, [ms] from now.
      List<double> scope(int id, [double ms = 60]) {
        loudness(blockAt(ms));
        return gateway.readScope(inst, id)!.first.toList();
      }

      test('sig-table: an index read four ways, steps on every trigger, and '
          'entries drawn at random by weight', () {
        open('sig-table');
        // Note 1: the answer to getsamps writes the four pitches once the
        // buffer is four samples long.
        until(
          () => samples('notes').join(' ') == '220.0 330.0 440.0 660.0',
          reason: 'filled at load: ${samples('notes')}',
        );
        // Note 2.
        final out = at('~number', 200, 620);
        double read(double x, double y) {
          message(x, y);
          loudness(blockAt(150));
          return signal(out);
        }

        expect(read(60, 500), 330, reason: 'entry 1');
        expect(read(170, 500), 330, reason: 'interp 0: the one below');
        message(60, 560); // interp 1
        expect(read(170, 500), 385, reason: 'a line between');
        message(170, 560); // interp 2
        expect(read(170, 500), 440, reason: 'the nearest');
        expect(read(280, 500), 0, reason: 'past the end, extend 0');
        message(280, 560); // extend 1
        expect(read(280, 500), 660, reason: 'the last entry held');
        message(390, 560); // extend 2
        expect(read(280, 500), 330, reason: 'wrapped round to entry 1');
        message(500, 560); // inmap 0 1
        expect(read(390, 500), 440, reason: '0.5 of the way: entry 2');
        // Note 3: four steps a second, in order, round and round.
        final step = at('~number', 330, 800);
        // The values shown every 50 ms for [ms], each run of one value kept
        // once.
        List<double> runs(double ms) {
          final seen = <double>[];
          for (var t = 0.0; t < ms; t += 50) {
            loudness(blockAt(50));
            final v = signal(step);
            if (seen.isEmpty || seen.last != v) seen.add(v);
          }
          return seen;
        }

        const cycle =
            '220.0 330.0 440.0 660.0 220.0 330.0 440.0 660.0 '
            '220.0 330.0 440.0 660.0 220.0 330.0 440.0 660.0 '
            '220.0 330.0 440.0 660.0 220.0 330.0 440.0 660.0';
        var seen = runs(3000);
        expect(seen.length, inInclusiveRange(11, 13), reason: '$seen');
        expect(cycle, contains(seen.join(' ')), reason: 'in order: $seen');
        expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
        toggle(at('.t', 200, 860), true);
        expect(level(), closeTo(0.2 * panned, 0.002));
        message(200, 680); // triggermode 1
        seen = runs(3000);
        expect(seen.length, inInclusiveRange(22, 26), reason: '$seen');
        expect(cycle, contains(seen.sublist(1).join(' ')), reason: '$seen');
        message(340, 680); // triggermode 0
        // Note 4: at random, 660 three times as often as 220. Read half way
        // between two triggers.
        message(200, 740); // inputmode 2
        loudness(blockAt(125));
        final count = <double, int>{};
        for (var i = 0; i < 400; i++) {
          loudness(blockAt(250));
          count.update(signal(step), (n) => n + 1, ifAbsent: () => 1);
        }
        expect(count.keys.toSet(), {220.0, 330.0, 440.0, 660.0});
        final share = {for (final e in count.entries) e.key: e.value / 400};
        // Weights 220 : 330 : 440 : 660 out of 1650.
        expect(share[220], inInclusiveRange(0.07, 0.2), reason: '$count');
        expect(share[660], inInclusiveRange(0.32, 0.48), reason: '$count');
        expect(share[660]! / share[220]!, greaterThan(1.8), reason: '$count');
        message(330, 740); // inputmode 1
        seen = runs(2000);
        expect(cycle, contains(seen.sublist(1).join(' ')), reason: '$seen');
      });

      test('buffir: a click plays the taps back, noise comes out at their '
          'pitch, size and offset pick the taps, clear stops the ringing', () {
        open('buffir');
        until(() {
          final s = samples('taps');
          return s.length == 2400 && top(s) > 0.99 && s[10].abs() < 0.01;
        }, reason: 'a windowed sine at load');
        expect(rises(samples('taps')), inInclusiveRange(21, 22), reason: '440');
        const full = 0.3 * panned;
        // Note 1: a 50 ms ping, loudest in the middle.
        final button = at('.b', 60, 320);
        expect(loudness(), lessThan(1e-4));
        click(button);
        var p = peaks(blockAt(100));
        final loudest = p.indexOf(p.reduce(math.max));
        expect(p[loudest], closeTo(full, 0.005));
        expect(loudest, inInclusiveRange(blockAt(15), blockAt(35)));
        expect(p.sublist(blockAt(55)).reduce(math.max), lessThan(1e-4));
        // Note 2: noise through the taps, a whistle at 440 Hz: about 4.7
        // cycles in the scope's 512 samples.
        final noise = at('.t', 330, 380);
        final sc = at('~scope', 200, 680);
        toggle(noise, true);
        final whole = level(blockAt(500));
        expect(whole, inInclusiveRange(0.03, 0.15));
        for (var i = 0; i < 5; i++) {
          expect(rises(scope(sc, 100)), inInclusiveRange(4, 6), reason: '440');
        }
        // Note 3: the quiet start of the swell, then its loudest part.
        message(200, 500); // size 240
        expect(
          level(blockAt(500)),
          lessThan(0.1 * whole),
          reason: 'all but gone',
        );
        message(310, 500); // offset 1080
        expect(level(blockAt(500)), greaterThan(0.3 * whole));
        toggle(noise, false);
        loudness(20);
        click(button);
        p = peaks(blockAt(50));
        expect(p.reduce(math.max), closeTo(full, 0.01), reason: 'a loud tick');
        expect(p.sublist(3).reduce(math.max), lessThan(1e-4), reason: '5 ms');
        message(420, 500); // offset 0
        message(200, 560); // size 2400
        loudness(2);
        click(button);
        p = peaks(blockAt(100));
        expect(p.reduce(math.max), closeTo(full, 0.005));
        expect(p[blockAt(45)], greaterThan(1e-3), reason: '50 ms again');
        // Note 4: rings on, unless cleared.
        toggle(noise, true);
        loudness(100);
        toggle(noise, false);
        p = peaks(blockAt(100));
        expect(
          p.sublist(2, 6).reduce(math.max),
          greaterThan(1e-3),
          reason: 'rings',
        );
        expect(p.sublist(blockAt(55)).reduce(math.max), lessThan(1e-4));
        toggle(noise, true);
        loudness(100);
        toggle(noise, false);
        message(310, 560); // clear
        expect(loudness(), lessThan(1e-4), reason: 'stopped at once');
      });

      test(
        'stretch: twice as long at the same pitch, played when done; an '
        'octave up from the original; with readagain 0 the changes add up',
        () {
          open('stretch');
          bool holds(int frames, int cycles) {
            final s = samples('phrase');
            return s.length == frames && (rises(s) - cycles).abs() <= 2;
          }

          until(() {
            final s = samples('phrase');
            return holds(48000, 220) && top(s) > 0.99 && s[100].abs() < 0.01;
          }, reason: 'a second of a 220 Hz swell at load');
          final view = at('~waveform', 200, 320);
          final progress = at('.f', 200, 640);
          final button = at('.b', 60, 520);
          const full = 0.3 * panned;
          expect(loudness(), lessThan(1e-4));
          // Note 1: stretch 2.
          message(60, 460);
          click(button);
          until(() => holds(96000, 440), reason: 'two seconds of 220 Hz');
          until(
            () => double.parse(shown(progress)) == 1,
            reason: 'all the way: ${shown(progress)}',
          );
          // The bang plays the result, swelling to its loudest after a second.
          final p = peaks(blockAt(2300));
          expect(p.reduce(math.max), closeTo(full, 0.01));
          expect(p[blockAt(1000)], greaterThan(0.9 * full));
          expect(p[blockAt(1700)], inExclusiveRange(1e-3, 0.5 * full));
          expect(p.sublist(blockAt(2050)).reduce(math.max), lessThan(1e-4));
          until(
            () => gateway.readWaveform(inst, view)!.bufferLengthMs == 2000,
            reason: 'the view shows the longer buffer',
          );
          message(60, 640); // 1
          expect(loudness(blockAt(1200)), closeTo(full, 0.01), reason: 'again');
          loudness(blockAt(1000));
          // Note 2: from the original, an octave up at the same length.
          message(170, 460); // stretch 1
          message(280, 460); // pitchshift 2
          click(button);
          until(() => holds(48000, 440), reason: 'a second of 440 Hz');
          expect(loudness(blockAt(1000)), closeTo(full, 0.01));
          // Note 3: readagain 0, and every bang doubles it again.
          message(390, 460); // pitchshift 1
          message(200, 520); // readagain 0
          message(60, 460); // stretch 2
          click(button);
          until(() => holds(96000, 880), reason: 'two seconds of 440 Hz');
          click(button);
          until(() => holds(192000, 1760), reason: 'four seconds of 440 Hz');
          message(330, 520); // readagain 1
        },
      );

      test('stutter: a fragment held on a click, faster and slower, renewed '
          'twice a second by a metro, and cleared', () {
        open('stutter');
        final sc = at('~scope', 200, 560);
        // Rising zero crossings in the scope's 1024 samples, every 100 ms for
        // [ms].
        List<int> pitch(double ms) => [
          for (var t = 0.0; t < ms; t += 100) rises(scope(sc, 100)),
        ];
        const full = 0.2 * panned;
        expect(loudness(200), lessThan(1e-4), reason: 'before any trigger');
        // Note 1: the siren's last tenth of a second, held: one pitch for two
        // seconds, while the siren sweeps by at least 200 Hz in any two.
        click(at('.b', 200, 320));
        expect(level(), closeTo(full, 0.003));
        final held = pitch(2000);
        expect(
          held.reduce(math.max) - held.reduce(math.min),
          lessThanOrEqualTo(1),
          reason: 'stuck: $held',
        );
        // 240 to 640 Hz is 5 to 14 cycles in 1024 samples.
        expect(held.first, inInclusiveRange(4, 15));
        // Note 2: 20 Hz an octave up, 5 Hz an octave down.
        final base = held.reduce((a, b) => a + b) / held.length;
        double mean(List<int> r) => r.reduce((a, b) => a + b) / r.length;
        message(550, 320); // 20
        expect(mean(pitch(500)) / base, inInclusiveRange(1.7, 2.3));
        message(550, 380); // 5
        expect(mean(pitch(500)) / base, inInclusiveRange(0.35, 0.65));
        message(440, 320); // 10
        expect(mean(pitch(500)), closeTo(base, 1));
        // Note 3: a new fragment twice a second: never silent, never one pitch
        // for long. The metro keeps wall-clock time, so the audio is rendered
        // at the pace of the clock for three seconds: six fragments or so,
        // across most of the siren's sweep.
        toggle(at('.t', 330, 320), true);
        final p = <double>[];
        final r = <int>[];
        final clock = Stopwatch()..start();
        var rendered = 0.0;
        while (clock.elapsedMilliseconds < 3000) {
          if (rendered > clock.elapsedMilliseconds) {
            sleep(const Duration(milliseconds: 2));
            continue;
          }
          p.add(loudness(blockAt(100)));
          r.add(rises(gateway.readScope(inst, sc)!.first.toList()));
          rendered += 100;
        }
        expect(p.every((v) => (v - full).abs() < 0.005), isTrue, reason: '$p');
        expect(
          r.reduce(math.max) - r.reduce(math.min),
          greaterThanOrEqualTo(3),
          reason: 'the fragments follow the siren: $r',
        );
        toggle(at('.t', 330, 320), false);
        // A bang already on its way still copies: let it land first.
        final settle = Stopwatch()..start();
        while (settle.elapsedMilliseconds < 600) {
          loudness(1);
          sleep(const Duration(milliseconds: 2));
        }
        message(200, 440); // clear
        loudness(4);
        expect(loudness(200), lessThan(1e-4), reason: 'cleared');
      });

      test('polybuffer: three empty buffers added, filled by number, played by '
          'name, counted, dumped and cleared', () {
        open('polybuffer');
        final answer = at('.l', 60, 560);
        void ask(double x, String want) {
          message(x, 440);
          until(() => shown(answer) == want, reason: shown(answer));
        }

        // Load cleared the collection.
        ask(60, 'count 0');
        // Note 1.
        for (var i = 0; i < 3; i++) {
          message(60, 260); // appendempty 500
        }
        until(() => samples('kit.3').length == 24000, reason: 'kit.3 added');
        expect(samples('kit.1').length, 24000);
        expect(samples('kit.4'), isEmpty);
        expect(shown(at('.b', 360, 560)), 'on', reason: 'a change done');
        expect(loudness(), lessThan(1e-4), reason: 'silent buffers');
        // Note 3, before the fills: three, and the last line of the dump.
        ask(60, 'count 3');
        ask(170, '3 kit.3 none 500 1 48000');
        // Note 2: 220, 330 and 440 Hz, swelling.
        message(60, 320); // send 0 fill sin 110
        message(250, 320); // send 2 fill sin 165
        message(440, 320); // send 3 fill sin 220
        message(60, 380); // send 0 apply hanning
        until(() {
          final kit = [for (var i = 1; i <= 3; i++) samples('kit.$i')];
          return [for (final s in kit) rises(s)].join(' ') == '110 165 220' &&
              kit.every((s) => top(s) > 0.99 && s[50].abs() < 0.01);
        }, reason: 'filled and windowed');
        const one = 0.2 * panned;
        for (final x in [60.0, 170.0, 280.0]) {
          message(x, 620);
          final p = peaks(blockAt(600));
          expect(p.reduce(math.max), closeTo(one, 0.003), reason: 'at $x');
          expect(p.sublist(blockAt(510)).reduce(math.max), lessThan(1e-4));
        }
        for (final x in [60.0, 170.0, 280.0]) {
          message(x, 620);
        }
        expect(loudness(blockAt(500)), greaterThan(1.5 * one), reason: 'chord');
        // Note 3: clear.
        message(60, 200);
        ask(60, 'count 0');
        message(60, 620);
        expect(loudness(blockAt(500)), lessThan(1e-4), reason: 'kit.1 is gone');
      });

      test('waveform: a dragged selection out of the outlets and looped, the '
          'nearer edge moved, scrolled and zoomed, two views in step, and a '
          'stroke drawn, heard and redrawn', () {
        open('waveform');
        until(() {
          final s = samples('sweep');
          return s.length == 96000 && top(s) > 0.99 && s[100].abs() < 0.01;
        }, reason: 'two seconds of a 220 Hz swell at load');
        final view = at('~waveform', 60, 320);
        final lower = at('~waveform', 360, 440);
        void mouse(int id, double x, double y, int state) =>
            gateway.sendMessage(inst, id, 0, 'mouse $x $y $state');
        void drag(int id, (double, double) from, (double, double) to) {
          mouse(id, from.$1, from.$2, 1);
          mouse(id, (from.$1 + to.$1) / 2, (from.$2 + to.$2) / 2, 2);
          mouse(id, to.$1, to.$2, 0);
        }

        List<double> outlets() => [
          for (final x in [60.0, 130.0, 200.0, 270.0])
            double.parse(shown(at('.f', x, 460))),
        ];
        (double, double, double, double) shows(int id) {
          final v = gateway.readWaveform(inst, id)!;
          return (
            v.displayStart,
            v.displayLength,
            v.selectionStart,
            v.selectionEnd,
          );
        }

        const full = 0.3 * panned;
        expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
        toggle(at('.t', 200, 640), true);
        expect(level(blockAt(2000)), closeTo(full, 0.01), reason: 'the loop');
        // Note 1: a drag selects; the outlets and the loop follow.
        drag(view, (0.05, 0), (0.1, 0.5));
        expect(outlets(), [0, 0, 100, 200]);
        expect(shown(at('.l', 60, 520)), '0.1 0.5 0', reason: 'the last event');
        expect(
          level(blockAt(1000)),
          lessThan(0.15 * full),
          reason: 'the quiet start of the swell, round and round',
        );
        // Note 2: setmode 2 moves the nearer edge, the end here.
        message(440, 320);
        drag(view, (0.2, 0), (0.6, 0));
        expect(outlets().sublist(2), [100, 1200]);
        expect(level(blockAt(2000)), closeTo(full, 0.01), reason: 'the middle');
        // setmode 3: up zooms in around the click, sideways scrolls.
        message(550, 320);
        drag(view, (0.5, 0), (0.5, 1));
        var o = outlets();
        expect(o[1], closeTo(1000, 0.01), reason: 'half the length');
        expect(o[0], closeTo(500, 0.01), reason: 'around the middle');
        drag(view, (0.5, 0), (0.25, 0));
        o = outlets();
        expect(o[0], closeTo(750, 0.01), reason: 'a quarter of 1000 on');
        expect(o[1], closeTo(1000, 0.01));
        expect(o.sublist(2), [100, 1200], reason: 'the selection kept');
        // Note 3: the lower view shows what the upper one does.
        expect(shows(lower), (750.0, 1000.0, 100.0, 1200.0));
        // ...and the other way round: a selection dragged on the lower view
        // reaches the upper one and the loop.
        drag(lower, (0.2, 0), (0.3, 0));
        expect(shows(view), (750.0, 1000.0, 950.0, 1050.0));
        expect(level(blockAt(1000)), closeTo(full, 0.01), reason: 'the peak');
        message(330, 320); // setmode 1
        message(330, 380); // 0 0 500 1500
        expect(shows(view), (0.0, 0.0, 500.0, 1500.0));
        expect(shows(lower).$3, 500);
        expect(shows(lower).$4, 1500);
        expect(level(blockAt(1000)), closeTo(full, 0.01), reason: 'the middle');

        // Note 4: setmode 4 draws, the mouse's y the amplitude written (#635).
        // A stroke along the middle line across the loop, 500 to 1500 ms of
        // the whole buffer shown, writes silence in place: the buffer's
        // version stays, and the view reads its columns again (#629).
        PatchWaveformView read() => gateway.readWaveform(inst, view)!;
        // The loudest column between [from] and [to] of the width shown.
        double drawn(PatchWaveformView v, double from, double to) {
          final n = v.maxima.length;
          var loudest = 0.0;
          for (var i = (from * n).ceil(); i < (to * n).floor(); i++) {
            loudest = math.max(loudest, math.max(v.maxima[i], -v.minima[i]));
          }
          return loudest;
        }

        // The loudest sample of the buffer between [from] and [to] ms.
        double written(double from, double to) =>
            top(samples('sweep').sublist(from.round() * 48, to.round() * 48));

        final wave = read();
        expect(drawn(wave, 0.3, 0.7), greaterThan(0.99), reason: 'a swell');
        message(550, 840); // setmode 4
        expect(read().mode, PatchWaveformMode.draw);
        drag(view, (0.24, 0), (0.76, 0));
        expect(written(500, 1500), 0, reason: 'drawn along the middle line');
        expect(written(100, 400), greaterThan(0.1), reason: 'untouched');
        final silenced = read();
        expect(silenced.bufferVersion, wave.bufferVersion, reason: 'in place');
        expect(drawn(silenced, 0.26, 0.74), 0, reason: 'the view redraws');
        expect(drawn(silenced, 0.05, 0.2), greaterThan(0.1));
        expect(level(blockAt(1000)), lessThan(1e-4), reason: 'the loop');
        // vzoom 0.5 shows twice the range: the mouse's y is the place up the
        // view, and the object makes 0.8 (10% from the top) 1.6 (#647).
        message(330, 900); // vzoom 0.5
        expect(read().verticalZoom, 0.5);
        drag(view, (0.24, 0.8), (0.5, 0.8));
        expect(written(510, 990), closeTo(1.6, 1e-4), reason: 'near the top');
        expect(read().heightPositionOf(1.6), closeTo(0.1, 1e-6));
        expect(level(blockAt(1000)), closeTo(1.6 * full, 0.02), reason: 'up');
        // Dragged past the top edge (y 1.5), a stroke writes 3...
        drag(view, (0.5, 1.5), (0.76, 1.5));
        expect(written(1010, 1490), closeTo(3, 1e-4), reason: 'past the edge');
        // ...and with clipdraw 1 no more than the top of the view shows.
        message(440, 900); // clipdraw 1
        drag(view, (0.5, 1.5), (0.76, 1.5));
        expect(written(1010, 1490), closeTo(2, 1e-4), reason: 'held');
        expect(written(510, 990), closeTo(1.6, 1e-4), reason: 'kept');
        expect(drawn(read(), 0.5, 0.74), closeTo(2, 1e-4), reason: 'redrawn');
        message(550, 900); // vzoom 1
        expect(read().verticalZoom, 1);
        // No undo: fill sin 440, then apply hanning, start again.
        message(200, 200);
        message(330, 200);
        until(() {
          final s = samples('sweep');
          return written(500, 1500) > 0.99 && s[100].abs() < 0.01;
        }, reason: 'filled and windowed again');
        expect(drawn(read(), 0.3, 0.7), greaterThan(0.99), reason: 'redrawn');
        expect(level(blockAt(1000)), closeTo(full, 0.01), reason: 'heard');
        toggle(at('.t', 200, 640), false);
      });
    },
  );

  test('every sound file type libYSE 3.2 added has a tutorial (#601)', () {
    for (final type in [
      '~sfplay',
      '~sflist',
      '~sfrecord',
      '~sfinfo',
      '~playlist',
      '~sfizz',
    ]) {
      expect(index.hasTutorial(type), isTrue, reason: type);
    }
  });

  // Played as the sampling groups play theirs: mounted on master, opened in
  // the scratch folder. A sound file streams from disk, and every file a
  // patch reads or writes goes through Phi's path resolver, a Dart callback
  // (#566), so these render with the event loop running, and silence at the
  // pace of the wall clock (play, #656). A file the patch writes is waited
  // for by its contents (soundFileFrames, fileHolds), and every other wait on
  // background work has a wall-clock deadline (#604).
  group('sound file tutorials (#601) sound the way their notes say', () {
    late int inst;
    late PatcherGraphSnapshot graph;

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
    const panned = math.sqrt1_2;
    const full = 0.3 * panned;

    // [ms] of audio, the event loop running: the peak of every block.
    //
    // What needs wall-clock time is background work: an open or a preload
    // (through Phi's resolver, on the event loop), a stream reading a cue's
    // start back from disk, a stream's next buffer. While the engine waits on
    // it, a player is silent, and the silence a test measures is that wait in
    // audio time. So a silent block is rendered at the pace of the wall clock,
    // as the user hears it, and the waits weigh what they did before (#656).
    // A sounding block is rendered [fast] times faster: the stream reads a
    // buffer of STREAM_BUFFERSIZE frames ahead, most of a second at speed 1,
    // and a fill that is late anyway makes a silent block, which slows back
    // down. Measured: at [fast] 4 every block is the one at the wall clock's
    // pace; at 16 a start comes two blocks later.
    Future<List<double>> play(double ms) async {
      const fast = 4;
      final out = <double>[];
      final clock = Stopwatch()..start();
      var due = 0.0; // in wall-clock µs
      for (var b = 0; b < blockAt(ms); b++) {
        final peak = peaks(1).single;
        out.add(peak);
        due += msOf(1) * 1000 / (peak > 1e-6 ? fast : 1);
        while (clock.elapsedMicroseconds < due) {
          await Future<void>.delayed(const Duration(milliseconds: 1));
        }
      }
      return out;
    }

    // The loudest block of [p] from [from] to [to] ms.
    double within(List<double> p, double from, double to) => p
        .sublist(blockAt(from), math.min(blockAt(to), p.length))
        .reduce(math.max);
    // [p] from its first sound on: a play waits for the file work before it
    // (an open, resolved by Phi), so it starts a little after the click.
    List<double> heard(List<double> p) =>
        p.sublist(math.max(0, p.indexWhere((v) => v > 1e-6)));
    // How long [p] sounds, in ms, from its first block above silence to its
    // last. A fade's tail is quiet but not silent, so the floor is low.
    double lasts(List<double> p) {
      final q = heard(p);
      return msOf(q.lastIndexWhere((v) => v > 1e-6) + 1);
    }

    Future<void> settle(bool Function() done, {String reason = ''}) async {
      await waitUntilAsync(done, step: () => peaks(1));
      expect(done(), isTrue, reason: reason);
    }

    File file(String name) => File(path.join(scratch.path, name));

    Future<void> open(String slug) async {
      inst = gateway.createInstance(files: PatchFileScope.scratch);
      gateway.parseJson(inst, jsonEncode(load(slug).payload.dump));
      graph = gateway.enumerate(inst);
      gateway.mountAsSource(inst);
      await settle(() => gateway.isSourceReady(inst), reason: '$slug mounted');
      peaks(20);
    }

    tearDown(() {
      gateway.disposeInstance(inst);
      peaks(20);
    });

    int at(String type, double x, double y) => graph.objects
        .firstWhere(
          (o) => o.type == type && o.position == Offset(x, y),
          orElse: () => throw StateError('no $type at ($x, $y)'),
        )
        .handleId;
    void message(double x, double y) =>
        gateway.sendBang(inst, at('.m', x, y), 0);
    String shown(int id) => gateway.guiValue(inst, id).trim();
    double signal(int id) => gateway.readSignalNumber(inst, id)!.value;

    test('sfplay: whole, faster, slower, backward, from a point, paused, '
        'looped, and cues', () async {
      await open('sfplay');
      // Note 1: the buffer, two seconds filled at load, saved first.
      expect(file('song.wav').existsSync(), isFalse, reason: 'not at load');
      message(500, 260); // write song.wav
      await settle(
        () => soundFileFrames(file('song.wav')) == 96000,
        reason: 'song.wav written',
      );
      final pos = at('~number', 200, 720);
      final count = at('.i', 360, 840);
      // Note 1: open, then 1 (which waits for the open).
      message(60, 400); // open song.wav
      message(200, 400); // 1
      var p = await play(1000);
      expect(within(p, 0, 150), closeTo(full, 0.003), reason: 'at the start');
      expect(signal(pos), inInclusiveRange(800, 1000), reason: 'where it is');
      p.addAll(await play(1300));
      expect(within(heard(p), 1000, 1050), closeTo(full / 2, 0.02));
      expect(lasts(p), closeTo(2000, 30), reason: 'two seconds');
      expect(shown(count), '1', reason: 'the end bangs');
      message(200, 400); // 1
      await play(300);
      message(310, 400); // 0
      p = await play(200);
      expect(within(p, 100, 200), 0, reason: 'stopped');
      expect(shown(count), '2', reason: '0 bangs too');
      message(200, 400); // 1
      await play(500);
      message(420, 400); // pause
      p = await play(500);
      expect(within(p, 100, 500), 0, reason: 'paused');
      expect(shown(count), '2', reason: 'a pause does not bang');
      message(530, 400); // resume
      p = await play(1700);
      expect(
        within(p, 0, 100),
        allOf(lessThan(0.2), greaterThan(0.15)),
        reason: 'goes on from half a second in',
      );
      expect(lasts(p), closeTo(1500, 30));
      expect(shown(count), '3');
      // Note 2: the speed.
      message(60, 460); // 2
      message(200, 400); // 1
      p = await play(500);
      expect(signal(pos), inInclusiveRange(750, 1000), reason: 'twice as fast');
      p.addAll(await play(800));
      expect(lasts(p), closeTo(1000, 30), reason: 'in half the time');
      expect(shown(count), '4');
      message(170, 460); // 0.5
      message(200, 400); // 1
      await play(1000);
      expect(signal(pos), inInclusiveRange(400, 500), reason: 'half as fast');
      message(310, 400); // 0
      await play(100);
      message(280, 460); // -1
      message(200, 400); // 1
      p = await play(2200);
      expect(within(heard(p), 0, 100), lessThan(0.01), reason: 'from the end');
      expect(within(heard(p), 1900, 2000), closeTo(full, 0.01), reason: 'to 0');
      expect(lasts(p), closeTo(2000, 30));
      message(390, 460); // 1
      // Note 3: seek, and a loop.
      final before = int.parse(shown(count));
      message(60, 520); // seek 1000
      p = await play(1200);
      expect(within(heard(p), 0, 50), closeTo(full / 2, 0.02), reason: 'half');
      expect(lasts(p), closeTo(1000, 30));
      message(190, 520); // seek 500 1000
      p = await play(800);
      expect(within(heard(p), 0, 50), closeTo(full * 0.85, 0.02));
      expect(lasts(p), closeTo(500, 30), reason: 'stops at one second');
      expect(shown(count), '${before + 2}');
      message(360, 520); // loop 1
      message(200, 400); // 1
      p = heard(await play(4500));
      expect(within(p, 2000, 2100), closeTo(full, 0.01), reason: 'again');
      expect(within(p, 4000, 4100), closeTo(full, 0.01), reason: 'and again');
      expect(shown(count), '${before + 2}', reason: 'no bang in a loop');
      message(470, 520); // loop 0
      p = await play(2200);
      expect(within(p, 2000, 2200), 0, reason: 'finished');
      expect(shown(count), '${before + 3}');
      // Note 4: cues.
      message(60, 580); // preload 2 0 500
      message(230, 580); // 2
      p = await play(800);
      expect(within(p, 0, 150), closeTo(full, 0.01));
      expect(lasts(p), closeTo(500, 30), reason: 'the first half second');
      message(340, 580); // 2 2 1
      p = await play(3300);
      expect(lasts(p), closeTo(3000, 50), reason: '500 + 500 + 2000 ms');
      p = heard(p);
      expect(within(p, 500, 550), closeTo(full, 0.01), reason: 'cue 2 again');
      expect(within(p, 1000, 1050), closeTo(full, 0.01), reason: 'the file');
      expect(shown(count), '${before + 5}', reason: 'one bang per list');
    });

    test('sflist: cues under a name, two players, a change reaching both, '
        'set', () async {
      await open('sflist');
      expect(file('note.wav').existsSync(), isFalse, reason: 'not at load');
      message(470, 260); // write note.wav
      await settle(
        () => soundFileFrames(file('note.wav')) == 48000,
        reason: 'note.wav written',
      );
      final left = at('~sfplay', 60, 720);
      final right = at('~sfplay', 330, 720);
      // Whether [player] sounds [cue] now: it swells in from silence, so
      // 120 ms of it are enough to tell. Stops it again.
      Future<bool> sounds(int player, int cue) async {
        gateway.sendInt(inst, player, 0, cue);
        final heard = within(await play(120), 0, 120) > 0.01;
        gateway.sendInt(inst, player, 0, 0);
        await play(30);
        return heard;
      }

      // A preload is background work, and only playing tells it is done.
      Future<void> playable(int player, int cue, {bool yes = true}) async {
        var heard = !yes;
        await waitUntilAsync(
          () => heard == yes,
          step: () async => heard = await sounds(player, cue),
        );
        expect(heard, yes, reason: 'cue $cue');
      }

      // Note 1.
      message(60, 400); // preload 2 note.wav
      await playable(left, 2);
      message(60, 460); // preload 3 … 1.25
      await playable(left, 3);
      message(60, 520); // preload 4 … 1.5
      await playable(left, 4);
      // Note 2: an arpeggio, 1000 + 800 + 667 ms, each cue swelling.
      message(170, 660); // 2 3 4
      var p = await play(2700);
      expect(lasts(p), closeTo(2467, 30));
      p = heard(p);
      expect(within(p, 450, 550), closeTo(full, 0.01), reason: 'cue 2');
      expect(within(p, 1350, 1450), closeTo(full, 0.01), reason: 'cue 3');
      expect(within(p, 2100, 2170), closeTo(full, 0.01), reason: 'cue 4');
      expect(within(p, 995, 1005), lessThan(0.02), reason: 'between');
      // Both at once.
      message(60, 660); // 2
      message(330, 660); // 4
      p = await play(1100);
      expect(within(p, 0, 700), greaterThan(full * 1.2), reason: 'two tones');
      expect(lasts(p), closeTo(1000, 30));
      // Note 3: cleared for both.
      message(330, 400); // clear 4
      await playable(right, 4, yes: false);
      message(170, 660); // 2 3 4
      p = await play(2400);
      expect(lasts(p), closeTo(1800, 30), reason: 'stops after cue 3');
      message(60, 520); // preload 4 again
      await playable(right, 4);
      message(330, 600); // set
      await playable(right, 4, yes: false);
      expect(await sounds(left, 4), isTrue, reason: 'the left keeps bank');
      message(440, 600); // set bank
      await playable(right, 4);
      message(440, 400); // clear
      await playable(left, 2, yes: false);
      expect(await sounds(left, 3), isFalse);
    });

    test('sfrecord: until stopped, for a set time, with fades, and played '
        'back', () async {
      await open('sfrecord');
      final time = at('~number', 60, 460);
      final take = file('take.wav');
      // Note 1: open, 1, then 0.
      message(60, 220); // open take.wav
      message(200, 220); // 1
      await play(1000);
      expect(signal(time), inInclusiveRange(700, 1000), reason: 'counting');
      message(310, 220); // 0
      await play(50);
      final length = signal(time);
      // The number box holds the recording's length, the file's.
      await settle(
        () => soundFileFrames(take) == (length * 48).round(),
        reason: 'take.wav closed at $length ms',
      );
      expect(shown(at('.i', 200, 460)), '0', reason: 'nothing lost');
      // Note 2: played back.
      message(60, 560); // open take.wav
      message(200, 560); // 1
      var p = await play(length + 300);
      expect(within(p, 0, 150), closeTo(full, 0.003), reason: 'the sine');
      expect(lasts(p), closeTo(length, 10));
      // Note 3: one second exactly.
      message(60, 220); // open take.wav
      message(420, 220); // record 1000
      await play(1200);
      await settle(() => soundFileFrames(take) == 48000, reason: '1000 ms');
      expect(signal(time), 1000);
      // Note 4: fades.
      message(60, 300); // beginramp 200
      message(200, 300); // endramp 200
      message(60, 220); // open take.wav
      message(200, 220); // 1
      await play(800);
      message(310, 220); // 0
      await play(300);
      final faded = signal(time);
      expect(faded, greaterThan(900), reason: 'recorded on while it faded');
      await settle(
        () => soundFileFrames(take) == (faded * 48).round(),
        reason: 'take.wav closed at $faded ms',
      );
      message(60, 560); // open take.wav
      message(200, 560); // 1
      p = await play(faded + 300);
      expect(lasts(p), closeTo(faded, 10));
      p = heard(p);
      expect(within(p, 0, 20), lessThan(full * 0.2), reason: 'faded in');
      expect(within(p, 300, 400), closeTo(full, 0.003));
      expect(
        within(p, faded - 40, faded),
        lessThan(full * 0.3),
        reason: 'faded out',
      );
      message(330, 300); // beginramp 0
      message(460, 300); // endramp 0
    });

    test('sfinfo: a file named, another opened, and a change on disk '
        'reported', () async {
      await open('sfinfo');
      expect(file('clip.wav').existsSync(), isFalse, reason: 'not at load');
      message(200, 320); // write clip.wav
      message(340, 320); // writeflac clip.flac
      await settle(
        () => soundFileFrames(file('clip.flac')) == 24000,
        reason: 'clip.flac written',
      );
      expect(soundFileFrames(file('clip.wav')), 24000);
      final chans = at('.i', 60, 600);
      final bits = at('.i', 170, 600);
      final rate = at('.f', 280, 600);
      final length = at('.f', 390, 600);
      final type = at('.l', 60, 660);
      final name = at('.l', 170, 660);
      List<String> report() => [
        shown(chans),
        shown(bits),
        '${double.parse(shown(rate))}',
        '${double.parse(shown(length))}',
        shown(type),
        shown(name),
      ];
      // Note 1.
      expect(shown(name), isEmpty, reason: 'nothing read yet');
      gateway.sendBang(inst, at('.b', 60, 460), 0);
      await settle(() => shown(name) == 'clip.wav', reason: 'reported');
      expect(report(), ['1', '32', '48000.0', '500.0', 'float32', 'clip.wav']);
      // Note 2.
      message(270, 460); // open clip.flac
      await settle(() => shown(name) == 'clip.flac', reason: 'opened');
      expect(report(), ['1', '24', '48000.0', '500.0', 'int24', 'clip.flac']);
      gateway.sendInt(inst, bits, 0, 0);
      gateway.sendBang(inst, at('.b', 60, 460), 0);
      await settle(() => shown(bits) == '24', reason: 'the last file named');
      expect(shown(name), 'clip.flac');
      // Note 3.
      message(520, 320); // setsize 1500
      message(200, 320); // write clip.wav
      await settle(
        () => soundFileFrames(file('clip.wav')) == 72000,
        reason: 'three times as long',
      );
      message(130, 460); // open clip.wav
      await settle(() => shown(name) == 'clip.wav', reason: 'opened');
      expect(report(), ['1', '32', '48000.0', '1500.0', 'float32', 'clip.wav']);
    });

    test('playlist: clips appended and played, settings of their own, a '
        'selection, and the content', () async {
      await open('playlist');
      expect(file('fade.wav').existsSync(), isFalse, reason: 'not at load');
      message(500, 260); // write fade.wav
      await settle(
        () => soundFileFrames(file('fade.wav')) == 48000,
        reason: 'fade.wav written',
      );
      final list = at('~playlist', 60, 640);
      final pos = at('~number', 200, 780);
      final notes = at('.l', 340, 780);
      final count = at('.i', 200, 900);
      final clip = at('.l', 300, 900);
      // A click on a clip's row sends its number, as the node body does.
      void click(int n) => gateway.sendInt(inst, list, 0, n);
      PlaylistState drawn() =>
          PlaylistState.parse(gateway.guiValue(inst, list));
      Future<void> content(String clips) async {
        gateway.sendInt(inst, count, 0, -1);
        message(360, 580); // getcontent
        await settle(() => shown(count) == clips, reason: 'clips $clips');
      }

      // Note 1.
      message(60, 400); // append fade.wav, three times
      message(60, 400);
      message(60, 400);
      await content('3');
      expect(shown(clip), startsWith('clip 3 fade.wav '));
      // The node body draws a row per clip from the GUI value (#637).
      final rows = drawn();
      expect(rows.count, 3);
      expect(rows.clips.map((c) => c.name), everyElement('fade.wav'));
      expect(rows.clips.first.lengthMs, closeTo(1000, 1));
      expect(rows.clips.every((c) => c.isWhole), isTrue);
      expect(rows.playing, 0);
      click(1);
      var p = await play(500);
      expect(shown(notes), 'start 1 fade.wav');
      expect(drawn().playing, 1, reason: 'the row that plays');
      expect(
        drawn().where,
        inInclusiveRange(0.35, 0.5),
        reason: 'its playhead',
      );
      expect(signal(pos), inInclusiveRange(1.35, 1.5), reason: 'halfway');
      expect(within(p, 0, 150), closeTo(full, 0.003));
      p.addAll(await play(700));
      expect(lasts(p), closeTo(1000, 30));
      expect(shown(notes), 'done 1 fade.wav');
      click(2);
      await play(300);
      message(220, 400); // 0
      p = await play(200);
      expect(within(p, 100, 200), 0, reason: 'stopped');
      expect(shown(notes), 'done 2 fade.wav');
      // Note 2: speeds of their own.
      message(60, 460); // setclip 2 speed 1.25
      message(250, 460); // setclip 3 speed 1.5
      click(2); // waits for the setclips
      p = await play(1000);
      expect(lasts(p), closeTo(800, 30), reason: 'clip 2 at 1.25');
      click(2);
      await play(300);
      message(430, 460); // next
      p = await play(900);
      expect(shown(notes), 'done 3 fade.wav', reason: 'went on to 3');
      expect(lasts(p), closeTo(667, 30), reason: 'clip 3 at 1.5');
      click(1);
      await play(300);
      message(60, 520); // pause
      p = await play(300);
      expect(within(p, 100, 300), 0, reason: 'paused');
      message(170, 520); // resume
      p = await play(900);
      expect(within(p, 0, 100), lessThan(full * 0.8), reason: 'goes on');
      expect(lasts(p), closeTo(700, 30));
      message(280, 520); // loop 1
      click(1);
      p = heard(await play(2300));
      expect(within(p, 1000, 1100), closeTo(full, 0.01), reason: 'again');
      expect(within(p, 2000, 2100), closeTo(full, 0.01), reason: 'and again');
      message(390, 520); // loop 0
      p = await play(1100);
      expect(within(p, 1000, 1100), 0, reason: 'finished');
      // Note 3: a selection.
      message(60, 580); // selection 0 0.25
      click(1);
      p = await play(500);
      expect(lasts(p), closeTo(250, 30), reason: 'a quarter');
      await content('3');
      expect(shown(clip), contains(' 0. 250.'));
      expect(shown(clip), endsWith('speed 1.5'));
      expect(
        drawn().clips.every((c) => !c.isWhole && (c.end - 0.25).abs() < 1e-3),
        isTrue,
        reason: 'every row shades its first quarter',
      );
      message(220, 580); // selection 0 1
      click(1);
      p = await play(1200);
      expect(lasts(p), closeTo(1000, 30), reason: 'whole again');
      // Note 3 on the rows: a drag across clip 2 selects its second half, and
      // a drag on clip 3's grip moves it to the top, as the body sends them.
      var serial = drawn().serial;
      final select = PlaylistSelectDrag(clip: 2, at: 0.5)..update(1);
      gateway.sendMessage(inst, list, 0, select.message);
      await settle(() => drawn().serial != serial, reason: 'selected');
      expect(drawn().clips[1].start, closeTo(0.5, 1e-3));
      expect(drawn().clips[1].end, closeTo(1, 1e-3));
      click(2);
      p = await play(800);
      expect(lasts(p), closeTo(400, 30), reason: 'its second half at 1.25');
      serial = drawn().serial;
      final move = PlaylistMoveDrag(clip: 3, count: 3)..update(1);
      gateway.sendMessage(inst, list, 0, move.message);
      await settle(() => drawn().serial != serial, reason: 'moved');
      expect(drawn().clips[2].start, closeTo(0.5, 1e-3), reason: '2 went to 3');
      await content('3');
      expect(shown(clip), endsWith('speed 1.25'), reason: 'clip 2 is last');
      serial = drawn().serial;
      final back = PlaylistMoveDrag(clip: 1, count: 3)..update(3);
      gateway.sendMessage(inst, list, 0, back.message);
      await settle(() => drawn().serial != serial, reason: 'moved back');
      message(220, 580); // selection 0 1
      await content('3');
      expect(shown(clip), endsWith('speed 1.5'), reason: 'in order again');
      expect(drawn().clips.every((c) => c.isWhole), isTrue);
      // Note 4.
      message(500, 520); // remove 1
      await content('2');
      expect(shown(clip), startsWith('clip 2 fade.wav '));
      expect(shown(clip), endsWith('speed 1.5'), reason: 'clip 3 moved up');
      message(500, 580); // clear
      await content('0');
    });

    test('sfizz: an instrument the patch writes, keys, velocity, release, '
        'volume and MIDI', () async {
      await open('sfizz');
      // The title: the patch fills the sample and collects the line, and
      // writes nothing until a click.
      expect(file('sample.wav').existsSync(), isFalse, reason: 'not at load');
      message(180, 260); // write sample.wav
      await settle(
        () => soundFileFrames(file('sample.wav')) == 48000,
        reason: 'sample.wav written',
      );
      expect(file('sine.sfz').existsSync(), isFalse, reason: 'not saved yet');
      // Note 1: saved, then read.
      message(530, 440); // write sine.sfz
      await settle(
        () => fileHolds(file('sine.sfz'), (text) => text.contains('release')),
        reason: 'sine.sfz written',
      );
      expect(
        file('sine.sfz').readAsStringSync().trim(),
        '<region> sample=sample.wav pitch_keycenter=69 '
        'loop_mode=loop_continuous ampeg_release=0.5',
      );
      // A test-only recorder on the left outlet, to count the pitch.
      final sfizz = at('~sfizz', 60, 760);
      final probe = gateway.createObject(
        inst,
        '~buffer',
        args: 'sfizz-probe 100',
      );
      final rec = gateway.createObject(inst, '~record', args: 'sfizz-probe');
      gateway.connect(
        inst,
        fromHandleId: sfizz,
        outlet: 0,
        toHandleId: rec,
        inlet: 0,
      );
      List<double> recorded() {
        final buffer = SampleBuffer.find('sfizz-probe')!;
        try {
          return buffer.copyOut(0).toList();
        } finally {
          buffer.dispose();
        }
      }

      // The pitch now, in Hz: rising zero crossings in 100 ms, times ten.
      Future<int> pitch() async {
        gateway.sendInt(inst, rec, 0, 1);
        await play(150);
        final s = recorded();
        var n = 0;
        for (var i = 1; i < s.length; i++) {
          if (s[i - 1] < 0 && s[i] >= 0) n++;
        }
        return n * 10;
      }

      // The first key waits for the read.
      message(60, 520); // read sine.sfz
      message(60, 580); // 60 100
      var p = await play(300);
      final loud = within(p, 200, 300);
      expect(loud, greaterThan(0.05), reason: 'middle C sounds');
      expect(await pitch(), closeTo(262, 10), reason: 'middle C');
      // Note 2: two keys at once, and released.
      message(170, 580); // 64 100
      p = await play(300);
      expect(within(p, 200, 300), greaterThan(loud * 1.2), reason: 'both');
      message(280, 580); // 60 0
      message(390, 580); // 64 0
      p = await play(900);
      expect(within(p, 200, 300), greaterThan(0.005), reason: 'releasing');
      expect(within(p, 700, 900), lessThan(1e-3), reason: 'released');
      // Note 3: velocity.
      message(170, 640); // 100
      message(280, 640); // 69
      p = await play(300);
      final a = within(p, 200, 300);
      expect(await pitch(), closeTo(440, 10), reason: 'the A');
      message(390, 640); // 69 0
      await play(800);
      message(60, 640); // 30
      message(280, 640); // 69
      p = await play(300);
      expect(within(p, 200, 300), lessThan(a * 0.3), reason: 'soft');
      message(390, 640); // 69 0
      await play(800);
      // Note 4: volume, and MIDI.
      message(60, 700); // volume -12
      message(170, 640); // 100
      message(280, 640); // 69
      p = await play(300);
      expect(within(p, 200, 300), closeTo(a / 4, a * 0.05), reason: '-12 dB');
      message(390, 640); // 69 0
      message(190, 700); // volume 0
      await play(800);
      message(300, 700); // midievent 144 72 100
      p = await play(300);
      expect(within(p, 200, 300), greaterThan(0.05), reason: 'a note on');
      expect(await pitch(), closeTo(523, 10), reason: 'the C above');
      message(300, 760); // midievent 128 72 0
      p = await play(900);
      expect(within(p, 700, 900), lessThan(1e-3), reason: 'its note off');
      gateway
        ..deleteObject(inst, rec)
        ..deleteObject(inst, probe);
    });
  });

  test('every analysis type that turns a signal into events, and ~capture, '
      'has a tutorial (#612)', () {
    for (final type in [
      '~fzero',
      '~zerox',
      '~edge',
      '~change',
      '~thresh',
      '~spike',
      '~capture',
    ]) {
      expect(index.hasTutorial(type), isTrue, reason: type);
    }
  });

  // Played as the #585 group plays the first analysis tutorials: mounted on
  // master, one offline block at a time, opened in the scratch folder. These
  // objects report events, so the tutorials are read off their number boxes,
  // counters, list boxes, signal number boxes and scope, and the sound off the
  // master meter. Every wait on work outside the audio blocks (the mount, a
  // file written through Phi's path resolver) has a wall-clock deadline.
  group('analysis event tutorials (#612) report the way their notes say', () {
    late int inst;
    late PatcherGraphSnapshot graph;

    List<double> peaks(int blocks) => [
      for (var i = 0; i < blocks; i++)
        (() {
          System.instance
            ..renderOffline(1)
            ..update();
          return Channel.master.peakLinearPost();
        })(),
    ];
    double loudness([int blocks = 60]) => peaks(blocks).reduce(math.max);
    double level([int blocks = 100]) {
      loudness(100);
      return loudness(blocks);
    }

    int blockAt(double ms) => (ms * 48 / System.blockSize).floor();
    const panned = math.sqrt1_2;

    void open(String slug) {
      inst = gateway.createInstance(files: PatchFileScope.scratch);
      gateway.parseJson(inst, jsonEncode(load(slug).payload.dump));
      graph = gateway.enumerate(inst);
      gateway.mountAsSource(inst);
      waitUntil(() => gateway.isSourceReady(inst), step: () => loudness(1));
      expect(gateway.isSourceReady(inst), isTrue, reason: '$slug mounted');
      loudness(20);
    }

    tearDown(() {
      gateway.disposeInstance(inst);
      loudness(20);
    });

    int at(String type, double x, double y) => graph.objects
        .firstWhere(
          (o) => o.type == type && o.position == Offset(x, y),
          orElse: () => throw StateError('no $type at ($x, $y)'),
        )
        .handleId;
    void click(int id) => gateway.sendBang(inst, id, 0);
    void message(double x, double y) => click(at('.m', x, y));
    void toggle(int id, bool on) => gateway.sendInt(inst, id, 0, on ? 1 : 0);
    String shown(int id) => gateway.guiValue(inst, id).trim();
    double number(int id) => double.parse(shown(id));
    int count(int id) => int.parse(shown(id));
    double signal(int id) => gateway.readSignalNumber(inst, id)!.value;
    // A list box's numbers. A whole float shows as `26744.`.
    List<double> list(int id) => [
      for (final v in shown(id).split(RegExp(r'\s+')))
        if (v.isNotEmpty) double.parse(v.replaceFirst(RegExp(r'\.$'), '')),
    ];
    // A number box read after every block for [ms]: each new reading once,
    // the one it held before left out.
    List<double> reports(int box, double ms) {
      final seen = <String>[shown(box)];
      for (var b = 0; b < blockAt(ms); b++) {
        loudness(1);
        if (shown(box) != seen.last) seen.add(shown(box));
      }
      return [for (final v in seen.skip(1)) double.parse(v)];
    }

    test('fzero: pitch, peak and new notes of a sine and a sawtooth, an '
        'octave low right after a change, threshold and pitch range', () {
      open('fzero');
      expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
      final pitch = at('.f', 60, 680);
      final peak = at('.f', 160, 680);
      final notes = at('.i', 260, 800);
      // Note 1.
      loudness(blockAt(200));
      expect(number(pitch), closeTo(220, 0.01));
      expect(number(peak), closeTo(0.5, 1e-4));
      for (final (x, hz) in [(170.0, 330.0), (280.0, 110.0), (390.0, 440.0)]) {
        final before = count(notes);
        message(x, 140);
        loudness(blockAt(50));
        expect(number(pitch), closeTo(hz, 0.01), reason: 'within 50 ms');
        loudness(blockAt(50));
        expect(count(notes), before + 1, reason: 'one new note at $hz');
      }
      message(440, 200); // 2: the sawtooth
      loudness(blockAt(100));
      expect(number(pitch), closeTo(440, 0.2), reason: 'its note');
      message(330, 200); // 1
      toggle(at('.t', 60, 740), true);
      expect(level(), closeTo(0.5 * 0.2 * panned, 0.002));
      toggle(at('.t', 60, 740), false);
      // Note 2: from 110 up to 220, the first readings are still 110.
      message(280, 140);
      loudness(blockAt(100));
      message(60, 140);
      final after = reports(pitch, 100);
      expect(after.first, closeTo(110, 2), reason: 'an octave low: $after');
      final settled = after.indexWhere((v) => (v - 220).abs() < 0.01);
      expect(settled, greaterThan(0), reason: '$after');
      expect(after.last, closeTo(220, 0.01), reason: '$after');
      // Note 3: quieter; below the threshold, nothing; a rise is a note.
      message(310, 260); // 0.02
      loudness(blockAt(100));
      expect(number(peak), closeTo(0.02, 1e-4));
      expect(number(pitch), closeTo(220, 0.01));
      void silent(String why) {
        loudness(blockAt(100));
        expect(reports(pitch, 300), isEmpty, reason: why);
        expect(reports(peak, 300), isEmpty, reason: why);
      }

      message(420, 260); // 0.005
      silent('below the threshold');
      var before = count(notes);
      message(200, 260); // 0.5
      loudness(blockAt(100));
      expect(number(peak), closeTo(0.5, 1e-4));
      expect(count(notes), before + 1, reason: 'a rise is a new note');
      message(200, 380); // threshold 0.1
      message(310, 260); // 0.02
      silent('threshold 0.1');
      message(360, 380); // threshold 0.01
      loudness(blockAt(100));
      expect(number(peak), closeTo(0.02, 1e-4));
      message(200, 260); // 0.5
      loudness(blockAt(100));
      // Note 4: outside freqmin to freqmax, nothing.
      message(200, 440); // freqmin 200
      message(280, 140); // 110
      silent('below freqmin');
      expect(number(pitch), isNot(closeTo(110, 2)));
      message(60, 140); // 220
      loudness(blockAt(100));
      expect(number(pitch), closeTo(220, 0.01));
      message(360, 440); // freqmax 300
      message(390, 140); // 440
      silent('above freqmax');
      expect(number(pitch), isNot(closeTo(440, 2)));
      message(200, 500); // freqmin 40
      message(360, 500); // freqmax 4000
      loudness(blockAt(100));
      expect(number(pitch), closeTo(440, 0.01));
      message(200, 560); // onsetlist 1
      before = count(notes);
      message(60, 140); // 220
      loudness(blockAt(100));
      final onset = list(at('.l', 360, 680));
      expect(onset, hasLength(2), reason: '$onset');
      expect(onset[0], closeTo(220, 0.01));
      expect(onset[1], closeTo(0.5, 1e-3));
      expect(count(notes), before, reason: 'the button takes no list');
      message(360, 560); // onsetlist 0
      message(280, 140); // 110
      loudness(blockAt(100));
      expect(count(notes), before + 1, reason: 'a bang again');
    });

    test('zerox: crossings per block as a rough pitch, noise, and a click '
        'on every crossing', () {
      open('zerox');
      expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
      final n = at('~number', 60, 400);
      List<double> readings([int times = 10]) => [
        for (var i = 0; i < times; i++)
          (() {
            loudness(blockAt(100));
            return signal(n);
          })(),
      ];
      // Note 1.
      expect(readings(), everyElement(2));
      message(170, 140); // 1500
      loudness(blockAt(100));
      expect(readings(), everyElement(8));
      message(280, 140); // 3000
      loudness(blockAt(100));
      expect(readings(), everyElement(16));
      // Note 2: noise, about 64.
      message(500, 140); // 2
      loudness(blockAt(100));
      final noise = readings(20);
      expect(noise, everyElement(inInclusiveRange(40, 90)), reason: '$noise');
      final mean = noise.reduce((a, b) => a + b) / noise.length;
      expect(mean, closeTo(64, 6), reason: '$noise');
      message(390, 140); // 1
      message(60, 140); // 375
      loudness(blockAt(100));
      expect(readings(), everyElement(2));
      // Note 3: clicks of 0.2, then 0.05.
      toggle(at('.t', 200, 400), true);
      expect(level(), closeTo(0.2 * panned, 1e-4));
      message(200, 260); // set 0.05
      expect(level(), closeTo(0.05 * panned, 1e-4));
      message(310, 260); // set 0.2
      expect(level(), closeTo(0.2 * panned, 1e-4));
      toggle(at('.t', 200, 400), false);
      loudness(5);
      expect(loudness(), lessThan(1e-4));
    });

    test('edge and spike: bangs on switching on and off, the time between '
        'pulses, a refractory period, and the wait after a stop', () {
      open('edge-spike');
      final on = at('.i', 60, 380);
      final off = at('.i', 200, 380);
      final tog = at('.t', 60, 140);
      // Note 1.
      expect([count(on), count(off)], [0, 0]);
      toggle(tog, true);
      loudness(2);
      expect([count(on), count(off)], [1, 0]);
      loudness(blockAt(500));
      expect([count(on), count(off)], [1, 0], reason: 'held at 1');
      toggle(tog, false);
      loudness(2);
      expect([count(on), count(off)], [1, 1]);
      loudness(blockAt(500));
      expect([count(on), count(off)], [1, 1], reason: 'held at 0');
      // Notes 2 and 3.
      final ms = at('.f', 60, 700);
      Set<String> intervals() {
        loudness(blockAt(500));
        return {for (final v in reports(ms, 1000)) v.toStringAsFixed(1)}
          ..add(number(ms).toStringAsFixed(1));
      }

      expect(intervals(), {'125.0'});
      message(310, 580); // 200
      expect(intervals(), {'250.0'});
      message(420, 580); // 300
      expect(intervals(), {'375.0'});
      message(200, 580); // 0
      expect(intervals(), {'125.0'});
      // Note 4.
      message(170, 460); // 0: stopped
      loudness(blockAt(300));
      expect(reports(ms, 1000), isEmpty, reason: 'no pulses, no reports');
      message(60, 460); // 8
      final again = reports(ms, 500);
      expect(again.first, greaterThan(1000), reason: '$again');
      expect(again.last, closeTo(125, 0.05), reason: '$again');
    });

    test('thresh: one switch-on a second through the noise, many through a '
        'plain comparison, and as many with both thresholds at one level', () {
      open('sig-thresh');
      final schmitt = at('.i', 60, 560);
      final plain = at('.i', 330, 560);
      void restart() => message(200, 440); // 0
      // Note 1.
      restart();
      loudness(blockAt(5000));
      expect(count(schmitt), inInclusiveRange(4, 6), reason: 'once a second');
      expect(count(plain), greaterThan(4 * count(schmitt)), reason: 'chatter');
      // Note 2.
      message(330, 260); // 0.2 0.2
      restart();
      loudness(blockAt(5000));
      expect(count(schmitt), greaterThan(20), reason: 'chatters too');
      message(440, 260); // 0.1 0.3
      restart();
      loudness(blockAt(5000));
      expect(count(schmitt), inInclusiveRange(4, 6), reason: 'settled again');
      expect(count(plain), greaterThan(20));
    });

    test('change: 1 on a ramp up, -1 down, 0 held, a jump as a spike on the '
        'scope, and a sine as a square wave', () {
      open('sig-change');
      final n = at('~number', 60, 400);
      final scope = at('~scope', 200, 400);
      List<double> readings(int times, [double ms = 100]) => [
        for (var i = 0; i < times; i++)
          (() {
            loudness(blockAt(ms));
            return signal(n);
          })(),
      ];
      // Note 1.
      expect(readings(3), everyElement(0));
      message(60, 140); // 1 2000
      expect(readings(18), everyElement(1), reason: 'rising');
      loudness(blockAt(400));
      expect(readings(3), everyElement(0), reason: 'held');
      message(170, 140); // 0 2000
      expect(readings(18), everyElement(-1), reason: 'falling');
      loudness(blockAt(400));
      expect(readings(3), everyElement(0), reason: 'held');
      // Note 2: a jump is one sample, a spike on the scope only.
      loudness(blockAt(1000));
      message(280, 140); // 0.5
      var spike = false;
      for (var b = 0; b < blockAt(1500) && !spike; b++) {
        loudness(1);
        final t = gateway.readScope(inst, scope)!;
        spike = t.second.isNotEmpty && t.second.reduce(math.max) > 0.99;
      }
      expect(spike, isTrue, reason: 'the jump on the scope');
      expect(readings(10), everyElement(0), reason: 'not on the number box');
      // Note 3: a square wave, a quarter second each way.
      message(500, 140); // 2
      loudness(blockAt(200));
      final square = readings(40, 50);
      expect(square.toSet(), {1.0, -1.0});
      var runs = 1;
      for (var i = 1; i < square.length; i++) {
        if (square[i] != square[i - 1]) runs++;
      }
      expect(runs, inInclusiveRange(7, 9), reason: 'four a second: $square');
      final t = gateway.readScope(inst, scope)!;
      expect(t.first.reduce(math.min), -1);
      expect(t.second.reduce(math.max), 1);
    });

    test('capture: the latest samples, the first ones, started over, one a '
        'block, and written to a file', () async {
      open('sig-capture');
      loudness(blockAt(500));
      void inARow(List<double> v) {
        expect(v, hasLength(8), reason: '$v');
        for (var i = 1; i < v.length; i++) {
          expect(v[i] - v[i - 1], 1, reason: '$v');
        }
      }

      // Note 1: the end of the last block.
      final latest = at('.l', 60, 320);
      message(60, 200); // dump
      loudness(1);
      expect(count(at('.i', 500, 320)), 8);
      final first = list(latest);
      inARow(first);
      expect((first.last + 1) % System.blockSize, 0, reason: '$first');
      loudness(3);
      message(60, 200);
      loudness(1);
      final later = list(latest);
      inARow(later);
      expect(later.first, greaterThan(first.last));
      // Note 2: the first samples; clear, and the start of the next block.
      final kept = at('.l', 60, 520);
      message(60, 400); // dump
      loudness(1);
      expect(count(at('.i', 500, 520)), 8);
      expect(list(kept), [0, 1, 2, 3, 4, 5, 6, 7]);
      message(170, 400); // clear
      loudness(5);
      message(60, 400);
      loudness(1);
      final again = list(kept);
      inARow(again);
      expect(again.first, greaterThan(0));
      expect(again.first % System.blockSize, 0, reason: '$again');
      // Note 3: one sample a block, 128 apart, and written out.
      void apart(List<double> v) {
        expect(v, hasLength(8), reason: '$v');
        for (var i = 1; i < v.length; i++) {
          expect(v[i] - v[i - 1], System.blockSize, reason: '$v');
        }
        expect(v.first % System.blockSize, 0, reason: '$v');
      }

      message(60, 600); // dump
      loudness(1);
      expect(count(at('.i', 500, 720)), 8);
      apart(list(at('.l', 60, 720)));
      final file = File(path.join(scratch.path, 'capture.txt'));
      if (file.existsSync()) file.deleteSync();
      message(170, 600); // write capture.txt
      List<double> lines() => file.existsSync()
          ? [
              for (final l in file.readAsLinesSync())
                if (l.trim().isNotEmpty)
                  double.parse(l.trim().replaceFirst(RegExp(r'\.$'), '')),
            ]
          : const [];
      await waitUntilAsync(() => lines().length == 8, step: () => loudness(1));
      apart(lines());
    });
  });

  test(
    'every analysis type that reads a phasor clock has a tutorial (#613)',
    () {
      for (final type in ['~what', '~where', '~stepcounter']) {
        expect(index.hasTutorial(type), isTrue, reason: type);
      }
    },
  );

  // Played as the phasor rhythm group (#580) plays its tutorials: mounted on
  // master, one offline block at a time. A pluck is a ~comb rung by one
  // impulse, so a rhythm is the blocks where the master meter's per-block peak
  // sets in again; the readings come off the tutorials' number boxes, counters
  // and scope. A ~phasor's right inlet jumps it to a phase, which lines a
  // cycle up with the blocks: [blocksPer] turns milliseconds into exact block
  // periods from there.
  group('phasor clock analysis tutorials (#613) work the way their notes '
      'say', () {
    late int inst;
    late PatcherGraphSnapshot graph;
    // Blocks rendered so far, to line up onsets heard at different times.
    var now = 0;

    // The per-block peak, held over two blocks: a low note's peak swings from
    // block to block when its period is longer than a block.
    List<double> peaks(int blocks) {
      final raw = [
        for (var i = 0; i < blocks; i++)
          (() {
            System.instance
              ..renderOffline(1)
              ..update();
            now++;
            return Channel.master.peakLinearPost();
          })(),
      ];
      return [
        for (var i = 0; i < raw.length; i++)
          i == 0 ? raw[0] : math.max(raw[i], raw[i - 1]),
      ];
    }

    double loudness([int blocks = 60]) => peaks(blocks).reduce(math.max);
    int blockAt(double ms) => (ms * 48 / System.blockSize).floor();
    double blocksPer(double ms) => ms * 48 / System.blockSize;

    // The blocks, counted from [from], where the sound sets in again over the
    // next [ms]: rising past a quarter of the loudest within 16 blocks of
    // being below an eighth of it.
    List<int> onsets(double ms, {required int from}) {
      final p = peaks(blockAt(ms));
      final top = p.reduce(math.max);
      final start = now - p.length;
      return [
        for (var i = 16; i < p.length; i++)
          if (p[i] > top / 4 &&
              p[i - 1] <= top / 4 &&
              p.sublist(i - 16, i).reduce(math.min) < top / 8)
            start + i - from,
      ];
    }

    // [heard] lines up with [expected], in ms, to within two blocks.
    void expectAt(List<int> heard, List<double> expected, String why) {
      expect(heard, hasLength(expected.length), reason: '$why: $heard');
      for (var i = 0; i < heard.length; i++) {
        expect(
          heard[i],
          closeTo(blocksPer(expected[i]), 2),
          reason: '$why: $heard against $expected ms',
        );
      }
    }

    // The gaps between [heard] onsets in beats of [beat] ms, each within two
    // blocks of a whole beat.
    List<int> beats(List<int> heard, double beat) => [
      for (var i = 1; i < heard.length; i++)
        (() {
          final b = (heard[i] - heard[i - 1]) / blocksPer(beat);
          expect(
            (b - b.round()).abs() * blocksPer(beat),
            lessThanOrEqualTo(2),
            reason: '$heard: whole beats of $beat ms',
          );
          return b.round();
        })(),
    ];

    void open(String slug) {
      inst = gateway.createInstance();
      gateway.parseJson(inst, jsonEncode(load(slug).payload.dump));
      graph = gateway.enumerate(inst);
      gateway.mountAsSource(inst);
      waitUntil(() => gateway.isSourceReady(inst), step: () => loudness(1));
      expect(gateway.isSourceReady(inst), isTrue, reason: '$slug mounted');
      loudness(20);
    }

    tearDown(() {
      gateway.disposeInstance(inst);
      loudness(20);
    });

    int at(String type, double x, double y) => graph.objects
        .firstWhere(
          (o) => o.type == type && o.position == Offset(x, y),
          orElse: () => throw StateError('no $type at ($x, $y)'),
        )
        .handleId;
    void message(double x, double y) =>
        gateway.sendBang(inst, at('.m', x, y), 0);
    void toggle(double x, double y, bool on) =>
        gateway.sendInt(inst, at('.t', x, y), 0, on ? 1 : 0);
    double shown(int number) => gateway.readSignalNumber(inst, number)!.value;
    int count(int box) => int.parse(gateway.guiValue(inst, box).trim());
    // Jumps the tutorial's ~phasor to [phase] and returns the block it
    // happened at.
    late int phasor;
    int jump([double phase = 0]) {
      gateway.sendFloat(inst, phasor, 1, phase);
      return now;
    }

    // Silent once the pluck that may still ring has died away.
    void expectSilent(String why) {
      loudness(blockAt(300));
      expect(loudness(blockAt(2500)), lessThan(1e-4), reason: why);
    }

    test('what: a 3 + 3 + 2 rhythm and four even beats, drawn on the scope; '
        'which way the ramp passes; a new list on the downbeat', () {
      open('what');
      phasor = at('~phasor', 60, 200);
      expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
      // Note 1: 750, 750 and 500 ms apart, the start of the cycle at 0.
      toggle(200, 500, true);
      var t0 = jump();
      expectAt(onsets(4100, from: t0), [
        750,
        1500,
        2000,
        2750,
        3500,
        4000,
      ], '3 + 3 + 2');
      expect(
        loudness(blockAt(2000)),
        closeTo(0.3 * math.sqrt1_2, 0.01),
        reason: 'one impulse rings the comb at its full height',
      );
      // The scope's cycle: three spikes, 3/8, 3/8 and 2/8 of 128 points apart.
      final trace = gateway.readScope(inst, at('~scope', 400, 440))!.second;
      expect(trace, hasLength(128));
      final spikes = [
        for (var i = 0; i < trace.length; i++)
          if (trace[i] > 0.5) i,
      ];
      expect(spikes, hasLength(3), reason: '$spikes');
      final apart = [
        spikes[1] - spikes[0],
        spikes[2] - spikes[1],
        128 + spikes[0] - spikes[2],
      ]..sort();
      expect(apart[0], closeTo(32, 1), reason: '$spikes');
      expect(apart[1], closeTo(48, 1), reason: '$spikes');
      expect(apart[2], closeTo(48, 1), reason: '$spikes');
      message(360, 200); // 0 0.25 0.5 0.75
      t0 = jump();
      expectAt(onsets(4100, from: t0), [
        for (var ms = 500.0; ms <= 4000; ms += 500) ms,
      ], 'four even beats');
      // Note 2: a falling ramp, and the trigger modes. triggermode 3 is not
      // played: it is for stepped signals.
      message(170, 140); // -0.5
      loudness(blockAt(500));
      expect(onsets(4100, from: now).length, inInclusiveRange(8, 9));
      message(200, 260); // triggermode 0
      expectSilent('rising only, on a falling ramp');
      message(340, 260); // triggermode 1
      expect(onsets(4100, from: now).length, inInclusiveRange(8, 9));
      message(60, 140); // 0.5
      expectSilent('falling only, on a rising ramp');
      message(480, 260); // triggermode 2
      expect(onsets(4100, from: now).length, inInclusiveRange(8, 9));
      // Note 3: from the even beats to 3 + 3 + 2, 600 ms into a cycle.
      for (final sync in [false, true]) {
        message(sync ? 200 : 340, 320); // syncupdate 1 or 0
        message(360, 200); // 0 0.25 0.5 0.75
        loudness(blockAt(2500));
        t0 = jump();
        loudness(blockAt(600));
        message(200, 200); // 0 0.375 0.75
        expectAt(
          onsets(4100, from: t0),
          sync
              ? [1000, 1500, 2000, 2750, 3500, 4000]
              : [750, 1500, 2000, 2750, 3500, 4000],
          sync ? 'syncupdate 1: on the downbeat' : 'syncupdate 0: at once',
        );
      }
    });

    test('where: elapsed and remaining add up to a cycle at any tempo, an '
        'event and a beep 30 ms before every downbeat, a stopped ramp', () {
      open('where');
      phasor = at('~phasor', 60, 200);
      expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
      final elapsed = at('~number', 60, 320);
      final remaining = at('~number', 200, 320);
      final sum = at('~number', 340, 380);
      final events = at('.i', 60, 680);
      // Note 1, at 1, 2 and 0.5 Hz: about 0.3% for the rounding of one step.
      for (final (x, ms) in [(60.0, 1000.0), (170.0, 500.0), (280.0, 2000.0)]) {
        message(x, 140);
        loudness(blockAt(ms + 300));
        for (var i = 0; i < 8; i++) {
          loudness(blockAt(130));
          expect(shown(sum), closeTo(ms, ms * 0.003), reason: '$ms ms cycles');
          expect(shown(elapsed), inInclusiveRange(0, ms));
          expect(shown(remaining), inInclusiveRange(0, ms * 1.003));
        }
      }
      // Note 2: one event a cycle, and a beep 30 ms before each downbeat.
      toggle(340, 620, true);
      for (final (x, ms) in [(60.0, 1000.0), (170.0, 500.0)]) {
        message(x, 140);
        loudness(blockAt(1000));
        final t0 = jump();
        // The jump is this test's, not a downbeat: leave its blocks out.
        loudness(2);
        final before = count(events);
        expectAt(onsets(3 * ms + 100, from: t0), [
          for (var k = 1; k <= 3; k++) k * ms - 30,
        ], 'a beep 30 ms before the downbeat, $ms ms cycles');
        expect(count(events), before + 3, reason: 'one event a cycle');
      }
      // Note 3: a stopped ramp.
      message(60, 140); // 1
      jump();
      loudness(blockAt(400));
      message(390, 140); // 0
      loudness(blockAt(300));
      final held = shown(remaining);
      final from = shown(elapsed);
      final before = count(events);
      loudness(blockAt(1000));
      expect(shown(remaining), held, reason: 'the prediction holds');
      expect(shown(elapsed), closeTo(from + 1000, 110), reason: 'counting on');
      expect(count(events), before, reason: 'no downbeat comes');
      final p = peaks(blockAt(500));
      expect(p.reduce(math.min), greaterThan(0.01), reason: 'the note holds');
    });

    test('stepcounter: 2 1 3 beats, one count, the jumps that count, '
        'startmode after a reset, and when a new sequence takes over', () {
      open('stepcounter');
      phasor = at('~phasor', 60, 200);
      expect(loudness(), lessThan(1e-4), reason: 'both toggles start off');
      const beat = 250.0;
      final counted = at('~number', 250, 500);
      final step = at('~number', 380, 500);
      // The count and the step, read through the number boxes' 100 ms updates.
      Set<double> readings(int box, double ms) => {
        for (var i = 0; i < ms ~/ 50; i++)
          (() {
            loudness(blockAt(50));
            return shown(box);
          })(),
      };
      // Note 1.
      expect(readings(step, 3000), {0, 1, 2});
      expect(readings(counted, 3000), {0, 1, 2}, reason: 'up to 3 - 1');
      toggle(200, 560, true);
      final heard = onsets(4100, from: jump());
      final rhythm = beats(heard, beat);
      expect(rhythm.length, greaterThanOrEqualTo(4), reason: '$heard');
      final start = [2, 1, 3].indexOf(rhythm.first);
      expect(rhythm, [
        for (var i = 0; i < rhythm.length; i++) [2, 1, 3][(start + i) % 3],
      ], reason: '2 1 3, round again');
      message(310, 200); // 4
      loudness(blockAt(1100));
      expect(beats(onsets(4100, from: now), beat), everyElement(4));
      expect(readings(step, 1000), {0});
      expect(readings(counted, 2000), {0, 1, 2, 3});
      message(420, 200); // 1
      loudness(blockAt(1100));
      expect(beats(onsets(2100, from: now), beat), everyElement(1));
      message(200, 200); // 2 1 3
      // The low note on every beat.
      toggle(200, 560, false);
      toggle(460, 740, true);
      loudness(blockAt(300));
      expect(beats(onsets(2100, from: now), beat), everyElement(1));
      toggle(460, 740, false);
      toggle(200, 560, true);
      // Note 2.
      message(330, 260); // direction 1
      expectSilent('a rising phasor resets downward');
      message(460, 260); // direction 2
      expect(onsets(3100, from: now).length, greaterThan(3));
      message(170, 140); // -4
      expectSilent('a falling phasor resets upward');
      message(330, 260); // direction 1
      expect(onsets(3100, from: now).length, greaterThan(3));
      message(200, 260); // direction 0
      expect(onsets(3100, from: now).length, greaterThan(3));
      message(60, 140); // 4
      // Note 3: a reset half a beat before the next jump.
      for (final mode in [1, 0]) {
        message(mode == 1 ? 330 : 200, 320); // startmode
        jump(0.5);
        loudness(blockAt(1000));
        final t0 = jump(0.5);
        message(460, 320); // reset
        expectAt(
          onsets(2600, from: t0),
          mode == 1
              ? [125, 625, 875, 1625, 2125, 2375]
              : [375, 625, 1375, 1875, 2125],
          'startmode $mode',
        );
      }
      message(330, 320); // startmode 1
      // Note 4: 4 sent during the first step, a 2.
      for (final sync in [0, 1, 2]) {
        message(200 + 130.0 * sync, 380); // syncupdate
        message(200, 200); // 2 1 3
        message(460, 320); // reset
        final t0 = jump(0.5);
        loudness(blockAt(200));
        message(310, 200); // 4
        expectAt(onsets(4100, from: t0), switch (sync) {
          0 => [1125, 2125, 3125, 4125],
          1 => [625, 1625, 2625, 3625],
          _ => [625, 875, 1625, 2625, 3625],
        }, 'syncupdate $sync');
      }
    });
  });

  test('every display type of the analysis family has a tutorial (#614)', () {
    // Each draws as its own node body since #571, so each tutorial shows its
    // display rather than a box.
    for (final type in ['~scope', '~spectroscope', '~gridmeter', '~plot']) {
      expect(index.hasTutorial(type), isTrue, reason: type);
    }
  });

  // Played as the phasor clock group (#613) plays its tutorials: mounted on
  // master, one offline block at a time. What each display holds is read
  // with the gateway's typed display reads (#571), the same reads the node
  // bodies poll.
  group('display object tutorials (#614) show what their notes say', () {
    late int inst;
    late PatcherGraphSnapshot graph;

    List<double> peaks(int blocks) => [
      for (var i = 0; i < blocks; i++)
        (() {
          System.instance
            ..renderOffline(1)
            ..update();
          return Channel.master.peakLinearPost();
        })(),
    ];
    double loudness([int blocks = 60]) => peaks(blocks).reduce(math.max);
    int blockAt(double ms) => (ms * 48 / System.blockSize).floor();
    // A patch reaches each side of the master at √½ of its level.
    const panned = math.sqrt1_2;

    void open(String slug) {
      inst = gateway.createInstance();
      gateway.parseJson(inst, jsonEncode(load(slug).payload.dump));
      graph = gateway.enumerate(inst);
      gateway.mountAsSource(inst);
      waitUntil(() => gateway.isSourceReady(inst), step: () => loudness(1));
      expect(gateway.isSourceReady(inst), isTrue, reason: '$slug mounted');
      loudness(20);
    }

    tearDown(() {
      gateway.disposeInstance(inst);
      loudness(20);
    });

    int at(String type, double x, double y) => graph.objects
        .firstWhere(
          (o) => o.type == type && o.position == Offset(x, y),
          orElse: () => throw StateError('no $type at ($x, $y)'),
        )
        .handleId;
    void message(double x, double y) =>
        gateway.sendBang(inst, at('.m', x, y), 0);

    test('scope: samples per point and points per trace, a trigger that '
        'holds the sine still, a delay, and X against Y', () {
      open('scope');
      final scope = at('~scope', 60, 320);
      PatchScopeTrace trace([int blocks = 30]) {
        loudness(blocks);
        final t = gateway.readScope(inst, scope)!;
        expect(t.isEmpty, isFalse, reason: 'the scope drew a trace');
        return t;
      }

      // The sine's rising zero crossings in a trace: a point whose band
      // starts below 0 and ends above it, with the next one higher still.
      int cycles(PatchScopeTrace t) => [
        for (var i = 0; i < t.points - 1; i++)
          if (t.first[i] < 0 && t.second[i] >= 0 && t.second[i + 1] > 0) i,
      ].length;
      // Title note: 128 points of 4 samples, between two and three cycles.
      var t = trace();
      expect(t.xy, isFalse);
      expect(t.points, 128);
      expect(cycles(t), inInclusiveRange(2, 3));
      expect(t.first.reduce(math.min), closeTo(-1, 0.01));
      expect(t.second.reduce(math.max), closeTo(1, 0.01));
      for (var i = 0; i < t.points; i++) {
        expect(t.first[i], lessThanOrEqualTo(t.second[i]), reason: 'a band');
      }
      // Note 1: calccount and bufsize.
      message(200, 140); // calccount 1
      t = trace();
      expect(t.points, 128);
      expect(cycles(t), lessThanOrEqualTo(1), reason: 'about half a cycle');
      message(420, 140); // calccount 16
      t = trace(60);
      expect(cycles(t), inInclusiveRange(9, 10), reason: 'about nine cycles');
      message(310, 140); // calccount 4
      message(540, 140); // bufsize 32
      t = trace();
      expect(t.points, 32, reason: 'coarser steps');
      expect(cycles(t), lessThanOrEqualTo(1), reason: '128 samples');
      message(650, 140); // bufsize 128
      // Note 2: free running, the traces start anywhere in the cycle.
      final starts = <double>[];
      for (var i = 0; i < 6; i++) {
        starts.add(trace(5).first.first);
      }
      expect(
        starts.reduce(math.max) - starts.reduce(math.min),
        greaterThan(0.5),
        reason: 'the sine jumps about: $starts',
      );
      // trigger 1 at triglevel 0: every trace starts on the way up through 0.
      message(200, 200); // trigger 1
      trace(10);
      for (var i = 0; i < 6; i++) {
        t = trace(10);
        expect(t.first[0], inInclusiveRange(-0.05, 0.15), reason: 'at 0');
        expect(t.first[2], greaterThan(t.first[0]), reason: 'on the way up');
      }
      message(530, 200); // triglevel 0.5
      trace(10);
      for (var i = 0; i < 6; i++) {
        t = trace(10);
        expect(t.first[0], inInclusiveRange(0.45, 0.65), reason: 'at 0.5');
        expect(t.first[2], greaterThan(t.first[0]), reason: 'rising');
      }
      message(310, 200); // trigger 2
      trace(10);
      for (var i = 0; i < 6; i++) {
        t = trace(10);
        expect(t.second[0], inInclusiveRange(0.35, 0.55), reason: 'at 0.5');
        expect(t.second[2], lessThan(t.second[0]), reason: 'falling');
      }
      message(420, 200); // trigger 0
      message(660, 200); // triglevel 0
      // Note 3: a trace about every 11 ms, then one a second.
      int traces(double ms) {
        final before = gateway.readScope(inst, scope)!.traceNumber;
        loudness(blockAt(ms));
        return gateway.readScope(inst, scope)!.traceNumber - before;
      }

      expect(traces(1000), inInclusiveRange(85, 95));
      message(200, 260); // delay 1000
      loudness(blockAt(1100));
      expect(traces(3000), inInclusiveRange(2, 3), reason: 'one a second');
      // delay 0 takes over once the wait under way is over.
      message(310, 260); // delay 0
      loudness(blockAt(1100));
      expect(traces(1000), inInclusiveRange(85, 95));
      // Note 4: X against Y.
      final xy = at('~scope', 60, 600);
      PatchScopeTrace figure() {
        loudness(30);
        final f = gateway.readScope(inst, xy)!;
        expect(f.xy, isTrue, reason: 'a cord in the right inlet');
        expect(f.points, 256);
        return f;
      }

      double gap(PatchScopeTrace f) =>
          [for (var i = 0; i < f.points; i++) (f.first[i] - f.second[i]).abs()]
              .reduce(math.max);
      List<double> radii(PatchScopeTrace f) => [
        for (var i = 0; i < f.points; i++)
          math.sqrt(f.first[i] * f.first[i] + f.second[i] * f.second[i]),
      ];
      expect(gap(figure()), lessThan(1e-3), reason: 'in step: a line');
      message(420, 480); // 0.25
      expect(radii(figure()), everyElement(closeTo(1, 0.01)), reason: 'circle');
      message(200, 480); // 300
      final f = figure();
      expect(radii(f).reduce(math.min), lessThan(0.5), reason: 'Lissajous');
      // 200 across against 300 up: X turns back four times in 512 samples
      // (two cycles), Y six (three).
      int turns(List<double> v) => [
        for (var i = 1; i < v.length - 1; i++)
          if ((v[i] - v[i - 1]) * (v[i + 1] - v[i]) < 0) i,
      ].length;
      expect(turns(f.first), inInclusiveRange(4, 5));
      expect(turns(f.second), inInclusiveRange(6, 7));
      message(310, 480); // 200
      message(640, 480); // reset
      expect(radii(figure()), everyElement(closeTo(1, 0.01)), reason: 'again');
      message(530, 480); // 0
      expect(gap(figure()), lessThan(1e-3), reason: 'a line again');
    });

    test('spectroscope: a sine reads its amplitude, two sines part at 4096 '
        'and melt at 256, the interval, the phase', () {
      open('spectroscope');
      final spec = at('~spectroscope', 60, 440);
      // The newest frame after [ms]: long enough for a 4096 sample window
      // (85 ms) to hold only what was playing.
      PatchSpectrumFrame frame([double ms = 300]) {
        loudness(blockAt(ms));
        final f = gateway.readSpectrum(inst, spec)!;
        expect(f.isEmpty, isFalse, reason: 'the spectroscope drew a frame');
        return f;
      }

      List<int> peaksIn(PatchSpectrumFrame f) => [
        for (var j = 1; j < f.bins.length - 1; j++)
          if (f.bins[j] > 0.05 &&
              f.bins[j] >= f.bins[j - 1] &&
              f.bins[j] > f.bins[j + 1])
            j,
      ];
      // Title note and note 1.
      var f = frame();
      expect(f.phase, isFalse);
      expect(f.fftSize, 4096);
      expect(f.sampleRate, 48000);
      expect(f.bins, hasLength(2049));
      expect(peaksIn(f), [128]);
      expect(f.binFrequency(128), 1500);
      expect(f.bins[128], closeTo(0.5, 0.005), reason: 'its amplitude');
      message(280, 200); // 0.1
      expect(frame().bins[128], closeTo(0.1, 0.002), reason: '20 dB down');
      message(170, 200); // 0.5
      f = frame();
      expect(f.bins[128], closeTo(0.5, 0.005));
      expect(f.bins[127], closeTo(0.25, 0.01), reason: 'a few bins wide');
      expect(f.bins[129], closeTo(0.25, 0.01));
      // Note 2: 11.7 Hz apart, two peaks; 187.5 Hz apart, one.
      expect(f.binFrequency(1), closeTo(11.72, 0.01));
      message(450, 200); // 0.5 on the right
      f = frame();
      final two = peaksIn(f);
      expect(two, hasLength(2), reason: '$two');
      expect(f.binFrequency(two[0]), closeTo(1500, 6));
      expect(f.binFrequency(two[1]), closeTo(1600, 6));
      message(200, 320); // size 256
      f = frame();
      expect(f.fftSize, 256);
      expect(f.bins, hasLength(129));
      expect(f.binFrequency(1), 187.5);
      expect(peaksIn(f), hasLength(1), reason: 'one broad peak');
      message(310, 320); // size 4096
      expect(peaksIn(frame()), hasLength(2), reason: 'parted again');
      message(560, 200); // 0 on the right
      expect(peaksIn(frame()), [128]);
      // Note 3: the interval.
      int frames(double ms) {
        final before = gateway.readSpectrum(inst, spec)!.frameNumber;
        loudness(blockAt(ms));
        return gateway.readSpectrum(inst, spec)!.frameNumber - before;
      }

      expect(frames(1000), inInclusiveRange(49, 51), reason: 'every 20 ms');
      message(420, 320); // interval 500
      loudness(blockAt(600));
      expect(frames(2000), inInclusiveRange(3, 5), reason: 'twice a second');
      message(540, 320); // interval 20
      loudness(blockAt(600));
      expect(frames(1000), inInclusiveRange(45, 51));
      // The phase, from -π to π.
      message(200, 380); // phasespect 1
      f = frame();
      expect(f.phase, isTrue);
      expect(f.bins, hasLength(2049));
      expect(f.bins.reduce(math.min), greaterThanOrEqualTo(-math.pi - 1e-4));
      expect(f.bins.reduce(math.max), lessThanOrEqualTo(math.pi + 1e-4));
      message(320, 380); // phasespect 0
      f = frame();
      expect(f.phase, isFalse);
      expect(f.bins[128], closeTo(0.5, 0.005));
    });

    test('gridmeter: a cell per sine, 6 dB a step, the mute states mute the '
        'sines, the range, the attack and the release', () {
      open('gridmeter');
      final grid = at('~gridmeter', 480, 560);
      PatchGridMeterReading read([double ms = 600]) {
        loudness(blockAt(ms));
        return gateway.readGridMeter(inst, grid)!;
      }

      // Title note: four cells, each sine 6 dB down a tenth darker.
      var g = read();
      expect(g.cells, 4);
      expect(g.muted, everyElement(isFalse));
      expect(g.levels[0], closeTo(1, 0.03));
      for (var i = 1; i < 4; i++) {
        expect(
          g.levels[i - 1] - g.levels[i],
          closeTo(0.1, 0.02),
          reason: '${g.levels}',
        );
      }
      expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
      gateway.sendInt(inst, at('.t', 200, 800), 0, 1);
      // The four sines on master: what is left after the mutes, settled.
      double heard() {
        loudness(blockAt(100));
        return loudness(blockAt(200));
      }

      final all = heard();
      expect(all, greaterThan(0.1), reason: 'all four');
      // Note 1.
      message(560, 200); // mute 2 1
      g = read(100);
      expect(g.muted, [false, true, false, false]);
      expect(g.levels[1], greaterThan(0.8), reason: 'metered before the mute');
      expect(heard(), lessThan(all), reason: 'the 330 Hz sine drops out');
      message(670, 200); // mute 2 0
      expect(read(100).muted, everyElement(isFalse));
      expect(heard(), closeTo(all, 0.01));
      message(560, 260); // solo 3
      expect(read(100).muted, [true, true, false, true]);
      expect(heard(), closeTo(0.25 * 0.1 * panned, 0.001), reason: 'only 440');
      message(670, 260); // solo 0
      expect(read(100).muted, everyElement(isFalse));
      message(560, 320); // 0 1 0 1
      expect(read(100).muted, [false, true, false, true]);
      message(670, 320); // muteall 1
      expect(read(100).muted, everyElement(isTrue));
      expect(heard(), lessThan(1e-4), reason: 'all muted');
      // A cell's own mute message, as a click sends it.
      gateway.sendMessage(inst, grid, 0, 'mute 1 0');
      expect(read(100).muted, [false, true, true, true]);
      expect(heard(), closeTo(0.1 * panned, 0.002), reason: 'only 220');
      message(670, 260); // solo 0
      expect(read(100).muted, everyElement(isFalse));
      // Note 2: the range.
      message(560, 380); // range 24
      g = read();
      expect(g.levels[1], closeTo(0.75, 0.05), reason: '6 dB of 24');
      expect(g.levels[3], closeTo(0.25, 0.05), reason: '18 dB: dim');
      message(670, 380); // range 60
      expect(read().levels[3], closeTo(0.7, 0.05));
      // Note 3: the fourth cell falls about 30 dB a second at release 300,
      // ten times slower at 3000, and rises within a few hundred ms.
      double fourth() => gateway.readGridMeter(inst, grid)!.levels[3];
      final lit = fourth();
      // The dB the fourth cell falls over a second after its sine stops.
      double fall() {
        final from = fourth();
        message(480, 140); // 0
        loudness(blockAt(1000));
        return (from - fourth()) * 60;
      }

      final fell = fall();
      expect(fell, inInclusiveRange(25, 35), reason: '$fell dB in a second');
      message(590, 140); // 0.125
      loudness(blockAt(1000));
      expect(fourth(), closeTo(lit, 0.02), reason: 'lit again');
      message(560, 500); // release 3000
      final slower = fall();
      expect(slower, closeTo(fell / 10, fell / 30), reason: 'ten times');
      message(560, 440); // attack 10
      message(590, 140); // 0.125
      loudness(blockAt(40));
      expect(fourth(), closeTo(lit, 0.02), reason: 'straight up');
      message(670, 440); // attack 300
      message(670, 500); // release 300
      expect(fall(), closeTo(fell, 3), reason: 'back');
    });

    test('plot: a list and its first value, the axes, frames of a sine, '
        'a buffer whole and in part, and in decibels', () {
      open('plot');
      final lists = at('~plot', 60, 320);
      final frames = at('~plot', 60, 720);
      PatchPlotSubplot shown(int plot, [int subplot = 0]) {
        loudness(5);
        return gateway.readPlot(inst, plot)!.subplots[subplot];
      }

      // Title note: 8 values, then two subplots of 128.
      var s = shown(lists);
      expect(gateway.readPlot(inst, lists)!.points, 8);
      expect(s.values, everyElement(0));
      expect(s.domain, const PatchPlotAxis(start: 0, end: 1, log: false));
      expect(s.range, const PatchPlotAxis(start: -1, end: 1, log: false));
      expect(gateway.readPlot(inst, frames)!.points, 128);
      expect(gateway.readPlot(inst, frames)!.subplots, hasLength(2));
      // Note 1.
      message(60, 140); // the triangle
      expect(shown(lists).values, [0, 0.5, 1, 0.5, 0, -0.5, -1, -0.5]);
      message(310, 140); // -1
      expect(shown(lists).values, [-1, 0.5, 1, 0.5, 0, -0.5, -1, -0.5]);
      message(200, 200); // definerange 0 1
      s = shown(lists);
      expect(s.range, const PatchPlotAxis(start: 0, end: 1, log: false));
      expect(s.range.position(s.yOrigin), 0, reason: 'x axis at the bottom');
      message(360, 200); // definerange -1 1
      expect(shown(lists).range.start, -1);
      message(200, 260); // definedomain -1 1
      s = shown(lists);
      expect(s.domain, const PatchPlotAxis(start: -1, end: 1, log: false));
      expect(s.domain.position(s.xOrigin), 0.5, reason: 'y axis in the middle');
      message(360, 260); // definedomain 0 1
      expect(shown(lists).domain.start, 0);
      // Note 2: a sine standing still, two cycles of it.
      int frameNumber() => gateway.readPlot(inst, frames)!.frameNumber;
      final before = frameNumber();
      loudness(blockAt(1000));
      expect(frameNumber() - before, inInclusiveRange(14, 31));
      final sine = shown(frames).values.toList();
      expect(sine.reduce(math.max), closeTo(1, 0.01));
      expect(sine.reduce(math.min), closeTo(-1, 0.01));
      int ups(List<double> v) => [
        for (var i = 1; i < v.length; i++)
          if (v[i - 1] < 0 && v[i] >= 0) i,
      ].length;
      expect(ups(sine), 2, reason: 'about two cycles');
      loudness(blockAt(500));
      final later = shown(frames).values;
      for (var i = 0; i < sine.length; i++) {
        expect(later[i], closeTo(sine[i], 1e-3), reason: 'it stands still');
      }
      // The buffer, filled in the background as the patch opened.
      message(200, 540); // refer wave
      List<double> buffer() => shown(frames, 1).values.toList();
      waitUntil(() => buffer().reduce(math.max) > 0.9, step: () => loudness(4));
      var b = buffer();
      expect(ups(b), inInclusiveRange(3, 4), reason: 'four cycles');
      expect(b.reduce(math.max), closeTo(1, 0.01));
      expect(b.reduce(math.min), closeTo(-1, 0.01));
      message(310, 540); // refer wave 1 0 25
      waitUntil(() => ups(buffer()) <= 1, step: () => loudness(4));
      b = buffer();
      expect(b.reduce(math.max), closeTo(1, 0.01), reason: 'one cycle');
      expect(b.reduce(math.min), closeTo(-1, 0.01));
      expect(b[32], closeTo(1, 0.01), reason: 'its peak a quarter in');
      // Note 3: the buffer in decibels.
      message(200, 540); // refer wave
      waitUntil(() => ups(buffer()) >= 3, step: () => loudness(4));
      message(200, 600); // definefilter atodb
      message(360, 600); // definerange -60 0
      s = shown(frames, 1);
      expect(s.decibels, isTrue);
      expect(s.range, const PatchPlotAxis(start: -60, end: 0, log: false));
      // The engine sends the values already in decibels: near 0 at the
      // peaks, far below -60 at the zero crossings.
      final db = s.values;
      expect(db.reduce(math.max), closeTo(0, 0.1), reason: 'the peaks');
      expect(db.reduce(math.min), lessThan(-60), reason: 'a deep notch');
      expect(db.where((v) => v > -6), hasLength(greaterThan(32)));
      // Phi shows them as sent (#643): the peaks at the top of -60..0, the
      // silent samples, if any, off the bottom.
      final up = [
        for (var j = 0; j < db.length; j++) s.range.position(s.shown(j)),
      ];
      expect(up.reduce(math.max), closeTo(1, 0.01), reason: 'the top');
      expect(up.where((p) => p > 1.001), isEmpty, reason: 'nothing above');
      expect(up.reduce(math.min), lessThan(0), reason: 'below the bottom');
      message(200, 660); // definefilter none
      message(360, 660); // definerange -1 1
      s = shown(frames, 1);
      expect(s.decibels, isFalse);
      expect(s.range.start, -1);
      expect(s.values.reduce(math.max), closeTo(1, 0.01));
    });
  });

  test('every signal math function type libYSE 3.2 added has a tutorial '
      '(#618)', () {
    for (final type in [
      '~cos',
      '~cosx',
      '~sinx',
      '~tanx',
      '~asin',
      '~acos',
      '~atan',
      '~atan2',
      '~sinh',
      '~cosh',
      '~tanh',
      '~asinh',
      '~acosh',
      '~atanh',
      '~pow',
      '~sqrt',
      '~log',
    ]) {
      expect(index.hasTutorial(type), isTrue, reason: type);
    }
  });

  // Played the way the app plays a tutorial, as the arithmetic group (#586)
  // does: mounted on master, one offline block at a time. The numbers are
  // read off the tutorials' signal number boxes, the shapes off their scopes,
  // and the sound off the master meter.
  group('signal math function tutorials (#618) work the way their notes '
      'say', () {
    late int inst;
    late PatcherGraphSnapshot graph;

    List<double> peaks(int blocks) => [
      for (var i = 0; i < blocks; i++)
        (() {
          System.instance
            ..renderOffline(1)
            ..update();
          return Channel.master.peakLinearPost();
        })(),
    ];
    double loudness([int blocks = 60]) => peaks(blocks).reduce(math.max);
    double level([int blocks = 100]) {
      loudness(100);
      return loudness(blocks);
    }

    int blockAt(double ms) => (ms * 48 / System.blockSize).floor();
    // A patch reaches each side of the master at √½ of its level.
    const panned = math.sqrt1_2;

    void open(String slug) {
      inst = gateway.createInstance();
      gateway.parseJson(inst, jsonEncode(load(slug).payload.dump));
      graph = gateway.enumerate(inst);
      gateway.mountAsSource(inst);
      waitUntil(() => gateway.isSourceReady(inst), step: () => loudness(1));
      expect(gateway.isSourceReady(inst), isTrue, reason: '$slug mounted');
      loudness(20);
    }

    tearDown(() {
      gateway.disposeInstance(inst);
      loudness(20);
    });

    int at(String type, double x, double y) => graph.objects
        .firstWhere(
          (o) => o.type == type && o.position == Offset(x, y),
          orElse: () => throw StateError('no $type at ($x, $y)'),
        )
        .handleId;
    void click(double x, double y) => gateway.sendBang(inst, at('.m', x, y), 0);
    void toggle(double x, double y, bool on) =>
        gateway.sendInt(inst, at('.t', x, y), 0, on ? 1 : 0);
    double shown(int id) => gateway.readSignalNumber(inst, id)!.value;
    List<int> numbers(List<double> xs, double y) => [
      for (final x in xs) at('~number', x, y),
    ];
    // Clicks the message box at ([x], [y]) and checks [boxes] against [want]
    // once the signal number boxes, which update every 100 ms, have caught
    // up.
    void answers(double x, double y, List<int> boxes, List<double> want) {
      click(x, y);
      loudness(blockAt(150));
      final got = [for (final b in boxes) shown(b)];
      for (var i = 0; i < want.length; i++) {
        final tolerance = math.max(1e-4, want[i].abs() * 1e-5);
        expect(got[i], closeTo(want[i], tolerance), reason: 'at $x: $got');
      }
    }

    // The latest trace of the scope at ([x], [y]), one that starts after
    // whatever was clicked last: its 4 * 256 samples last 21 ms.
    PatchScopeTrace trace(double x, double y) {
      loudness(blockAt(100));
      final t = gateway.readScope(inst, at('~scope', x, y))!;
      expect(t.isEmpty, isFalse, reason: 'the scope at ($x, $y) drew');
      return t;
    }

    double lowest(PatchScopeTrace t) => t.first.reduce(math.min);
    double highest(PatchScopeTrace t) => t.second.reduce(math.max);
    // How often a trace crosses 0 going up, by the middle of each point's
    // span.
    int crossings(PatchScopeTrace t) {
      var n = 0;
      for (var i = 1; i < t.points; i++) {
        final a = (t.first[i - 1] + t.second[i - 1]) / 2;
        final b = (t.first[i] + t.second[i]) / 2;
        if (a < 0 && b >= 0) n++;
      }
      return n;
    }

    // The jumps in a trace: two neighbouring points, eight samples, that span
    // more than 1, where a smooth 220 Hz wave moves less than 0.25. A jump
    // inside a point spans both pairs it is in, so it is counted once.
    int jumps(PatchScopeTrace t) {
      var n = 0;
      for (var i = 1; i < t.points; i++) {
        final span =
            math.max(t.second[i], t.second[i - 1]) -
            math.min(t.first[i], t.first[i - 1]);
        if (span > 1) {
          n++;
          i++;
        }
      }
      return n;
    }

    // The share of a scope's points that reach above [threshold], averaged
    // over five traces: a trace need not hold whole cycles.
    double share(double x, double y, double threshold) {
      var sum = 0.0;
      for (var i = 0; i < 5; i++) {
        final t = trace(x, y);
        sum += t.second.where((v) => v > threshold).length / t.points;
      }
      return sum / 5;
    }

    test('signal-trig: a phase in cycles against radians; one ramp, a '
        'cosine both ways, an octave up and a half turn; a sine of a sine', () {
      open('signal-trig');
      expect(loudness(), lessThan(1e-4), reason: 'the toggles start off');
      // Note 1: ~cos, ~cosx, ~sinx and ~tanx of 0.25, 0.5, pi/4 and pi.
      final ops = numbers([60, 150, 240, 330], 340);
      for (final (x, v) in [
        (60.0, 0.25),
        (170.0, 0.5),
        (280.0, 0.785398),
        (390.0, 3.14159),
      ]) {
        answers(x, 160, ops, [
          math.cos(2 * math.pi * v),
          math.cos(v),
          math.sin(v),
          math.tan(v),
        ]);
      }
      // Note 2: ~cos of the ramp and ~cosx of the ramp in radians agree.
      toggle(60, 420, true);
      expect(level(), closeTo(0.2 * panned, 0.003));
      // A trace is 1024 samples, 4.7 cycles of 220 Hz.
      final cycle = inInclusiveRange(4, 5);
      for (final t in [trace(330, 480), trace(330, 600)]) {
        expect(lowest(t), closeTo(-1, 1e-3));
        expect(highest(t), closeTo(1, 1e-3));
        expect(crossings(t), cycle, reason: 'one cycle per ramp');
        expect(jumps(t), 0, reason: 'a smooth wave');
      }
      click(420, 420); // 12.5664
      var t = trace(330, 600);
      expect(crossings(t), inInclusiveRange(9, 10), reason: 'an octave up');
      expect(jumps(t), 0);
      expect(level(), closeTo(0.2 * panned, 0.003));
      click(200, 420); // 3.14159
      t = trace(330, 600);
      expect(crossings(t), cycle, reason: 'still 220 Hz');
      expect(jumps(t), cycle, reason: 'a jump back up every cycle');
      expect(lowest(t), closeTo(-1, 1e-3));
      expect(highest(t), closeTo(1, 1e-3));
      expect(level(), closeTo(0.2 * panned, 0.003));
      click(310, 420); // 6.28319
      expect(jumps(trace(330, 600)), 0, reason: 'the cosine again');
      toggle(60, 420, false);
      loudness(blockAt(100));
      expect(loudness(), lessThan(1e-4));
      // Note 3: ~sinx of a sine 1, 3 and 6 radians wide.
      toggle(60, 880, true);
      expect(level(), closeTo(math.sin(1) * 0.2 * panned, 0.003));
      t = trace(330, 1060);
      expect(highest(t), closeTo(math.sin(1), 1e-3), reason: 'peaks at 0.84');
      expect(crossings(t), cycle);
      click(310, 880); // 3
      t = trace(330, 1060);
      expect(highest(t), closeTo(1, 1e-3));
      expect(crossings(t), cycle, reason: 'not folded yet');
      expect(share(330, 1060, 0.9), greaterThan(0.08), reason: 'flat tops');
      click(420, 880); // 6
      t = trace(330, 1060);
      expect(crossings(t), inInclusiveRange(12, 16), reason: 'folded over');
      expect(highest(t), closeTo(1, 1e-3));
      expect(lowest(t), closeTo(-1, 1e-3));
      expect(level(), closeTo(0.2 * panned, 0.003));
      click(200, 880); // 1
      expect(highest(trace(330, 1060)), closeTo(math.sin(1), 1e-3));
    });

    test('signal-inverse-trig: angles back, clamped outside -1 to 1; the '
        'angle of a point; a sine turned into a triangle', () {
      open('signal-inverse-trig');
      expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
      // Note 1: ~asin, ~acos and ~atan of -1, 0.5, 1 and 2.
      final ops = numbers([60, 150, 240], 340);
      for (final (x, v) in [
        (60.0, -1.0),
        (170.0, 0.5),
        (280.0, 1.0),
        (390.0, 2.0),
      ]) {
        final clamped = v.clamp(-1.0, 1.0);
        answers(x, 160, ops, [
          math.asin(clamped),
          math.acos(clamped),
          math.atan(v),
        ]);
      }
      // Note 2: the point (x, y), in radians and in degrees.
      final radians = at('~number', 60, 600);
      final degrees = at('~number', 200, 660);
      loudness(blockAt(150));
      expect([shown(radians), shown(degrees)], [0, 0], reason: 'origin');
      final ys = {60.0: 1.0, 170.0: 0.0, 280.0: -1.0};
      final xs = {200.0: 1.0, 310.0: 0.0, 420.0: -1.0};
      for (final (y, x) in [
        (60.0, 310.0),
        (60.0, 200.0),
        (60.0, 420.0),
        (170.0, 420.0),
        (280.0, 420.0),
        (280.0, 310.0),
        (170.0, 310.0),
      ]) {
        click(y, 420);
        click(x, 480);
        loudness(blockAt(150));
        final want = math.atan2(ys[y]!, xs[x]!);
        final why = '(${xs[x]}, ${ys[y]})';
        expect(shown(radians), closeTo(want, 1e-4), reason: why);
        expect(
          shown(degrees),
          closeTo(want * 180 / math.pi, 1e-3),
          reason: why,
        );
      }
      // Note 3: a triangle, a near sine, and flattened tips.
      toggle(60, 760, true);
      expect(level(), closeTo(0.2 * panned, 0.003));
      var t = trace(330, 940);
      expect(lowest(t), closeTo(-1, 0.01));
      expect(highest(t), closeTo(1, 0.01));
      // A sine spends 14 % of its time above 0.9, a triangle 5 %.
      expect(share(330, 940, 0.9), lessThan(0.1), reason: 'a triangle');
      click(200, 760); // 0.5
      t = trace(330, 940);
      expect(highest(t), closeTo(1 / 3, 1e-3), reason: 'asin 0.5 is pi/6');
      expect(level(), closeTo(0.2 * panned / 3, 0.002), reason: 'quieter');
      click(420, 760); // 2
      expect(share(330, 940, 0.9), greaterThan(0.3), reason: 'flat tips');
      expect(level(), closeTo(0.2 * panned, 0.003));
      click(310, 760); // 1
      expect(share(330, 940, 0.9), lessThan(0.1), reason: 'a triangle again');
    });

    test('signal-hyperbolic: six functions and their limits; a sine driven '
        'into ~tanh until it is nearly square', () {
      open('signal-hyperbolic');
      expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
      // Note 1: ~sinh, ~cosh, ~tanh, ~asinh, ~acosh and ~atanh of -2, 0.5, 1
      // and 3.
      double sinh(double v) => (math.exp(v) - math.exp(-v)) / 2;
      double cosh(double v) => (math.exp(v) + math.exp(-v)) / 2;
      double tanh(double v) => sinh(v) / cosh(v);
      double asinh(double v) => math.log(v + math.sqrt(v * v + 1));
      double acosh(double v) => v < 1 ? 0 : math.log(v + math.sqrt(v * v - 1));
      // Clamped just inside -1 to 1: 8.66 at the edge.
      double atanh(double v) =>
          v.abs() >= 1 ? 8.66434 * v.sign : 0.5 * math.log((1 + v) / (1 - v));
      final ops = numbers([60, 150, 240, 330, 420, 510], 340);
      for (final (x, v) in [
        (60.0, -2.0),
        (170.0, 0.5),
        (280.0, 1.0),
        (390.0, 3.0),
      ]) {
        answers(x, 160, ops, [
          sinh(v),
          cosh(v),
          tanh(v),
          asinh(v),
          acosh(v),
          atanh(v),
        ]);
      }
      // Note 2: driven 1, 3 and 10 times into ~tanh.
      toggle(60, 420, true);
      expect(level(), closeTo(tanh(1) * 0.2 * panned, 0.003));
      var t = trace(330, 540);
      expect(highest(t), closeTo(tanh(1), 1e-3), reason: 'peaks at 0.76');
      expect(lowest(t), closeTo(-tanh(1), 1e-3));
      click(310, 420); // 3
      t = trace(330, 540);
      expect(highest(t), closeTo(tanh(3), 1e-3), reason: 'held under 1');
      expect(level(), closeTo(tanh(3) * 0.2 * panned, 0.003));
      // Above 0.99: a sixth of the time at 3, two fifths at 10.
      expect(share(330, 540, 0.99), inInclusiveRange(0.1, 0.25));
      click(420, 420); // 10
      expect(share(330, 540, 0.99), greaterThan(0.35), reason: 'nearly square');
      expect(level(), closeTo(0.2 * panned, 0.003), reason: 'hardly louder');
      click(200, 420); // 1
      expect(highest(trace(330, 540)), closeTo(tanh(1), 1e-3));
      toggle(60, 420, false);
      loudness(blockAt(100));
      expect(loudness(), lessThan(1e-4));
    });

    test('signal-powers: roots, logarithms and powers of 2; an envelope '
        'curved by an exponent; a siren that climbs by octaves', () {
      open('signal-powers');
      expect(loudness(), lessThan(1e-4), reason: 'the toggles start off');
      // Note 1: ~sqrt, ~log, ~log 10 and ~pow 2 of -1, 0.5, 2 and 10.
      final ops = numbers([60, 150, 240, 330], 320);
      for (final (x, v) in [
        (60.0, -1.0),
        (170.0, 0.5),
        (280.0, 2.0),
        (390.0, 10.0),
      ]) {
        answers(x, 140, ops, [
          v < 0 ? 0 : math.sqrt(v),
          v <= 0 ? 0 : math.log(v),
          v <= 0 ? 0 : math.log(v) / math.ln10,
          math.pow(2, v).toDouble(),
        ]);
      }
      // Note 2: the fade's average level over its peak is the integral of
      // the ramp to the power of the exponent: 1 / (exponent + 1).
      toggle(60, 400, true);
      double fade() {
        loudness(blockAt(200));
        final p = peaks(blockAt(2000));
        final top = p.reduce(math.max);
        expect(top, closeTo(0.2 * panned, 0.003));
        return p.reduce((a, b) => a + b) / p.length / top;
      }

      expect(fade(), closeTo(1 / 2, 0.02), reason: 'straight');
      final envelope = gateway.readScope(inst, at('~scope', 330, 580))!;
      expect(envelope.first.reduce(math.min), closeTo(0, 0.01));
      expect(envelope.second.reduce(math.max), closeTo(1, 0.01));
      click(420, 400); // 3
      expect(fade(), closeTo(1 / 4, 0.02), reason: 'a pluck');
      click(200, 400); // 0.5
      expect(fade(), closeTo(2 / 3, 0.02), reason: 'held up');
      click(310, 400); // 1
      expect(fade(), closeTo(1 / 2, 0.02), reason: 'straight again');
      toggle(60, 400, false);
      loudness(blockAt(100));
      expect(loudness(), lessThan(1e-4));
      // Note 3: 220 Hz times 2 to the power of a ramp, every four seconds.
      final hz = at('~number', 330, 1180);
      List<double> sweep() => [
        for (var i = 0; i < 40; i++)
          (() {
            loudness(blockAt(100));
            return shown(hz);
          })(),
      ];
      toggle(60, 880, true);
      expect(level(), closeTo(0.2 * panned, 0.003));
      var s = sweep();
      expect(s.reduce(math.min), inInclusiveRange(219.9, 240));
      expect(s.reduce(math.max), inInclusiveRange(840, 880.1));
      expect(
        s.where((v) => v < 440).length,
        inInclusiveRange(17, 23),
        reason: 'the first octave takes half the sweep',
      );
      click(420, 880); // 3
      s = sweep();
      expect(s.reduce(math.max), inInclusiveRange(1680, 1760.1));
      expect(s.where((v) => v < 440).length, inInclusiveRange(10, 17));
      click(200, 880); // 1
      s = sweep();
      expect(s.reduce(math.max), inInclusiveRange(420, 440.1));
    });
  });

  test('every signal conversion type libYSE 3.2 added has a tutorial '
      '(#619)', () {
    for (final type in [
      '~mtof',
      '~ftom',
      '~dbtoa',
      '~atodb',
      '~mstosamps',
      '~sampstoms',
      '~cartopol',
      '~poltocar',
    ]) {
      expect(index.hasTutorial(type), isTrue, reason: type);
    }
  });

  // Played the way the app plays a tutorial, as the signal math group (#618)
  // does: mounted on master, one offline block at a time. The numbers are
  // read off the tutorials' signal number boxes and float boxes, the shapes
  // off their scopes, and the sound off the master meter.
  group('signal conversion tutorials (#619) work the way their notes say', () {
    late int inst;
    late PatcherGraphSnapshot graph;

    List<double> peaks(int blocks) => [
      for (var i = 0; i < blocks; i++)
        (() {
          System.instance
            ..renderOffline(1)
            ..update();
          return Channel.master.peakLinearPost();
        })(),
    ];
    double loudness([int blocks = 60]) => peaks(blocks).reduce(math.max);
    double level([int blocks = 100]) {
      loudness(100);
      return loudness(blocks);
    }

    int blockAt(double ms) => (ms * 48 / System.blockSize).floor();
    // A patch reaches each side of the master at √½ of its level.
    const panned = math.sqrt1_2;

    void open(String slug) {
      inst = gateway.createInstance();
      gateway.parseJson(inst, jsonEncode(load(slug).payload.dump));
      graph = gateway.enumerate(inst);
      gateway.mountAsSource(inst);
      waitUntil(() => gateway.isSourceReady(inst), step: () => loudness(1));
      expect(gateway.isSourceReady(inst), isTrue, reason: '$slug mounted');
      loudness(20);
    }

    tearDown(() {
      gateway.disposeInstance(inst);
      loudness(20);
    });

    int at(String type, double x, double y) => graph.objects
        .firstWhere(
          (o) => o.type == type && o.position == Offset(x, y),
          orElse: () => throw StateError('no $type at ($x, $y)'),
        )
        .handleId;
    void click(double x, double y) => gateway.sendBang(inst, at('.m', x, y), 0);
    void toggle(double x, double y, bool on) =>
        gateway.sendInt(inst, at('.t', x, y), 0, on ? 1 : 0);
    double shown(int id) => gateway.readSignalNumber(inst, id)!.value;
    double box(int id) => double.parse(gateway.guiValue(inst, id));
    List<int> numbers(List<double> xs, double y) => [
      for (final x in xs) at('~number', x, y),
    ];
    // Clicks the message box at ([x], [y]) and checks [boxes] against [want]
    // once the signal number boxes, which update every 100 ms, have caught
    // up.
    void answers(double x, double y, List<int> boxes, List<double> want) {
      click(x, y);
      loudness(blockAt(150));
      final got = [for (final b in boxes) shown(b)];
      for (var i = 0; i < want.length; i++) {
        final tolerance = math.max(1e-4, want[i].abs() * 1e-5);
        expect(got[i], closeTo(want[i], tolerance), reason: 'at $x: $got');
      }
    }

    // Equal temperament from [base] Hz at note [ref].
    double mtof(double note, [double base = 440, double ref = 69]) =>
        base * math.pow(2, (note - ref) / 12);
    double ftom(double hz) => 69 + 12 * math.log(hz / 440) / math.ln2;
    double atodb(double a) => 20 * math.log(a) / math.ln10;

    test('sig-mtof-ftom: notes to Hz and back, retuned by base and ref; a '
        'glide and a vibrato in semitones', () {
      open('sig-mtof-ftom');
      expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
      // Note 1: ~mtof, ~mtof 432, ~mtof 440 60, and ~ftom of the 432 one.
      final ops = numbers([60, 170, 280, 390], 360);
      for (final (x, note) in [
        (60.0, 60.0),
        (170.0, 69.0),
        (280.0, 69.5),
        (390.0, 81.0),
      ]) {
        answers(x, 180, ops, [
          mtof(note),
          mtof(note, 432),
          mtof(note, 440, 60),
          ftom(mtof(note, 432)),
        ]);
      }
      expect(ftom(432), closeTo(68.68, 0.005), reason: 'a third flat');
      // Note 2: ~line 69 through ~mtof into a ~cycle.
      final hz = at('~number', 330, 800);
      final heard = at('~number', 200, 860);
      toggle(60, 440, true);
      expect(level(), closeTo(0.2 * panned, 0.003));
      expect(shown(hz), closeTo(440, 1e-3));
      expect(shown(heard), closeTo(69, 1e-4));
      // An octave down in 500 ms: even in notes, fastest in Hz at first.
      click(200, 440); // 57 500
      final notes = <double>[];
      final freqs = <double>[];
      for (var i = 0; i < 5; i++) {
        loudness(blockAt(100));
        notes.add(shown(heard));
        freqs.add(shown(hz));
      }
      for (var i = 1; i < 4; i++) {
        expect(notes[i - 1] - notes[i], closeTo(2.4, 0.05), reason: '$notes');
        expect(
          freqs[i - 1] - freqs[i],
          greaterThan(freqs[i] - freqs[i + 1]),
          reason: 'Hz fall fastest at first: $freqs',
        );
      }
      loudness(blockAt(300));
      expect(shown(hz), closeTo(220, 1e-3));
      expect(shown(heard), closeTo(57, 1e-3));
      click(420, 440); // 81 2000
      loudness(blockAt(2300));
      expect(shown(hz), closeTo(880, 1e-3));
      click(310, 440); // 69 500
      loudness(blockAt(700));
      expect(shown(hz), closeTo(440, 1e-3));
      // A vibrato of 2 semitones either way, 6 Hz, read by number boxes
      // that update every 100 ms, 0.6 of a cycle: five phases a fifth of a
      // cycle apart, one on the top and none nearer the bottom than a tenth
      // of a cycle, 2 * cos(0.2 pi) = 1.62 semitones down.
      click(420, 500); // 2
      final wobble = <double>[];
      for (var i = 0; i < 30; i++) {
        loudness(blockAt(100));
        final note = shown(heard);
        expect(shown(hz), closeTo(mtof(note), 0.01), reason: 'at $note');
        wobble.add(note);
      }
      expect(wobble.reduce(math.max), closeTo(71, 0.02));
      expect(wobble.reduce(math.min), inInclusiveRange(66.99, 67.4));
      expect(level(), closeTo(0.2 * panned, 0.003));
      click(200, 500); // 0
      loudness(blockAt(300));
      expect(shown(hz), closeTo(440, 1e-3), reason: 'the vibrato stops');
      // base 415: a semitone down; ~ftom still counts from 440.
      click(200, 680);
      loudness(blockAt(150));
      expect(shown(hz), closeTo(415, 1e-3));
      expect(shown(heard), closeTo(ftom(415), 1e-3));
      expect(shown(heard), closeTo(68, 0.02));
      click(310, 680); // base 440
      loudness(blockAt(150));
      expect(shown(hz), closeTo(440, 1e-3));
      toggle(60, 440, false);
      loudness(blockAt(100));
      expect(loudness(), lessThan(1e-4));
    });

    test('sig-dbtoa-atodb: decibels from full scale, against the control '
        'objects; a fade in dB and a fade in amplitude', () {
      open('sig-dbtoa-atodb');
      expect(loudness(), lessThan(1e-4), reason: 'the toggles start off');
      // Note 1: ~dbtoa, ~atodb of that, and .+ 100 into .dbtoa.
      final ops = numbers([60, 200], 360);
      final control = at('.f', 330, 360);
      for (final (x, db) in [
        (60.0, 0.0),
        (170.0, -6.0),
        (280.0, -20.0),
        (390.0, -60.0),
      ]) {
        final amp = math.pow(10, db / 20).toDouble();
        answers(x, 180, ops, [amp, db]);
        expect(box(control), closeTo(amp, 1e-5), reason: '.dbtoa of $db+100');
      }
      // Note 2: -60 to 0 dB over four seconds, read back as RMS in dB.
      final fadeDb = at('~number', 330, 500);
      final rms = at('~number', 200, 800);
      toggle(60, 440, true);
      expect(level(), closeTo(0.001 * 0.2 * panned, 1e-5), reason: '-60 dB');
      click(200, 440); // -60 0 0 4000
      for (var second = 1; second <= 4; second++) {
        final p = peaks(blockAt(1000));
        final want = -60 + 15.0 * second;
        expect(shown(fadeDb), closeTo(want, 1.6), reason: '15 dB a second');
        // ~average 4800 rms looks back 0.1 s: 1.5 dB in this fade.
        expect(
          shown(rms),
          inInclusiveRange(shown(fadeDb) - 3.01 - 1.6, shown(fadeDb) - 3.01),
          reason: 'a sine is 3 dB under its peak',
        );
        expect(
          p.last,
          closeTo(math.pow(10, want / 20) * 0.2 * panned, 0.003),
          reason: 'at $second s',
        );
      }
      loudness(blockAt(300));
      expect(shown(fadeDb), closeTo(0, 1e-4));
      expect(shown(rms), closeTo(-3.01, 0.05));
      expect(level(), closeTo(0.2 * panned, 0.003));
      click(330, 440); // 0 0 -60 4000
      loudness(blockAt(4300));
      expect(shown(fadeDb), closeTo(-60, 1e-4));
      toggle(60, 440, false);
      loudness(blockAt(100));
      expect(loudness(), lessThan(1e-4));
      // Note 3: 0 to 1 in amplitude over four seconds, read in dB.
      final linDb = at('~number', 200, 1040);
      toggle(60, 860, true);
      expect(level(), lessThan(1e-4), reason: 'it starts at 0');
      click(200, 860); // 0 0 1 4000
      final read = <double>[];
      for (var i = 0; i < 4; i++) {
        loudness(blockAt(1000));
        read.add(shown(linDb));
      }
      expect(read[0], closeTo(atodb(0.25), 0.8), reason: '-12 dB at 1 s');
      expect(read[1], closeTo(atodb(0.5), 0.6), reason: '-6 dB halfway');
      expect(read[3], closeTo(0, 0.3));
      expect(read[3] - read[1], lessThan(6.5), reason: 'the last two seconds');
      expect(level(), closeTo(0.2 * panned, 0.003));
      click(330, 860); // 1 0 0 4000
      loudness(blockAt(4300));
      expect(loudness(), lessThan(1e-4));
    });

    test('mstosamps-sampstoms: at once on the right outlet, as a signal on '
        'the left; lists; a delay in samples swept in ms', () {
      open('mstosamps-sampstoms');
      expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
      // Note 1: the .f has the samples before a block is rendered.
      final msSignal = at('~number', 60, 300);
      final msNow = at('.f', 200, 300);
      for (final (x, ms) in [
        (60.0, 1.0),
        (170.0, 10.0),
        (280.0, 20.0),
        (390.0, 1000.0),
      ]) {
        click(x, 180);
        expect(box(msNow), closeTo(ms * 48, 1e-3), reason: 'at once');
        loudness(blockAt(150));
        expect(shown(msSignal), closeTo(ms * 48, 1e-3));
      }
      // Note 2: samples to ms.
      final sampsSignal = at('~number', 60, 500);
      final sampsNow = at('.f', 200, 500);
      for (final (x, samples) in [
        (60.0, 48.0),
        (170.0, 441.0),
        (280.0, 512.0),
        (390.0, 48000.0),
      ]) {
        click(x, 380);
        expect(box(sampsNow), closeTo(samples / 48, 1e-4), reason: 'at once');
        loudness(blockAt(150));
        expect(shown(sampsSignal), closeTo(samples / 48, 1e-4));
      }
      // Note 3: lists, into the message boxes below.
      List<double> listIn(int id) => [
        for (final w in gateway.guiValue(inst, id).split(' ')) double.parse(w),
      ];
      click(60, 580);
      click(200, 580);
      expect(listIn(at('.m', 60, 700)), [480, 960, 2400]);
      final ms = listIn(at('.m', 200, 700));
      for (final (i, samples) in [64, 128, 256, 512].indexed) {
        expect(ms[i], closeTo(samples / 48, 1e-4), reason: '$ms');
      }
      // Note 4: 1 to 5 ms, 48 to 240 samples, into ~delay.
      final delay = at('~number', 330, 980);
      toggle(60, 800, true);
      final seen = <double>[];
      final heard = <double>[];
      for (var i = 0; i < 40; i++) {
        heard.addAll(peaks(blockAt(100)));
        seen.add(shown(delay));
      }
      expect(seen.reduce(math.min), closeTo(48, 2));
      expect(seen.reduce(math.max), closeTo(240, 2));
      // A sawtooth plus itself late: up to twice the level of one.
      expect(heard.reduce(math.max), inInclusiveRange(0.15 * panned, 0.2));
      toggle(60, 800, false);
      loudness(blockAt(100));
      expect(loudness(), lessThan(1e-4));
    });

    test('sig-cartopol-poltocar: points to polar and back; a spectrum with '
        'its phases kept, zeroed and turned around', () {
      open('sig-cartopol-poltocar');
      expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
      // Note 1: x on the upper row, y on the lower.
      final ops = [
        ...numbers([60, 200], 360),
        ...numbers([60, 200], 480),
      ];
      for (final (x, y, px, py) in [
        (60.0, 180.0, 1.0, 0.0),
        (60.0, 240.0, 1.0, 1.0),
        (280.0, 180.0, -1.0, 1.0),
        (280.0, 240.0, -1.0, -1.0),
        (170.0, 240.0, -1.0, 0.0),
      ]) {
        answers(x, y, ops, [
          math.sqrt(px * px + py * py),
          math.atan2(py, px),
          px,
          py,
        ]);
      }
      // Note 2: ~fft, ~cartopol, ~poltocar, ~ifft.
      final scope = at('~scope', 330, 860);
      PatchScopeTrace trace() {
        loudness(blockAt(100));
        final t = gateway.readScope(inst, scope)!;
        expect(t.isEmpty, isFalse, reason: 'the scope drew');
        return t;
      }

      // How many neighbouring points rise, out of all of them: a rising
      // sawtooth's ramps make nearly all of them rise.
      double rising(PatchScopeTrace t) {
        var n = 0;
        for (var i = 1; i < t.points; i++) {
          if (t.second[i] > t.second[i - 1]) n++;
        }
        return n / (t.points - 1);
      }

      toggle(60, 560, true);
      expect(level(), closeTo(0.99 * 0.1 * panned, 0.003), reason: 'a saw');
      var t = trace();
      expect(t.second.reduce(math.max), closeTo(1, 0.02));
      expect(t.first.reduce(math.min), closeTo(-1, 0.02));
      expect(rising(t), greaterThan(0.9), reason: 'the sawtooth rises');
      click(310, 560); // 0
      t = trace();
      expect(t.second.reduce(math.max), inInclusiveRange(2.8, 3.5));
      expect(t.first.reduce(math.min), closeTo(-0.44, 0.05));
      expect(level(), closeTo(3.16 * 0.1 * panned, 0.02), reason: 'peaks');
      click(420, 560); // -1
      t = trace();
      expect(rising(t), lessThan(0.1), reason: 'the sawtooth falls');
      expect(t.second.reduce(math.max), closeTo(1, 0.02));
      expect(level(), closeTo(0.99 * 0.1 * panned, 0.003));
      click(200, 560); // 1
      expect(rising(trace()), greaterThan(0.9), reason: 'rising again');
      toggle(60, 560, false);
      loudness(blockAt(100));
      expect(loudness(), lessThan(1e-4));
    });
  });

  test('every signal bit and lo-fi type libYSE 3.2 added has a tutorial '
      '(#620)', () {
    for (final type in [
      '~bitand',
      '~bitor',
      '~bitxor',
      '~bitnot',
      '~bitshift',
      '~bitsafe',
      '~degrade',
      '~downsamp',
      '~overdrive',
    ]) {
      expect(index.hasTutorial(type), isTrue, reason: type);
    }
  });

  // Played the way the app plays a tutorial, as the signal conversions group
  // (#619) does: mounted on master, one offline block at a time. The numbers
  // are read off the tutorials' signal number boxes, the shapes off their
  // scopes, and the sound off the master meter.
  group('signal bit and lo-fi tutorials (#620) work the way their notes '
      'say', () {
    late int inst;
    late PatcherGraphSnapshot graph;

    List<double> peaks(int blocks) => [
      for (var i = 0; i < blocks; i++)
        (() {
          System.instance
            ..renderOffline(1)
            ..update();
          return Channel.master.peakLinearPost();
        })(),
    ];
    double loudness([int blocks = 60]) => peaks(blocks).reduce(math.max);
    double level([int blocks = 100]) {
      loudness(100);
      return loudness(blocks);
    }

    int blockAt(double ms) => (ms * 48 / System.blockSize).floor();
    // A patch reaches each side of the master at √½ of its level.
    const panned = math.sqrt1_2;

    void open(String slug) {
      inst = gateway.createInstance();
      gateway.parseJson(inst, jsonEncode(load(slug).payload.dump));
      graph = gateway.enumerate(inst);
      gateway.mountAsSource(inst);
      waitUntil(() => gateway.isSourceReady(inst), step: () => loudness(1));
      expect(gateway.isSourceReady(inst), isTrue, reason: '$slug mounted');
      loudness(20);
    }

    tearDown(() {
      gateway.disposeInstance(inst);
      loudness(20);
    });

    int at(String type, double x, double y) => graph.objects
        .firstWhere(
          (o) => o.type == type && o.position == Offset(x, y),
          orElse: () => throw StateError('no $type at ($x, $y)'),
        )
        .handleId;
    void click(double x, double y) => gateway.sendBang(inst, at('.m', x, y), 0);
    void toggle(double x, double y, bool on) =>
        gateway.sendInt(inst, at('.t', x, y), 0, on ? 1 : 0);
    double shown(int id) => gateway.readSignalNumber(inst, id)!.value;
    List<int> numbers(List<double> xs, double y) => [
      for (final x in xs) at('~number', x, y),
    ];
    // Clicks the message box at ([x], [y]) and checks [boxes] against [want]
    // once the signal number boxes, which update every 100 ms, have caught
    // up.
    void answers(double x, double y, List<int> boxes, List<double> want) {
      click(x, y);
      loudness(blockAt(150));
      final got = [for (final b in boxes) shown(b)];
      for (var i = 0; i < want.length; i++) {
        final tolerance = math.max(1e-4, want[i].abs() * 1e-5);
        expect(got[i], closeTo(want[i], tolerance), reason: 'at $x: $got');
      }
    }

    // A fresh trace off the scope at ([x], [y]).
    PatchScopeTrace trace(double x, double y) {
      loudness(blockAt(100));
      final t = gateway.readScope(inst, at('~scope', x, y))!;
      expect(t.isEmpty, isFalse, reason: 'the scope drew');
      return t;
    }

    // The levels a trace sits at.
    Set<double> levels(PatchScopeTrace t) => {...t.first, ...t.second};
    // The share of a trace's points whose top is above [threshold].
    double above(PatchScopeTrace t, double threshold) =>
        t.second.where((v) => v > threshold).length / t.points;
    // [above] averaged over ten traces: one `~scope 2 256` trace is 2.3
    // cycles of a 220 Hz sine, so a single one depends on where it starts.
    double flatTops(double x, double y) =>
        [for (var i = 0; i < 10; i++) above(trace(x, y), 0.9)]
            .reduce((a, b) => a + b) /
        10;
    // How many points in a row, on average, a trace holds one value: a
    // `~scope 2 256` point is two samples.
    double held(PatchScopeTrace t) {
      var changes = 0;
      for (var i = 1; i < t.points; i++) {
        if (t.second[i] != t.second[i - 1]) changes++;
      }
      return (t.points - 1) / math.max(1, changes);
    }

    // [t]'s levels are all whole multiples of [step], at most [count] of
    // them.
    void steps(PatchScopeTrace t, double step, int count) {
      final l = levels(t);
      expect(l.length, lessThanOrEqualTo(count), reason: '$l');
      for (final v in l) {
        expect(
          (v / step - (v / step).round()).abs(),
          lessThan(1e-3),
          reason: '$v is not a step of $step',
        );
      }
    }

    test('degrade-downsamp: fewer bits, a lower rate, a held period, and a '
        'sweep', () {
      open('degrade-downsamp');
      expect(loudness(), lessThan(1e-4), reason: 'the toggles start off');
      // Note 1: ~degrade 1 24 on a 440 Hz sine.
      toggle(60, 180, true);
      expect(level(), closeTo(0.2 * panned, 0.003));
      var t = trace(330, 300);
      expect(levels(t).length, greaterThan(200), reason: 'a smooth sine');
      expect(held(t), lessThan(1.1));
      click(280, 240); // 8 bits
      steps(trace(330, 300), 1 / 128, 257);
      click(390, 240); // 4 bits
      t = trace(330, 300);
      steps(t, 1 / 8, 17);
      expect(levels(t).length, greaterThan(14), reason: 'stairs');
      click(500, 240); // 2 bits
      t = trace(330, 300);
      expect(levels(t), {-1.0, -0.5, 0.0, 0.5}, reason: 'rounded down');
      expect(level(), closeTo(0.2 * panned, 0.003), reason: 'the -1 is kept');
      click(170, 240); // 24 bits
      click(280, 180); // 0.25: every fourth sample, two points
      expect(held(trace(330, 300)), closeTo(2, 0.05));
      click(390, 180); // 0.1: every tenth
      expect(held(trace(330, 300)), closeTo(5, 0.2));
      click(500, 180); // 0.03: one in 33
      t = trace(330, 300);
      expect(held(t), closeTo(100 / 6, 1));
      expect(level(), closeTo(0.2 * panned, 0.01));
      click(170, 180); // 1
      expect(levels(trace(330, 300)).length, greaterThan(200));
      toggle(60, 180, false);
      loudness(blockAt(100));
      expect(loudness(), lessThan(1e-4));
      // Note 2: ~downsamp on the same sine.
      toggle(60, 560, true);
      expect(level(), closeTo(0.2 * panned, 0.003));
      expect(held(trace(330, 740)), lessThan(1.1));
      for (final (x, period) in [(280.0, 4.0), (390.0, 16.0), (500.0, 50.0)]) {
        click(x, 560);
        expect(
          held(trace(330, 740)),
          closeTo(period / 2, period * 0.05),
          reason: 'period $period',
        );
      }
      expect(level(), closeTo(0.2 * panned, 0.01));
      // ~downsamp 4 holds the way ~degrade 0.25 does.
      click(280, 560);
      click(280, 180);
      toggle(60, 180, true);
      final degraded = trace(330, 300);
      final downsampled = gateway.readScope(inst, at('~scope', 330, 740))!;
      expect(held(degraded), closeTo(held(downsampled), 0.05));
      toggle(60, 180, false);
      click(170, 180);
      // 1 0 50 4000: the period climbs over four seconds.
      final period = at('~number', 330, 680);
      click(200, 620);
      final seen = <double>[];
      for (var i = 0; i < 4; i++) {
        loudness(blockAt(1000));
        seen.add(shown(period));
      }
      for (var i = 0; i < 3; i++) {
        expect(seen[i], closeTo(1 + 49 * (i + 1) / 4, 1.5), reason: '$seen');
      }
      loudness(blockAt(300));
      expect(shown(period), closeTo(50, 1e-3));
      toggle(60, 560, false);
      loudness(blockAt(100));
      expect(loudness(), lessThan(1e-4));
    });

    test('overdrive: the curve, tops that flatten as the drive rises, thin '
        'points below 1, and a sweep', () {
      open('overdrive');
      expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
      // Note 1: drives 1, 2, 4 and 10.
      double drive(double a, double d) =>
          a.sign * (a.abs() >= 1 ? 1 : 1 - math.pow(1 - a.abs(), d));
      final ops = numbers([60, 190, 320, 450], 360);
      for (final (x, input) in [
        (60.0, 0.1),
        (170.0, 0.5),
        (280.0, -0.5),
        (390.0, 2.0),
      ]) {
        answers(x, 180, ops, [
          for (final d in [1.0, 2.0, 4.0, 10.0]) drive(input, d),
        ]);
      }
      expect(drive(0.5, 4), closeTo(0.94, 0.005));
      expect(drive(0.1, 10), closeTo(0.65, 0.005));
      // Note 2: a 220 Hz sine, its rms and its scope.
      final rms = at('~number', 200, 740);
      final driven = at('~number', 330, 560);
      toggle(60, 440, true);
      expect(level(), closeTo(0.2 * panned, 0.003));
      loudness(blockAt(150));
      expect(shown(rms), closeTo(0.71, 0.005));
      // The share of a sine's time above 0.9 after ~overdrive: the input
      // is above 1 - 0.1 ^ (1 / drive) that long.
      double share(double d) =>
          0.5 - math.asin(1 - math.pow(0.1, 1 / d)) / math.pi;
      expect(flatTops(330, 620), closeTo(share(1), 0.03));
      for (final (x, y, d, want) in [
        (280.0, 440.0, 2.0, 0.82),
        (390.0, 440.0, 4.0, 0.90),
        (500.0, 440.0, 10.0, 0.96),
      ]) {
        click(x, y);
        expect(level(), closeTo(0.2 * panned, 0.003), reason: 'peak at 1');
        expect(shown(driven), closeTo(d, 1e-4));
        expect(shown(rms), closeTo(want, 0.005), reason: 'drive $d');
        expect(flatTops(330, 620), closeTo(share(d), 0.03), reason: 'flat');
      }
      expect(share(10), greaterThan(3 * share(1)), reason: 'nearly square');
      click(170, 500); // 0.5
      loudness(blockAt(250));
      expect(shown(rms), closeTo(0.56, 0.005));
      expect(flatTops(330, 620), closeTo(share(0.5), 0.03), reason: 'points');
      // 1 0 10 4000: from clean into distortion.
      click(280, 500);
      final swept = <double>[];
      final heard = <double>[];
      for (var i = 0; i < 4; i++) {
        loudness(blockAt(1000));
        swept.add(shown(driven));
        heard.add(shown(rms));
      }
      for (var i = 0; i < 3; i++) {
        expect(swept[i], closeTo(1 + 9 * (i + 1) / 4, 0.4), reason: '$swept');
        expect(heard[i + 1], greaterThan(heard[i]), reason: '$heard');
      }
      loudness(blockAt(300));
      expect(shown(driven), closeTo(10, 1e-4));
      click(410, 500); // 10 0 1 4000
      loudness(blockAt(4300));
      expect(shown(driven), closeTo(1, 1e-4));
      expect(shown(rms), closeTo(0.71, 0.005));
      toggle(60, 440, false);
      loudness(blockAt(100));
      expect(loudness(), lessThan(1e-4));
    });

    test('signal-bitwise: whole numbers in mode 1, the float bits in mode 0, '
        'masks as a bitcrusher, and glitches', () {
      open('signal-bitwise');
      expect(loudness(), lessThan(1e-4), reason: 'the toggles start off');
      // Note 1: and, or, xor and not with 10 in mode 1, and not in mode 0.
      final ops = numbers([60, 170, 280, 390, 500], 360);
      answers(60, 180, ops, [8, 14, 6, -13, -0.375]);
      answers(170, 180, ops, [8, 14, 6, -13, -0.353125]);
      answers(280, 180, ops, [0, 15, 15, -6, -0.875]);
      answers(390, 180, ops, [0, 10, 10, -1, 0]);
      // Note 2: ~bitand masks on a 220 Hz sine.
      toggle(60, 440, true);
      expect(level(), closeTo(0.2 * panned, 0.003), reason: 'mask -1');
      expect(levels(trace(330, 500)).length, greaterThan(300));
      // Each mask leaves [bits] mantissa bits: 2 ^ bits steps an octave.
      for (final (x, bits) in [(280.0, 7), (390.0, 3), (500.0, 0)]) {
        click(x, 440);
        final t = trace(330, 500);
        for (final v in levels(t)) {
          if (v == 0) continue;
          final octave = math.pow(2, (math.log(v.abs()) / math.ln2).floor());
          final step = octave / math.pow(2, bits);
          expect(
            (v.abs() / step - (v.abs() / step).round()).abs(),
            lessThan(1e-3),
            reason: '$v with $bits bits',
          );
        }
        expect(level(), closeTo(0.2 * panned, 0.003), reason: 'mask at $x');
      }
      final powers = levels(trace(330, 500));
      expect(powers.length, lessThan(20), reason: '$powers');
      expect(powers, containsAll([0.5, 0.25, 0.125, -0.5, -0.25]));
      click(170, 440); // -1
      toggle(60, 440, false);
      loudness(blockAt(100));
      expect(loudness(), lessThan(1e-4));
      // Note 3: ~bitxor and ~bitor on a sine at half strength.
      toggle(60, 820, true);
      expect(level(), closeTo(0.5 * 0.2 * panned, 0.003), reason: 'mask 0');
      final clean = trace(330, 1000);
      expect(clean.second.reduce(math.max), closeTo(0.5, 0.01));
      // A sine at 0.5 moves less than 0.03 from one point to the next.
      int jumps(PatchScopeTrace t) => [
        for (var i = 1; i < t.points; i++)
          if ((t.second[i] - t.second[i - 1]).abs() > 0.1) i,
      ].length;
      expect(jumps(clean), 0);
      click(280, 820); // 4194304
      var x = trace(330, 1000);
      var o = trace(330, 1120);
      expect(jumps(x), greaterThan(10), reason: 'xor breaks the wave');
      expect(jumps(o), greaterThan(10), reason: 'or breaks the wave');
      // ~bitor lifts every sample into the top half of its octave.
      for (final v in o.second.where((v) => v.abs() > 1e-3)) {
        final octave = math.pow(2, (math.log(v.abs()) / math.ln2).floor());
        expect(v.abs() / octave, greaterThanOrEqualTo(1.5), reason: '$v');
      }
      click(500, 820); // 8388607
      x = trace(330, 1000);
      o = trace(330, 1120);
      expect(x.second.reduce(math.max), lessThan(1), reason: 'under 1');
      final lifted = levels(o);
      expect(lifted.length, lessThan(20), reason: 'stairs: $lifted');
      for (final v in lifted.where((v) => v.abs() > 1e-3)) {
        final next = math.pow(2, (math.log(v.abs()) / math.ln2).ceil());
        expect(v.abs(), closeTo(next, next * 1e-5), reason: 'just under $next');
      }
      expect(level(), lessThan(0.2 * panned), reason: 'xor stays under 1');
      toggle(60, 880, true);
      // Each stays under 1, so the two together under 2.
      expect(level(), lessThan(2 * 0.2 * panned), reason: 'both together');
      click(170, 820); // 0
      expect(level(), closeTo(0.2 * panned, 0.003), reason: 'two clean sines');
      toggle(60, 820, false);
      toggle(60, 880, false);
      loudness(blockAt(100));
      expect(loudness(), lessThan(1e-4));
    });

    test('bitshift: doubled and halved in mode 1, the float bits in mode 0, '
        'and a bitcrusher of two shifts', () {
      open('bitshift');
      expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
      // Note 1: shift 1 and -2 in mode 1, shift 1 and -1 in mode 0.
      final ops = numbers([60, 190, 320, 450], 360);
      answers(60, 180, ops, [24, 3, -1.880791e-37, 2.7105054e-19]);
      answers(170, 180, ops, [10, 1, -3.526483e-38, 1.7618285e-19]);
      click(280, 180); // -5
      loudness(blockAt(150));
      expect(shown(ops[0]), -10);
      expect(shown(ops[1]), -2, reason: 'rounded down');
      answers(390, 180, ops, [0, 0, 4.2535296e37, 5.421011e-20]);
      // Note 2: ~selector between the sine, 8 bits and 4 bits.
      toggle(60, 440, true);
      expect(level(), closeTo(0.2 * panned, 0.003));
      expect(levels(trace(330, 760)).length, greaterThan(200), reason: 'clean');
      click(310, 440); // 2: 8 bits
      var t = trace(330, 760);
      steps(t, 1 / 128, 257);
      expect(levels(t).length, greaterThan(100));
      expect(level(), closeTo(0.2 * panned, 0.003));
      click(420, 440); // 3: 4 bits
      t = trace(330, 760);
      steps(t, 1 / 8, 16);
      expect(levels(t).length, 16, reason: '-1 to 0.875');
      expect(level(), closeTo(0.2 * panned, 0.003));
      click(200, 440); // 1
      expect(levels(trace(330, 760)).length, greaterThan(200));
      toggle(60, 440, false);
      loudness(blockAt(100));
      expect(loudness(), lessThan(1e-4));
    });

    test('bitsafe: infinity and NaN told apart from 0 and turned into 0, '
        'and kept off the output', () {
      open('bitsafe');
      expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
      // Note 1: x squared, its infinity test, ~bitsafe and its test; below,
      // times 0, its NaN test, and ~bitsafe's.
      final squared = at('~number', 60, 360);
      final row = [
        at('~number', 170, 420),
        at('~number', 330, 420),
        at('~number', 450, 480),
        at('~number', 170, 600),
        at('~number', 330, 660),
      ];
      answers(60, 180, [squared, ...row], [0.25, 0, 0.25, 0, 0, 0]);
      answers(170, 180, [squared, ...row], [1e38, 0, 1e38, 0, 0, 0]);
      answers(280, 180, [squared, ...row], [0, 1, 0, 0, 1, 0]);
      // Note 2: infinity on a tone.
      final infinite = at('~number', 200, 980);
      toggle(60, 740, true);
      expect(level(), closeTo(0.2 * panned, 0.003));
      click(200, 740); // 1e20
      final p = peaks(blockAt(300));
      expect(p.every((v) => v == 0), isTrue, reason: 'silence, no infinity');
      expect(shown(infinite), 1);
      click(310, 740); // 0
      expect(level(), closeTo(0.2 * panned, 0.003), reason: 'the tone again');
      expect(shown(infinite), 0);
      toggle(60, 740, false);
      loudness(blockAt(100));
      expect(loudness(), lessThan(1e-4));
    });
  });

  test('every spectral type that works inside a ~pfft has a tutorial '
      '(#609)', () {
    for (final type in [
      '~pfft',
      '~fftin',
      '~fftout',
      '~fftinfo',
      '~gizmo',
      '~fbinshift',
      '~framedelta',
      '~frameaccum',
    ]) {
      expect(index.hasTutorial(type), isTrue, reason: type);
    }
  });

  test('a ~pfft tutorial opens the way the app opens it with its contents '
      'inside the box, its pins its arguments (#609)', () {
    for (final (slug, names) in [
      ('pfft', ['fx']),
      ('gizmo-fbinshift', ['gizmo', 'shift']),
      ('framedelta-frameaccum', ['pv']),
    ]) {
      final session = PatchTutorialSession.open(
        gateway,
        tutorial: load(slug),
        slug: slug,
      );
      final editor = session.editor;
      final boxes = editor.graph.nodes.where((n) => n.type == '~pfft').toList();
      expect(
        boxes.map((b) => editor.subpatchNameOf(b.id)).toSet(),
        names.toSet(),
        reason: slug,
      );
      for (final box in boxes) {
        expect(editor.isContainer(box.id), isTrue);
        expect(editor.containerOf(box.id), isNull, reason: 'at the top');
        final inside = editor.nodesIn(box.id).map((n) => n.type).toSet();
        expect(inside, containsAll(['~fftin', '~fftout', '.text']));
        expect(box.inputs, hasLength(1), reason: '$slug: one signal inlet');
        expect(box.outputs, hasLength(1), reason: '$slug: one outlet');
      }
      // The notes inside are for the box's window: the top level holds the
      // title note and notes 1 to 4.
      expect(
        editor.graph.nodes.where(
          (n) => n.type == '.text' && editor.containerOf(n.id) == null,
        ),
        hasLength(5),
        reason: slug,
      );
      session.dispose();
    }
  });

  // The frame processors of #584 inside a ~pfft (#652): each tutorial adds
  // ~pfft boxes to the patch it had, with their contents and one note each
  // inside, and a note about them at the top level.
  test('the frame processor tutorials open with their ~pfft boxes, contents '
      'inside, the way the app opens them (#652)', () {
    for (final (slug, boxes, notes) in [
      (
        'frameaverage-framesmooth',
        {
          'smooth': {
            '~fftin',
            '~cartopol',
            '~frameaverage',
            '~poltocar',
            '~fftout',
            '.text',
          },
          'envelope': {
            '~fftin',
            '~cartopol',
            '~framesmooth',
            '~poltocar',
            '~fftout',
            '.text',
          },
        },
        5,
      ),
      (
        'frame-framesnap',
        {
          'draw': {'.r', '~frame', '~fftout', '.text'},
          'freeze': {
            '~fftin',
            '.r',
            '~framesnap',
            '~frame',
            '~fftout',
            '.text',
          },
        },
        7,
      ),
    ]) {
      final session = PatchTutorialSession.open(
        gateway,
        tutorial: load(slug),
        slug: slug,
      );
      final editor = session.editor;
      final pffts = {
        for (final n in editor.graph.nodes.where((n) => n.type == '~pfft'))
          editor.subpatchNameOf(n.id): n,
      };
      expect(pffts.keys.toSet(), boxes.keys.toSet(), reason: slug);
      for (final MapEntry(key: name, value: box) in pffts.entries) {
        expect(editor.isContainer(box.id), isTrue);
        expect(editor.containerOf(box.id), isNull, reason: 'at the top');
        expect(
          editor.nodesIn(box.id).map((n) => n.type).toSet(),
          boxes[name],
          reason: '$slug: inside $name',
        );
        expect(
          editor.nodesIn(box.id).where((n) => n.type == '.text'),
          hasLength(1),
          reason: '$slug: one note inside $name',
        );
        expect(box.inputs, hasLength(1), reason: '$slug: one signal inlet');
        expect(box.outputs, hasLength(1), reason: '$slug: one outlet');
      }
      expect(
        editor.graph.nodes.where(
          (n) => n.type == '.text' && editor.containerOf(n.id) == null,
        ),
        hasLength(notes),
        reason: '$slug: the title note and the numbered notes',
      );
      session.dispose();
    }
  });

  // Played the way the app plays a tutorial, as the spectral group (#584)
  // does: mounted on master, one offline block at a time. Each tutorial draws
  // what comes out of its ~pfft on a ~spectroscope of 4096 points, 11.7 Hz a
  // bin at 48000 Hz: the harmonics are read off it, the sound off the master
  // meter. Messages cross into a ~pfft through s and r.
  group('spectral tutorials inside a ~pfft (#609) sound the way their notes '
      'say', () {
    late int inst;
    late PatcherGraphSnapshot graph;

    List<double> peaks(int blocks) => [
      for (var i = 0; i < blocks; i++)
        (() {
          System.instance
            ..renderOffline(1)
            ..update();
          return Channel.master.peakLinearPost();
        })(),
    ];
    double loudness([int blocks = 60]) => peaks(blocks).reduce(math.max);
    double level([int blocks = 100]) {
      loudness(100);
      return loudness(blocks);
    }

    int blockAt(double ms) => (ms * 48 / System.blockSize).floor();
    // A patch reaches each side of the master at √½ of its level.
    const panned = math.sqrt1_2;

    void open(String slug) {
      inst = gateway.createInstance();
      gateway.parseJson(inst, jsonEncode(load(slug).payload.dump));
      graph = gateway.enumerate(inst);
      gateway.mountAsSource(inst);
      waitUntil(() => gateway.isSourceReady(inst), step: () => loudness(1));
      expect(gateway.isSourceReady(inst), isTrue, reason: '$slug mounted');
      loudness(20);
    }

    tearDown(() {
      gateway.disposeInstance(inst);
      loudness(20);
    });

    int at(String type, double x, double y) => graph.objects
        .firstWhere(
          (o) => o.type == type && o.position == Offset(x, y),
          orElse: () => throw StateError('no $type at ($x, $y)'),
        )
        .handleId;
    void click(double x, double y) => gateway.sendBang(inst, at('.m', x, y), 0);
    void toggle(double x, double y, bool on) =>
        gateway.sendInt(inst, at('.t', x, y), 0, on ? 1 : 0);

    // The newest frame of [scope] after 300 ms: long enough for its 4096
    // sample window to hold only what plays now.
    PatchSpectrumFrame spectrum(int scope) {
      loudness(blockAt(300));
      final f = gateway.readSpectrum(inst, scope)!;
      expect(f.isEmpty, isFalse, reason: 'the spectroscope drew a frame');
      return f;
    }

    // The magnitude of [f] at [hz]: its largest bin within one of [hz].
    double mag(PatchSpectrumFrame f, double hz) {
      final bin = (hz / f.binFrequency(1)).round();
      return f.bins.sublist(bin - 1, bin + 2).reduce(math.max);
    }

    // The bins of [f]'s peaks above [floor].
    List<int> peaksIn(PatchSpectrumFrame f, [double floor = 0.05]) => [
      for (var j = 1; j < f.bins.length - 1; j++)
        if (f.bins[j] > floor &&
            f.bins[j] >= f.bins[j - 1] &&
            f.bins[j] > f.bins[j + 1])
          j,
    ];

    // A sawtooth's harmonic [n] at amplitude 1: 2 / (pi * n).
    double harmonic(int n) => 2 / (math.pi * n);

    // [hz] are there, each at least half as strong as the sawtooth's
    // harmonic of the same rank, and [gone] are not.
    void heard(
      PatchSpectrumFrame f,
      List<double> hz, {
      List<double> gone = const [],
      required String why,
    }) {
      for (var i = 0; i < hz.length; i++) {
        expect(
          mag(f, hz[i]),
          greaterThan(harmonic(i + 1) / 2),
          reason: '$why: ${hz[i]} Hz',
        );
      }
      for (final g in gone) {
        expect(mag(f, g), lessThan(0.05), reason: '$why: no $g Hz');
      }
    }

    test('pfft: a sawtooth through unchanged, a frame late; the bins below '
        'a cutoff kept; the frame reported inside', () {
      open('pfft');
      expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
      final spec = at('~spectroscope', 200, 380);
      // Note 1: unchanged, at its own level, 1024 samples late.
      toggle(60, 140, true);
      var late = 0;
      while (loudness(1) < 0.01 && late < 100) {
        late++;
      }
      expect(late, closeTo(1024 / System.blockSize, 1), reason: 'blocks');
      expect(level(), closeTo(0.2 * panned, 0.003), reason: 'its own level');
      var f = spectrum(spec);
      for (var n = 1; n <= 20; n++) {
        expect(mag(f, 187.5 * n), closeTo(harmonic(n), 0.01), reason: '$n');
      }
      // Note 3: a brick-wall lowpass, 46.875 Hz a bin.
      List<int> kept() {
        final f = spectrum(spec);
        return [
          for (var n = 1; n <= 20; n++)
            if (mag(f, 187.5 * n) > harmonic(n) * 0.9) n,
        ];
      }

      click(310, 140); // 40: below 1875 Hz
      expect(kept(), [for (var n = 1; n <= 9; n++) n]);
      click(420, 140); // 10: below 469 Hz
      expect(kept(), [1, 2]);
      f = spectrum(spec);
      for (var n = 3; n <= 20; n++) {
        expect(mag(f, 187.5 * n), lessThan(1e-3), reason: 'removed: $n');
      }
      click(530, 140); // 6: the fundamental
      expect(kept(), [1]);
      expect(level(), closeTo(harmonic(1) * 0.2 * panned, 0.003));
      click(200, 140); // 512: everything
      expect(kept(), [for (var n = 1; n <= 20; n++) n]);
      // Note 4: ~fftinfo's four boxes inside: size, bins, hop, full.
      expect(
        [
          for (final x in [60.0, 170.0, 280.0, 390.0])
            gateway.guiValue(inst, at('.i', x, 400)),
        ],
        ['1024', '512', '256', '0'],
      );
      // ...and a ~pfft fx 1024 4 0 1 hands its objects every bin.
      gateway.setParams(inst, at('~pfft', 60, 320), 'fx 1024 4 0 1');
      graph = gateway.enumerate(inst);
      loudness(100);
      expect(
        [
          for (final x in [60.0, 170.0, 280.0, 390.0])
            gateway.guiValue(inst, at('.i', x, 400)),
        ],
        ['1024', '1024', '256', '1'],
      );
      toggle(60, 140, false);
      loudness(40);
      expect(loudness(), lessThan(1e-4));
    });

    test('gizmo and fbinshift: a ratio keeps the harmonics harmonic, added '
        'Hz do not; a fold below 0 Hz, clip, and freqshift', () {
      open('gizmo-fbinshift');
      expect(loudness(), lessThan(1e-4), reason: 'the toggles start off');
      final spec = at('~spectroscope', 240, 680);
      List<double> times(double f0, [double add = 0]) => [
        for (var n = 1; n <= 3; n++) f0 * n + add,
      ];
      // Note 1: ~gizmo at 1, 1.5, 2 and 0.75.
      toggle(60, 140, true);
      expect(level(), closeTo(0.1 * panned, 0.003), reason: 'unchanged');
      heard(spectrum(spec), times(220), why: 'ratio 1');
      click(310, 140); // 1.5
      heard(spectrum(spec), times(330), gone: [220, 440], why: 'ratio 1.5');
      click(420, 140); // 2
      heard(spectrum(spec), times(440), gone: [220, 660], why: 'ratio 2');
      click(530, 140); // 0.75
      heard(spectrum(spec), times(165), gone: [220, 440], why: 'ratio 0.75');
      click(200, 140); // 1
      toggle(60, 140, false);
      // Note 2: ~fbinshift at 0, 75 and 300 Hz.
      toggle(60, 260, true);
      heard(spectrum(spec), times(220), why: 'shift 0');
      click(310, 260); // 75
      heard(spectrum(spec), times(220, 75), gone: [220, 440], why: '+75');
      expect(loudness(200), lessThan(0.5), reason: 'a safe level');
      click(420, 260); // 300
      heard(spectrum(spec), times(220, 300), gone: [220, 440], why: '+300');
      // Note 3: -300 folds 220 Hz to 80; clip 1 drops it, clip 0 folds again.
      click(530, 260); // -300
      heard(spectrum(spec), [80, 140, 360], gone: [220], why: '-300');
      click(460, 380); // clip 1
      var f = spectrum(spec);
      expect(mag(f, 80), lessThan(0.05), reason: 'clipped');
      expect(mag(f, 140), greaterThan(harmonic(2) / 2), reason: 'kept');
      click(570, 380); // clip 0
      expect(mag(spectrum(spec), 80), greaterThan(harmonic(1) / 2));
      toggle(60, 260, false);
      // Note 4: freqshift on ~gizmo's moved peaks.
      toggle(60, 140, true);
      click(200, 380); // freqshift 300
      heard(spectrum(spec), times(220, 300), gone: [220], why: 'freqshift');
      click(310, 140); // 1.5
      f = spectrum(spec);
      heard(f, times(330, 300), gone: [330], why: '1.5, then 300 Hz up');
      click(330, 380); // freqshift 0
      heard(spectrum(spec), times(330), why: 'freqshift 0');
      toggle(60, 140, false);
      loudness(40);
      expect(loudness(), lessThan(1e-4));
    });

    test('framedelta and frameaccum: the frames back, a robot on 93.75 Hz, a '
        'smear that keeps the bins, clear', () {
      open('framedelta-frameaccum');
      expect(loudness(), lessThan(1e-4), reason: 'the toggles start off');
      final spec = at('~spectroscope', 240, 500);
      List<double> mags(PatchSpectrumFrame f) => [
        for (var n = 1; n <= 10; n++) mag(f, 220.0 * n),
      ];
      // Note 1: through the pair at 1, as the dry sawtooth.
      toggle(60, 260, true);
      final dryLevel = level();
      final dry = mags(spectrum(spec));
      toggle(60, 260, false);
      toggle(60, 140, true);
      expect(level(), closeTo(dryLevel, 0.003), reason: 'as loud');
      var got = mags(spectrum(spec));
      for (var n = 0; n < 10; n++) {
        expect(got[n], closeTo(dry[n], 0.005), reason: 'harmonic ${n + 1}');
      }
      // Note 2: 0 freezes the phases: peaks only on multiples of 93.75 Hz,
      // every eighth bin.
      click(310, 140);
      var f = spectrum(spec);
      final robot = peaksIn(f);
      expect(robot, isNotEmpty);
      for (final p in robot) {
        final off = p % 8;
        expect(math.min(off, 8 - off), lessThanOrEqualTo(1), reason: 'bin $p');
      }
      expect(mag(f, 220), lessThan(0.1), reason: 'no 220 Hz');
      // Note 3: 2 does not move the pitch an octave: the bins stay, smeared.
      click(420, 140);
      f = spectrum(spec);
      expect(mag(f, 220), lessThan(dry[0] / 2), reason: '2: 220 Hz smeared');
      expect(mag(f, 440), lessThan(dry[0] / 2), reason: '2: no octave');
      expect(level(), greaterThan(0.02), reason: 'still sounding');
      click(530, 140); // 0.5
      expect(mag(spectrum(spec), 220), lessThan(dry[0] / 2), reason: '0.5');
      // Note 4: back at 1, clear starts both again, and the sawtooth is back.
      click(200, 140); // 1
      click(200, 260); // clear
      got = mags(spectrum(spec));
      for (var n = 0; n < 10; n++) {
        expect(got[n], closeTo(dry[n], 0.005), reason: 'harmonic ${n + 1}');
      }
      toggle(60, 140, false);
      loudness(40);
      expect(loudness(), lessThan(1e-4));
    });
  });

  test('every ~poly voice type has a tutorial (#623)', () {
    for (final type in [
      '~poly',
      '~thispoly',
      '.in',
      '.out',
      '~in',
      '~out',
      '.polymidiin',
    ]) {
      expect(index.hasTutorial(type), isTrue, reason: type);
    }
  });

  // poly-voices holds a .notein 0, which opens MIDI input device 0 when it is
  // made: the test holds the machine's MIDI lock until that port is gone
  // (#645).
  group('a ~poly tutorial', () {
    late MidiPortHold hold;
    setUpAll(() async => hold = await MidiPortHold.take());
    tearDownAll(
      () => hold.release(
        step: () => System.instance
          ..renderOffline(1)
          ..update(),
      ),
    );

    test('opens the way the app opens it with its voice inside the box, its '
        'pins its arguments (#623)', () {
      for (final (slug, name, inlets, outlets, voice) in [
        ('poly-voices', 'synth', 1, 2, {'.in', '~out', '~thispoly'}),
        ('thispoly', 'drone', 2, 4, {'.in', '~out', '~thispoly', '.out'}),
        ('poly-in-out', 'bands', 2, 3, {'~in', '.in', '~out', '.out'}),
        ('polymidiin', 'keys', 1, 2, {'.polymidiin', '~out', '~thispoly'}),
      ]) {
        final session = PatchTutorialSession.open(
          gateway,
          tutorial: load(slug),
          slug: slug,
        );
        final editor = session.editor;
        final box = editor.graph.nodes.singleWhere((n) => n.type == '~poly');
        expect(editor.subpatchNameOf(box.id), name, reason: slug);
        expect(editor.isContainer(box.id), isTrue);
        expect(editor.containerOf(box.id), isNull, reason: 'at the top');
        final inside = editor.nodesIn(box.id).map((n) => n.type).toSet();
        expect(inside, containsAll({...voice, '.text'}), reason: slug);
        // Inlets, then signal outlets, message outlets and the voice number.
        expect(box.inputs, hasLength(inlets), reason: '$slug: inlets');
        expect(box.outputs, hasLength(outlets), reason: '$slug: outlets');
        // The note inside is for the box's window: the top level holds the
        // title note and notes 1 to 4.
        expect(
          editor.graph.nodes.where(
            (n) => n.type == '.text' && editor.containerOf(n.id) == null,
          ),
          hasLength(5),
          reason: slug,
        );
        session.dispose();
      }
    });
  });

  // Played the way the app plays a tutorial, as the ~pfft group (#609) does:
  // mounted on master, one offline block at a time, the message boxes clicked
  // with a bang. Which voices sound is read off a ~spectroscope of 4096
  // points, 11.7 Hz a bin at 48000 Hz: each voice's ~tri puts its fundamental
  // at 0.36 to 0.38 there. The number boxes and the busymap / mutemap box
  // show what the ~poly reports. The keyboard in poly-voices plays through
  // MidiIn.inject on a port no device holds (see MidiKeyboard), which the
  // copy opened here listens on. Its .notein opens a real MIDI port, with or
  // without a keyboard: the group holds the machine's MIDI lock (#645).
  group('voice tutorials inside a ~poly (#623) work the way their notes '
      'say', () {
    late int inst;
    late PatcherGraphSnapshot graph;
    late MidiPortHold hold;
    MidiKeyboard? keys;

    setUpAll(() async {
      hold = await MidiPortHold.take();
      keys = await MidiKeyboard.free();
    });
    tearDownAll(() async {
      await keys?.close();
      await hold.release(
        step: () => System.instance
          ..renderOffline(1)
          ..update(),
      );
    });

    List<double> peaks(int blocks) => [
      for (var i = 0; i < blocks; i++)
        (() {
          System.instance
            ..renderOffline(1)
            ..update();
          return Channel.master.peakLinearPost();
        })(),
    ];
    double loudness([int blocks = 60]) => peaks(blocks).reduce(math.max);
    int blockAt(double ms) => (ms * 48 / System.blockSize).floor();

    void open(String slug) {
      final dump = load(slug).payload.dump;
      for (final o in dump.values.cast<Map<String, Object?>>()) {
        if (o['type'] == '.notein') o['parms'] = '${keys?.port ?? 0}';
      }
      inst = gateway.createInstance();
      gateway.parseJson(inst, jsonEncode(dump));
      graph = gateway.enumerate(inst);
      gateway.mountAsSource(inst);
      waitUntil(() => gateway.isSourceReady(inst), step: () => loudness(1));
      expect(gateway.isSourceReady(inst), isTrue, reason: '$slug mounted');
      loudness(20);
    }

    tearDown(() {
      gateway.disposeInstance(inst);
      loudness(20);
    });

    int at(String type, double x, double y) => graph.objects
        .firstWhere(
          (o) => o.type == type && o.position == Offset(x, y),
          orElse: () => throw StateError('no $type at ($x, $y)'),
        )
        .handleId;
    void click(double x, double y) => gateway.sendBang(inst, at('.m', x, y), 0);
    String value(String type, double x, double y) {
      loudness(3);
      return gateway.guiValue(inst, at(type, x, y));
    }

    // The newest frame of [scope] after 300 ms: long enough for its 4096
    // sample window to hold only what plays now.
    PatchSpectrumFrame spectrum(int scope) {
      loudness(blockAt(300));
      final f = gateway.readSpectrum(inst, scope)!;
      expect(f.isEmpty, isFalse, reason: 'the spectroscope drew a frame');
      return f;
    }

    // The magnitude of [f] at [hz]: its largest bin within one of [hz].
    double mag(PatchSpectrumFrame f, double hz) {
      final bin = (hz / f.binFrequency(1)).round();
      return f.bins.sublist(bin - 1, bin + 2).reduce(math.max);
    }

    double mtof(int pitch) => 440 * math.pow(2, (pitch - 69) / 12).toDouble();
    // The pitches of [all] whose voice sounds in [f].
    List<int> sounding(PatchSpectrumFrame f, List<int> all) => [
      for (final p in all)
        if (mag(f, mtof(p)) > 0.2) p,
    ];

    test('poly-voices: a chord on free voices, a note-off ends its own, '
        'steal takes the oldest, and the keyboard plays the same', () {
      open('poly-voices');
      expect(loudness(), lessThan(1e-4), reason: 'no note, no sound');
      final spec = at('~spectroscope', 240, 460);
      const all = [60, 64, 67, 72, 76];
      // Note 1: three notes, three voices; 60's note-off fades only 60.
      click(60, 140);
      click(230, 140);
      click(400, 140);
      expect(sounding(spectrum(spec), all), [60, 64, 67]);
      expect(loudness(100), allOf(greaterThan(0.15), lessThan(0.5)));
      click(60, 200);
      loudness(blockAt(800));
      expect(sounding(spectrum(spec), all), [64, 67], reason: '60 faded');
      // Note 3: four voices full, 76 dropped; steal 1 gives it the voice
      // started longest ago, 64's (60 came back on the voice it had left).
      click(60, 140);
      click(60, 260);
      expect(sounding(spectrum(spec), all), [60, 64, 67, 72]);
      click(230, 260);
      expect(sounding(spectrum(spec), all), [60, 64, 67, 72], reason: 'full');
      click(60, 320);
      click(230, 260);
      expect(sounding(spectrum(spec), all), [60, 67, 72, 76], reason: 'steal');
      click(400, 260);
      loudness(blockAt(800));
      expect(loudness(), lessThan(1e-4), reason: 'allnotesoff');
      click(170, 320);
      // Note 4: a key goes through .notein -> .pack -> .prepend midinote.
      if (keys == null) {
        markTestSkipped('every MIDI input port is a device on this machine');
        return;
      }
      keys!.send([0x90, 62, 100]);
      keys!.send([0x90, 69, 100]);
      expect(sounding(spectrum(spec), [62, 69]), [62, 69], reason: 'keys');
      keys!.send([0x80, 62, 0]);
      loudness(blockAt(800));
      expect(sounding(spectrum(spec), [62, 69]), [69], reason: 'released');
      keys!.send([0x80, 69, 0]);
      loudness(blockAt(800));
      expect(loudness(), lessThan(1e-4));
    });

    test('thispoly: busy from a velocity, busymap, a bang through .out, '
        'target, mute, mutemap and automute', () {
      open('thispoly');
      expect(loudness(), lessThan(1e-4), reason: 'no note, no sound');
      String map() => value('.m', 310, 520);
      String reported() => value('.i', 200, 520);
      String voice() => value('.i', 440, 520);
      expect(map(), '0 0 0');
      // Note 1: three voices busy; 74 finds none; 65's note-off frees 2.
      click(60, 140);
      click(230, 140);
      click(400, 140);
      expect(loudness(100), allOf(greaterThan(0.15), lessThan(0.5)));
      click(370, 260); // busymap 1
      expect(map(), '1 1 1');
      click(60, 260); // 74: dropped
      click(230, 200); // 65 off
      click(370, 260);
      expect(map(), '1 0 1', reason: 'a note-off frees its voice');
      click(60, 260); // 74 takes voice 2
      click(370, 260);
      expect(map(), '1 1 1');
      // Note 2: every voice answers a bang, the last is 3; then only 2.
      click(60, 320);
      expect([reported(), voice()], ['3', '3']);
      click(170, 320); // target 2
      click(60, 320);
      expect([reported(), voice()], ['2', '2']);
      click(290, 320); // target 0
      // Note 3: a muted voice is still busy and adds nothing.
      final three = loudness(100);
      click(60, 380); // mute 2 1
      click(490, 260); // mutemap 1
      expect(map(), '0 1 0');
      expect(loudness(100), lessThan(three * 0.8), reason: 'voice 2 is off');
      click(370, 260);
      expect(map(), '1 1 1', reason: 'still busy');
      click(180, 380); // mute 2 0
      click(490, 260);
      expect(map(), '0 0 0');
      // Note 4: automute mutes every voice that is not busy; a note unmutes.
      click(300, 380); // automute 1
      click(490, 260);
      expect(map(), '0 0 0', reason: 'all busy');
      click(230, 260); // allnotesoff
      click(490, 260);
      expect(map(), '1 1 1');
      expect(loudness(), lessThan(1e-4));
      click(400, 140); // 69 takes voice 1
      click(490, 260);
      expect(map(), '0 1 1');
      expect(loudness(100), greaterThan(0.05));
      click(430, 380); // automute 0
      click(230, 260);
      loudness(20);
      expect(loudness(), lessThan(1e-4));
    });

    test('poly-in-out: one sawtooth in every voice, setvalue and target '
        'tune one, .out reports which', () {
      open('poly-in-out');
      expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
      final spec = at('~spectroscope', 240, 440);
      List<String> report() => [value('.i', 240, 380), value('.i', 350, 380)];
      // The magnitude of the sawtooth's harmonic [n].
      double h(PatchSpectrumFrame f, int n) => mag(f, 110.0 * n);
      // Note 1: three bands on 1000 Hz, then 770, 1210 and 2860.
      gateway.sendInt(inst, at('.t', 60, 140), 0, 1);
      expect(loudness(100), allOf(greaterThan(0.1), lessThan(0.5)));
      var f = spectrum(spec);
      expect(h(f, 9), greaterThan(h(f, 7) * 3), reason: 'one band, 990 Hz');
      click(200, 140);
      expect(report(), ['770', '1']);
      click(370, 140);
      expect(report(), ['1210', '2']);
      click(550, 140);
      expect(report(), ['2860', '3']);
      f = spectrum(spec);
      for (final (n, why) in [(7, '770'), (11, '1210'), (26, '2860')]) {
        expect(h(f, n), greaterThan(h(f, n - 2) * 2), reason: why);
        expect(h(f, n), greaterThan(h(f, n + 2) * 2), reason: why);
      }
      expect(h(f, 9), lessThan(h(f, 7) / 3), reason: '1000 Hz gone');
      // Note 3: a plain number to the target, voice 2 only.
      click(200, 200);
      click(310, 200);
      expect(report(), ['1650', '2']);
      f = spectrum(spec);
      expect(h(f, 15), greaterThan(h(f, 11) * 2), reason: '1210 to 1650');
      expect(h(f, 7), greaterThan(h(f, 9) * 3), reason: '770 stays');
      // Note 4: target 0, every voice takes it, the last to report is 3.
      click(420, 200);
      click(310, 200);
      expect(report(), ['1650', '3']);
      f = spectrum(spec);
      expect(h(f, 15), greaterThan(h(f, 7) * 5), reason: 'one band');
      gateway.sendInt(inst, at('.t', 60, 140), 0, 0);
      loudness(20);
      expect(loudness(), lessThan(1e-4));
    });

    test('polymidiin: note-ons on free voices, a note-off and poly pressure '
        'to the voice holding the key, allnotesoff', () {
      open('polymidiin');
      expect(loudness(), lessThan(1e-4), reason: 'no note, no sound');
      final spec = at('~spectroscope', 240, 440);
      // Note 1: three note-ons, three voices; 128 67 fades 67 only.
      click(60, 140);
      click(260, 140);
      click(460, 140);
      var f = spectrum(spec);
      expect(sounding(f, [60, 64, 67]), [60, 64, 67]);
      expect(loudness(100), allOf(greaterThan(0.15), lessThan(0.5)));
      final one = mag(f, mtof(64));
      click(460, 200);
      loudness(blockAt(600));
      expect(sounding(spectrum(spec), [60, 64, 67]), [60, 64]);
      // Note 3: pressure 127 doubles the voice holding 64, and only it.
      click(60, 260);
      f = spectrum(spec);
      expect(mag(f, mtof(64)), closeTo(one * 2, one * 0.1), reason: '64');
      expect(mag(f, mtof(60)), closeTo(one, one * 0.15), reason: '60 alone');
      click(260, 260);
      expect(mag(spectrum(spec), mtof(64)), closeTo(one, one * 0.1));
      // Note 4: allnotesoff releases every voice.
      click(460, 260);
      loudness(blockAt(600));
      expect(loudness(), lessThan(1e-4));
    });
  });

  test('report: object types with no tutorial yet', () {
    final missing = [
      for (final t in engineTypes.toList()..sort())
        if (!index.hasTutorial(t)) t,
    ];
    // ignore: avoid_print
    print(
      'tutorials: ${index.types.length} of ${engineTypes.length} types '
      'covered; without one: ${missing.join(' ')}',
    );
  });
}
