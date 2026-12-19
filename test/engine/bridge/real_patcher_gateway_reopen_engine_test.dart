import 'package:flutter_test/flutter_test.dart';
import 'package:phi/engine/bridge/real_patcher_gateway.dart';
import 'package:yse/dsp.dart' show SampleBuffer;
import 'package:yse/yse.dart';

import '../test_support/background_renderer.dart';
import '../test_support/wall_clock_wait.dart';

/// A patch opened right after a sounding one closed gets its own saved
/// contents, not the ones the closed patch leaves behind (issue #675), against
/// the real engine.
///
/// The engine shares a `.coll`, `.dict`, `.array` or `.value` between the
/// patches of one name, and a `~buffer` between all of them. It frees a patch
/// that was sounding only once the audio thread has let go of it, and until
/// then a new patch joins what is still there.
void main() {
  late RealPatcherGateway gateway;

  setUp(() {
    System.instance
      ..requestedSampleRate = 48000
      ..initOffline();
  });

  tearDown(() {
    gateway.disposeAll();
    System.instance.close();
  });

  /// [render] plays a block from this isolate; leave it out while a
  /// [BackgroundRenderer] runs.
  Future<void> mount(int inst, {bool render = false}) async {
    gateway.mountAsSource(inst);
    await waitUntilAsync(
      () => gateway.isSourceReady(inst),
      step: () {
        if (render) System.instance.renderOffline(1);
        System.instance.update();
      },
    );
    expect(gateway.isSourceReady(inst), isTrue, reason: 'mounted');
  }

  /// A patch called [name] with one [type] object called `cues`, told [entry].
  ({int inst, int object}) storePatch(String name, String type, String entry) {
    final inst = gateway.createInstance(mainOutputs: 1, name: name);
    final object = gateway.createObject(inst, type, args: 'cues');
    gateway.sendMessage(inst, object, 0, entry);
    return (inst: inst, object: object);
  }

  /// The contents the only object of [inst] would be saved with.
  String contentsOf(int inst) {
    final object = gateway.enumerate(inst).objects.single.handleId;
    return '${gateway.objectState(inst, object)}';
  }

  /// What the `.value tempo 120` of a fresh patch called `main` starts at.
  String startValue() {
    final inst = gateway.createInstance(mainOutputs: 1, name: 'main');
    final value = gateway.createObject(inst, Obj.gValue, args: 'tempo 120');
    final box = gateway.createObject(inst, Obj.gInt);
    gateway
      ..connect(inst, fromHandleId: value, outlet: 0, toHandleId: box, inlet: 0)
      ..sendBang(inst, value, 0);
    return gateway.guiValue(inst, box);
  }

  /// Plays a patch `main`, closes it, and opens another `main` in the same
  /// turn, for every object that shares its contents by patch name.
  Future<void> expectOwnContents({required bool render}) async {
    for (final (type, old, own) in [
      (Obj.gColl, '2 62 65 69', '7 70 71'),
      (Obj.gDict, 'set a 62', 'set b 70'),
      (Obj.gArray, 'append 62', 'append 70'),
    ]) {
      final other = storePatch('other', type, own);
      final saved = gateway.dumpJson(other.inst);
      final want = contentsOf(other.inst);
      expect(want, contains('70'));
      gateway.disposeInstance(other.inst);

      final closing = storePatch('main', type, old);
      expect(contentsOf(closing.inst), contains('62'));
      await mount(closing.inst, render: render);
      gateway.disposeInstance(closing.inst);

      final next = gateway.createInstance(mainOutputs: 1, name: 'main');
      gateway.parseJson(next, saved);
      expect(contentsOf(next), want, reason: type);
      gateway.disposeInstance(next);
    }

    final inst = gateway.createInstance(mainOutputs: 1, name: 'main');
    final value = gateway.createObject(inst, Obj.gValue, args: 'tempo 120');
    gateway.sendInt(inst, value, 0, 99);
    await mount(inst, render: render);
    gateway.disposeInstance(inst);
    expect(startValue(), '120', reason: Obj.gValue);
  }

  int bufferFrames() {
    final buffer = SampleBuffer.find('drums')!;
    final frames = buffer.frames;
    buffer.dispose();
    return frames;
  }

  /// A patch with a `~buffer drums` of 1000 samples.
  int bufferPatch() {
    final inst = gateway.createInstance(mainOutputs: 1, name: 'main');
    gateway.createObject(inst, Obj.dBuffer, args: 'drums');
    SampleBuffer.find('drums')!
      ..resize(1000)
      ..dispose();
    return inst;
  }

  test('with no audio thread running', () async {
    gateway = RealPatcherGateway();
    await expectOwnContents(render: true);
  });

  group('while the audio thread runs', () {
    late BackgroundRenderer renderer;

    setUp(() async {
      renderer = await BackgroundRenderer.start();
      gateway = RealPatcherGateway(
        audioPeriod: () => BackgroundRenderer.period,
      );
    });

    tearDown(() => renderer.stop());

    test('every object shared by patch name', () async {
      await expectOwnContents(render: false);
    });

    test('a ~buffer, shared by every patch', () async {
      final closing = bufferPatch();
      await mount(closing);
      gateway.disposeInstance(closing);

      final next = gateway.createInstance(mainOutputs: 1, name: 'next');
      gateway.createObject(next, Obj.dBuffer, args: 'drums');
      expect(bufferFrames(), 0);
    });

    test('a ~buffer another open patch uses keeps its samples', () async {
      final closing = bufferPatch();
      final open = gateway.createInstance(mainOutputs: 1, name: 'open');
      gateway.createObject(open, Obj.dBuffer, args: 'drums');
      await mount(closing);
      gateway.disposeInstance(closing);

      final next = gateway.createInstance(mainOutputs: 1, name: 'next');
      gateway.createObject(next, Obj.dBuffer, args: 'drums');
      expect(bufferFrames(), 1000);
    });

    test(
      'a closed patch is gone soon, also when none opens after it',
      () async {
        final closing = bufferPatch();
        await mount(closing);
        gateway.disposeInstance(closing);
        expect(gateway.patcherFor(closing), isNull, reason: 'gone at once');

        await waitUntilAsync(
          () => SampleBuffer.find('drums') == null,
          step: System.instance.update,
        );
        expect(SampleBuffer.find('drums'), isNull);
      },
    );

    test('closeAll does not wait for the audio thread', () async {
      final earlier = bufferPatch();
      await mount(earlier);
      gateway.disposeInstance(earlier);
      final now = storePatch('now', Obj.gColl, '2 62');
      await mount(now.inst);
      expect(gateway.closeAll(), isNull);
    });
  });

  test('a device that stalled holds a new patch up only briefly', () async {
    // Says a device is running, but nothing renders.
    gateway = RealPatcherGateway(audioPeriod: () => BackgroundRenderer.period);
    final other = storePatch('other', Obj.gColl, '7 70 71');
    final saved = gateway.dumpJson(other.inst);
    final want = contentsOf(other.inst);
    gateway.disposeInstance(other.inst);
    final closing = storePatch('main', Obj.gColl, '2 62 65 69');
    await mount(closing.inst, render: true);
    gateway.disposeInstance(closing.inst);

    final waited = Stopwatch()..start();
    final next = gateway.createInstance(mainOutputs: 1, name: 'main');
    expect(waited.elapsed, lessThan(const Duration(seconds: 2)));
    gateway.parseJson(next, saved);
    expect(contentsOf(next), want);
  });
}
