import 'package:flutter_test/flutter_test.dart';
import 'package:phi/engine/bridge/real_patcher_gateway.dart';
import 'package:yse/yse.dart';

import '../test_support/background_renderer.dart';
import '../test_support/wall_clock_wait.dart';

/// Renaming a patch keeps the native patcher and everything in it (issue #731),
/// against the real engine, also while another thread renders it.
void main() {
  late RealPatcherGateway gateway;

  setUp(() {
    System.instance
      ..requestedSampleRate = 48000
      ..initOffline();
    gateway = RealPatcherGateway();
  });

  tearDown(() {
    gateway.disposeAll();
    System.instance.close();
  });

  const stores = [
    (Obj.gColl, '2 62 65 69'),
    (Obj.gDict, 'set a 62'),
    (Obj.gArray, 'append 62'),
  ];

  /// A patch `main` with one of each named store, filled, twice: two objects of
  /// one name share it. The first of each is inside a subpatch.
  ({int inst, List<int> objects}) storePatch() {
    final inst = gateway.createInstance(name: 'main');
    final box = gateway.createObject(inst, Obj.patcher, args: 'inner');
    final objects = <int>[];
    for (final (type, entry) in stores) {
      for (final container in [box, null]) {
        final object = gateway.createObject(inst, type, args: 'cues');
        gateway.setContainer(inst, object, container);
        objects.add(object);
      }
      gateway.sendMessage(inst, objects.last, 0, entry);
    }
    return (inst: inst, objects: objects);
  }

  List<String> contentsOf(({int inst, List<int> objects}) patch) => [
    for (final object in patch.objects)
      '${gateway.objectState(patch.inst, object)}',
  ];

  void expectNamedContentsKept() {
    final patch = storePatch();
    final before = contentsOf(patch);
    expect(before, everyElement(contains('62')));

    gateway.renameInstance(patch.inst, 'kit.song');
    expect(contentsOf(patch), before);

    // Still one shared store, and the old name is free again.
    gateway.sendMessage(patch.inst, patch.objects.first, 0, '7 70 71');
    expect(contentsOf(patch)[1], contains('70 71'));
    final next = gateway.createInstance(name: 'main');
    final coll = gateway.createObject(next, Obj.gColl, args: 'cues');
    expect(gateway.objectState(next, coll), isNull);
  }

  test('the contents of named objects come along', expectNamedContentsKept);

  test('also while it plays', () async {
    final renderer = await BackgroundRenderer.start();
    try {
      final patch = storePatch();
      final sine = gateway.createObject(patch.inst, Obj.dSine, args: '440');
      final dac = gateway.createObject(patch.inst, Obj.dDac);
      gateway
        ..connect(
          patch.inst,
          fromHandleId: sine,
          outlet: 0,
          toHandleId: dac,
          inlet: 0,
        )
        ..mountAsSource(patch.inst);
      await waitUntilAsync(
        () => gateway.isSourceReady(patch.inst),
        step: System.instance.update,
      );
      final before = contentsOf(patch);

      for (final name in [
        'kit.song', 'song', 'x' * 60, // too long, so without a name
        'main',
      ]) {
        gateway.renameInstance(patch.inst, name);
        await Future<void>.delayed(BackgroundRenderer.period * 2);
        expect(gateway.isSourceReady(patch.inst), isTrue);
        expect(contentsOf(patch), before, reason: name);
      }
    } finally {
      await renderer.stop();
    }
  });

  test('it answers on the bus under the new name only', () {
    final inst = gateway.createInstance(name: 'main');
    final receive = gateway.createObject(inst, Obj.gReceive, args: 'level');
    final box = gateway.createObject(inst, Obj.gInt);
    gateway.connect(
      inst,
      fromHandleId: receive,
      outlet: 0,
      toHandleId: box,
      inlet: 0,
    );
    gateway.renameInstance(inst, 'song');

    Bus.publish('patcher.main.level', const BusInt(3));
    System.instance.update();
    expect(gateway.guiValue(inst, box), isNot('3'));
    Bus.publish('patcher.song.level', const BusInt(4));
    System.instance.update();
    expect(gateway.guiValue(inst, box), '4');
  });
}
