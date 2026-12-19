import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/patcher/patch_port_kind.dart';
import 'package:phi/engine/bridge/patch_connect_result.dart';
import 'package:phi/engine/bridge/patch_object_descriptor.dart';
import 'package:phi/engine/bridge/real_patcher_gateway.dart';
import 'package:yse/yse.dart';

import '../test_support/wall_clock_wait.dart';

/// [RealPatcherGateway] against the real engine (issue #442).
///
/// Since yse 0.2.0 the build hook bundles `libyse` for `flutter test` too, so
/// these run headless on an offline session — no audio device needed. They pin
/// the two 0.2.0 contract changes the gateway had to absorb: object IDs are
/// 0-based (0 is a real ID, not the "nothing here" sentinel it was in 0.1.0),
/// and `PCategory` grew eleven categories the descriptor must carry through.
void main() {
  late RealPatcherGateway gateway;
  var engineUp = false;

  setUpAll(() {
    System.instance
      ..requestedSampleRate = 48000
      ..initOffline();
    engineUp = true;
  });

  // Only close what setUpAll actually opened: if the engine failed to load,
  // that failure is the one to report, not a second one from teardown.
  tearDownAll(() {
    if (engineUp) System.instance.close();
  });

  setUp(() => gateway = RealPatcherGateway());

  tearDown(() => gateway.disposeAll());

  test('the first object gets id 0 and a cable into it is enumerated', () {
    final inst = gateway.createInstance();
    final first = gateway.createObject(inst, Obj.dDac);
    final sine = gateway.createObject(inst, Obj.dSine, args: '440');
    expect(first, 0, reason: 'yse 0.2.0 numbers objects from 0');

    gateway.connect(
      inst,
      fromHandleId: sine,
      outlet: 0,
      toHandleId: first,
      inlet: 0,
    );

    final graph = gateway.enumerate(inst);
    expect(graph.objects.map((o) => o.handleId), containsAll([first, sine]));
    expect(graph.connections, hasLength(1));
    final cable = graph.connections.single;
    expect(cable.fromHandleId, sine);
    expect(cable.toHandleId, first, reason: 'a cable into id 0 is real');
    expect(cable.inlet, 0);
  });

  group('named instances (issue #444)', () {
    Future<void> flush() => Future<void>.delayed(Duration.zero);

    Future<List<BusValue>> sendThroughSlot(String name, String address) async {
      final inst = gateway.createInstance(name: name);
      final send = gateway.createObject(inst, Obj.gSend, args: 'cutoff');
      final values = <BusValue>[];
      final sub = Bus.subscribe(address).listen((f) => values.add(f.value));
      addTearDown(sub.cancel);
      gateway.sendFloat(inst, send, 0, 0.25);
      await flush();
      return values;
    }

    test('a .s slot of a named patch publishes at patcher.<name>.<slot>', () {
      expect(
        sendThroughSlot('fx.swirl', 'patcher.fx.swirl.cutoff'),
        completion([const BusFloat(0.25)]),
      );
    });

    test('an over-long name opens anonymous instead of throwing', () async {
      final long = 'x' * (Patcher.maxNameLength + 1);
      expect(RealPatcherGateway.nativeNameFor(long), isNull);
      // The cap callers check against to surface the fallback (issue #452).
      expect(gateway.maxInstanceNameLength, Patcher.maxNameLength);
      expect(await sendThroughSlot(long, 'patcher.$long.cutoff'), isEmpty);
    });

    test('an empty name stays anonymous', () {
      expect(RealPatcherGateway.nativeNameFor(''), isNull);
      expect(RealPatcherGateway.nativeNameFor('fx.swirl'), 'fx.swirl');
    });
  });

  test('objectTypes carries the engine categories through one-to-one', () {
    final byType = {for (final d in gateway.objectTypes()) d.type: d};
    expect(byType['.route']?.category, PatchObjectCategory.routing);
    expect(byType['.pack']?.category, PatchObjectCategory.list);
    expect(
      byType.values.map((d) => d.category).toSet().length,
      greaterThan(8),
      reason: 'more than the eight 0.1.0 categories reach the palette',
    );
    // yse 0.3.0 (libYSE 3.2) adds five categories; each reaches the palette.
    expect(byType['~snapshot']?.category, PatchObjectCategory.analysis);
    expect(byType['~comp']?.category, PatchObjectCategory.dynamics);
    expect(byType['~groove']?.category, PatchObjectCategory.sampling);
    expect(byType['~fft']?.category, PatchObjectCategory.spectral);
    expect(byType['~tapin']?.category, PatchObjectCategory.delay);
  });

  // libYSE 3.2: what `PatcherController.canConnect` mirrors (issue #565).
  test('several signal cables into one inlet are kept, and a signal cable '
      'that closes a loop is refused', () {
    final inst = gateway.createInstance();
    final dac = gateway.createObject(inst, Obj.dDac);
    final a = gateway.createObject(inst, Obj.dSine, args: '440');
    final b = gateway.createObject(inst, Obj.dSine, args: '220');
    void wire(int from, int to) => gateway.connect(
      inst,
      fromHandleId: from,
      outlet: 0,
      toHandleId: to,
      inlet: 0,
    );
    wire(a, dac);
    wire(b, dac);
    expect(gateway.enumerate(inst).connections, hasLength(2), reason: 'fan-in');

    wire(a, b);
    wire(b, a); // b already hears a: this closes a loop
    final cables = gateway.enumerate(inst).connections;
    expect(cables, hasLength(3));
    expect(
      cables.where((c) => c.fromHandleId == b && c.toHandleId == a),
      isEmpty,
      reason: 'the loop-closing cable is refused',
    );
  });

  // Issue #484: the engine has the last word on a cable, and connect says
  // what it was, and why (issue #666).
  group('connect answers what the engine made of the cable', () {
    late int inst;
    PatchConnectResult wire(
      int from,
      int to, {
      int outlet = 0,
      int inlet = 0,
    }) => gateway.connect(
      inst,
      fromHandleId: from,
      outlet: outlet,
      toHandleId: to,
      inlet: inlet,
    );

    setUp(() => inst = gateway.createInstance());

    test('a loop-closing signal cable is refused, a duplicate kept', () {
      final a = gateway.createObject(inst, Obj.dSine, args: '440');
      final b = gateway.createObject(inst, Obj.dSine, args: '220');
      expect(wire(a, b), PatchConnectResult.ok);
      expect(wire(a, b), PatchConnectResult.duplicate);
      expect(
        PatchConnectResult.duplicate.isWired,
        isTrue,
        reason: 'the engine still has it',
      );
      expect(wire(b, a), PatchConnectResult.signalLoop);
      expect(wire(a, b, inlet: 99), PatchConnectResult.invalidPin);
      expect(gateway.enumerate(inst).connections, hasLength(1));
    });

    test('a delay line takes its link and its feedback, and a link into '
        'anything but a ~tapout is refused', () {
      final tapin = gateway.createObject(inst, Obj.dTapin, args: '1000');
      final tapout = gateway.createObject(inst, Obj.dTapout, args: '300');
      final gain = gateway.createObject(inst, '~*', args: '0.5');
      expect(wire(tapin, gain), PatchConnectResult.linkTarget);
      expect(wire(tapin, tapout), PatchConnectResult.ok);
      expect(wire(tapin, tapout), PatchConnectResult.duplicate);
      final second = gateway.createObject(inst, Obj.dTapin, args: '1000');
      expect(wire(second, tapout), PatchConnectResult.linkOccupied);
      expect(wire(tapout, gain), PatchConnectResult.ok);
      expect(
        wire(gain, tapin),
        PatchConnectResult.ok,
        reason: 'feedback through the line',
      );
      expect(gateway.enumerate(inst).connections, hasLength(3));
    });

    test('a cord across a ~poly or ~pfft boundary is refused by name', () {
      final sine = gateway.createObject(inst, Obj.dSine, args: '440');
      for (final (type, args, refusal) in [
        (Obj.dPoly, 'v 2', PatchConnectResult.polyBoundary),
        (Obj.dPfft, 'f 512 2', PatchConnectResult.pfftBoundary),
      ]) {
        final box = gateway.createObject(inst, type, args: args);
        final inside = gateway.createObject(inst, '~*', args: '0.5');
        gateway.setContainer(inst, inside, box);
        expect(wire(sine, inside), refusal, reason: type);
      }
    });

    test('a ~tapin\'s outlet alone is a link, live and in the catalogue', () {
      final tapin = gateway.createObject(inst, Obj.dTapin, args: '1000');
      final tapout = gateway.createObject(inst, Obj.dTapout, args: '300');
      expect(gateway.inspect(inst, tapin).outputKinds, [PatchPortKind.link]);
      expect(gateway.inspect(inst, tapin).inputKinds, [PatchPortKind.audio]);
      expect(
        gateway.inspect(inst, tapout).inputKinds.first,
        PatchPortKind.audio,
      );
      expect(
        [
          for (final d in gateway.objectTypes())
            if (d.outlets.any((o) => o.type == PatchOutletType.link)) d.type,
        ],
        [Obj.dTapin],
      );
    });

    test('a ~tapout\'s left inlet alone says it takes a link, beside the '
        'signal and numbers it takes', () {
      final types = {for (final d in gateway.objectTypes()) d.type: d};
      final left = types[Obj.dTapout]!.inlets.first;
      expect(left.accepts, contains(PatchInletAccept.link));
      expect(left.accepts, contains(PatchInletAccept.float));
      expect(left.isDspInput, isTrue);
      expect(
        [
          for (final d in types.values)
            if (d.inlets.any((i) => i.accepts.contains(PatchInletAccept.link)))
              d.type,
        ],
        [Obj.dTapout],
      );
    });

    test('a ~snapshot sends control from a signal object', () {
      final snap = gateway.createObject(inst, Obj.dSnapshot);
      final ports = gateway.inspect(inst, snap);
      expect(ports.inputKinds.first, PatchPortKind.audio);
      expect(ports.outputKinds.single, PatchPortKind.control);
      final types = {for (final d in gateway.objectTypes()) d.type: d};
      expect(types[Obj.dSnapshot]!.outlets.single.type, PatchOutletType.float);
    });
  });

  test('parseJson counts the saved cables the engine dropped', () {
    final source = gateway.createInstance();
    final a = gateway.createObject(source, Obj.dSine, args: '440');
    final b = gateway.createObject(source, Obj.dSine, args: '220');
    gateway.connect(
      source,
      fromHandleId: a,
      outlet: 0,
      toHandleId: b,
      inlet: 0,
    );
    final dump = gateway.dumpJson(source);
    expect(RealPatcherGateway.savedCableCount(dump), 1);
    expect(gateway.parseJson(gateway.createInstance(), dump), 0);

    // A patch saved with a loop, as one written before libYSE 3.2 or by hand.
    final looped = (jsonDecode(dump) as Map).cast<String, Object?>();
    final records = looped.values.whereType<Map<String, Object?>>();
    final recordA = records.singleWhere((r) => r['ID'] == a);
    final recordB = records.singleWhere((r) => r['ID'] == b);
    recordB['outputs'] = {
      'output 0': {
        '0': {'Inlet': 0, 'Object': recordA['ID']},
        'Count': 1,
      },
    };
    final content = jsonEncode(looped);
    expect(RealPatcherGateway.savedCableCount(content), 2);
    final target = gateway.createInstance();
    expect(gateway.parseJson(target, content), 1);
    expect(gateway.enumerate(target).connections, hasLength(1));
  });

  // Issue #482: libYSE 3.1.0 documents `~dac` itself, so the hand-authored
  // fallback (#434) is gone. If the engine ever drops the entry again, the
  // palette and inline completion lose the one object every audible patch
  // needs — this is where that shows up.
  test('objectTypes lists ~dac with the engine\'s own metadata', () {
    final dacs = gateway.objectTypes().where((d) => d.type == Obj.dDac);
    expect(dacs, hasLength(1), reason: 'exactly one ~dac entry');
    final dac = dacs.single;
    final engineDac = PatcherRegistry.types().singleWhere(
      (t) => t.name == Obj.dDac,
    );

    expect(dac.description, engineDac.description);
    expect(dac.description, isNotEmpty, reason: 'documented by the engine');
    expect(
      dac.description,
      isNot('audio output'),
      reason: 'not the old fallback text',
    );
    expect(dac.category, PatchObjectCategory.io);
    expect(dac.isDsp, isTrue);
    expect(dac.inlets, hasLength(2));
    expect(dac.inlets.every((i) => i.isDspInput), isTrue);
    expect(dac.outlets, isEmpty);
  });

  test('isSourceReady: false until mounted, true once the sound is set up, '
      'false again after unmounting (issue #525)', () async {
    final inst = gateway.createInstance();
    final sine = gateway.createObject(inst, Obj.dSine, args: '440');
    final dac = gateway.createObject(inst, Obj.dDac);
    gateway.connect(
      inst,
      fromHandleId: sine,
      outlet: 0,
      toHandleId: dac,
      inlet: 0,
    );
    expect(gateway.isSourceReady(inst), isFalse, reason: 'not mounted');
    gateway.mountAsSource(inst);
    // The worker thread finishes the setup in wall-clock time.
    await waitUntilAsync(
      () => gateway.isSourceReady(inst),
      step: () => System.instance
        ..renderOffline(1)
        ..update(),
    );
    expect(gateway.isSourceReady(inst), isTrue);
    gateway.unmountSource(inst);
    expect(gateway.isSourceReady(inst), isFalse, reason: 'unmounted');
    expect(gateway.isSourceReady(999), isFalse, reason: 'no such instance');
  });

  // libYSE 3.1.0 kept only a box's first creation word, so `.m 90 40` sent
  // `90` and `.m set 1 40` sent `set` (issue #521). libYSE 3.2 keeps them all
  // (yse-soundengine#1194), typed or parsed back from a saved patch.
  group('a multi-word message box sends every word (issue #521)', () {
    num? n(String cell) => num.tryParse(cell);
    List<num?> numbers(String value) => [
      for (final c in value.split(' ')) n(c),
    ];

    test('a list, to a list box, a range slider and a slider bank', () {
      final inst = gateway.createInstance();
      final box = gateway.createObject(inst, Obj.gMessage, args: '90 40');
      final list = gateway.createObject(inst, Obj.gList);
      final range = gateway.createObject(inst, Obj.gRslider, args: '0 127');
      final bank = gateway.createObject(
        inst,
        Obj.gMultislider,
        args: '4 0 127',
      );
      for (final target in [list, range, bank]) {
        gateway.connect(
          inst,
          fromHandleId: box,
          outlet: 0,
          toHandleId: target,
          inlet: 0,
        );
      }
      expect(gateway.guiValue(inst, box), '90 40');

      void expectWholeList(int at, int l, int r, int b) {
        expect(gateway.guiValue(at, l), '90 40', reason: '.l');
        expect(numbers(gateway.guiValue(at, r)), [
          40,
          90,
        ], reason: '.rslider, low to high');
        expect(numbers(gateway.guiValue(at, b)), [
          90,
          40,
        ], reason: '.multislider takes the list as its bank');
      }

      gateway.sendBang(inst, box, 0);
      expectWholeList(inst, list, range, bank);

      final copy = gateway.createInstance();
      gateway.parseJson(copy, gateway.dumpJson(inst));
      int handleOf(String type) => gateway
          .enumerate(copy)
          .objects
          .firstWhere((o) => o.type == type)
          .handleId;
      final reloaded = handleOf(Obj.gMessage);
      expect(gateway.guiValue(copy, reloaded), '90 40', reason: 'reloaded');
      gateway.sendBang(copy, reloaded, 0);
      expectWholeList(
        copy,
        handleOf(Obj.gList),
        handleOf(Obj.gRslider),
        handleOf(Obj.gMultislider),
      );
    });

    test('a command keeps its arguments', () {
      final inst = gateway.createInstance();
      final box = gateway.createObject(inst, Obj.gMessage, args: 'set 1 40');
      final range = gateway.createObject(inst, Obj.gRslider, args: '0 127');
      gateway.connect(
        inst,
        fromHandleId: box,
        outlet: 0,
        toHandleId: range,
        inlet: 0,
      );
      expect(gateway.guiValue(inst, box), 'set 1 40');
      gateway.sendBang(inst, box, 0);
      expect(numbers(gateway.guiValue(inst, range))[1], 40);
    });
  });

  // libYSE 3.1.0's `.router` read a bare `<in> <out> <0|1>` only as whole
  // numbers, and `.matrixctrl` sends every cell's value as a decimal
  // (`0 1 1.`), so a grid wired straight into a router connected nothing
  // (issue #522). yse-soundengine#1231 (fixed in libYSE 3.2.1) accepts a
  // whole-valued decimal.
  group('.matrixctrl drives .router directly (issue #522)', () {
    late int inst;
    late int router;
    late int left;
    late int right;

    void wire(int from, int outlet, int to, int inlet) => gateway.connect(
      inst,
      fromHandleId: from,
      outlet: outlet,
      toHandleId: to,
      inlet: inlet,
    );

    setUp(() {
      inst = gateway.createInstance();
      router = gateway.createObject(inst, Obj.gRouter, args: '2 2');
      left = gateway.createObject(inst, Obj.gInt);
      right = gateway.createObject(inst, Obj.gInt);
      wire(router, 0, left, 0);
      wire(router, 1, right, 0);
    });

    test('a decimal connection value is accepted', () {
      gateway.sendList(inst, router, 0, '0 0 1.');
      gateway.sendInt(inst, router, 1, 5);
      expect(gateway.guiValue(inst, left), '5', reason: 'inlet 0 to outlet 0');
      expect(gateway.guiValue(inst, right), '0');
      gateway.sendList(inst, router, 0, '0 0 0.');
      gateway.sendInt(inst, router, 1, 7);
      expect(gateway.guiValue(inst, left), '5', reason: 'disconnected');
    });

    test('the grid\'s cells connect the router', () {
      final grid = gateway.createObject(inst, Obj.gMatrixctrl, args: '2 2');
      final cells = gateway.createObject(inst, Obj.gList);
      wire(grid, 0, router, 0);
      wire(grid, 0, cells, 0);
      final graph = gateway.enumerate(inst);
      expect(
        graph.connections.where(
          (c) => c.fromHandleId == grid && c.toHandleId == router,
        ),
        hasLength(1),
        reason: 'the cable is made',
      );

      gateway.sendList(inst, grid, 0, '0 1 1');
      expect(gateway.guiValue(inst, cells), '0 1 1.', reason: 'a decimal');
      gateway.sendInt(inst, router, 1, 5);
      expect(gateway.guiValue(inst, right), '5', reason: 'inlet 0 to outlet 1');
      expect(gateway.guiValue(inst, left), '0');

      gateway.sendList(inst, grid, 0, '1 0 1');
      gateway.sendInt(inst, router, 2, 9);
      expect(gateway.guiValue(inst, left), '9', reason: 'inlet 1 to outlet 0');
    });
  });
}
