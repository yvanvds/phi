import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/patcher/patch_node_id.dart';
import 'package:phi/domain/patcher/patch_port.dart';
import 'package:phi/domain/patcher/patch_port_id.dart';
import 'package:phi/engine/bridge/real_patcher_gateway.dart';
import 'package:phi/engine/state/patcher_controller.dart';
import 'package:yse/yse.dart';

/// Regression for issue #664: re-typing the argument of a control object in a
/// **stopped** patch changes what it computes at once, against the real
/// engine.
///
/// A live `setParams` used to be queued for the patcher's next audio block,
/// which a stopped patch never renders, so `.+ 5` re-typed to `.+ 100` kept
/// adding 5 while its box read 100. libYSE 3.3.0 (yse 0.4.0) applies it on the
/// control thread when nothing renders the patcher
/// (yvanvds/yse-soundengine#1409). `.metro` and `.clocker` had their own fix
/// earlier; see `patcher_controller_metro_period_engine_test.dart`.
///
/// The edit enters where the canvas hands an Enter over,
/// [PatcherController.applyBoxEdit]. The result is read where it leaves the
/// patch: a `.s` slot of a named patcher, on the bus.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  var engineUp = false;

  setUpAll(() {
    System.instance
      ..requestedSampleRate = 48000
      ..initOffline();
    engineUp = true;
  });

  tearDownAll(() {
    if (engineUp) System.instance.close();
  });

  /// Render the offline session until [done], for at most five seconds.
  Future<void> pumpUntil(bool Function() done) async {
    final clock = Stopwatch()..start();
    while (!done() && clock.elapsed < const Duration(seconds: 5)) {
      System.instance.renderOffline(1);
      System.instance.update();
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    expect(done(), isTrue, reason: 'the engine got there in time');
  }

  /// Build `[type before] → [.s out]` in a patcher named [name], re-type the
  /// box to [after], undo that, and return the answers to [input] in each
  /// state. With [startedFirst] the patch is started, rendered and stopped
  /// before any of it.
  Future<({double before, double after, double undone})> answers({
    required String name,
    required String type,
    required String before,
    required String after,
    required double input,
    bool startedFirst = false,
  }) async {
    final gateway = RealPatcherGateway();
    final controller = PatcherController(gateway, name: name);
    addTearDown(() {
      controller.dispose();
      gateway.disposeAll();
    });

    final catalogue = {for (final d in gateway.objectTypes()) d.type: d};
    final desc = catalogue[type]!;
    final PatchNodeId object = controller.createObject(
      desc: desc,
      position: Offset.zero,
      args: before,
    )!;
    final PatchNodeId send = controller.createObject(
      desc: catalogue[Obj.gSend]!,
      position: const Offset(0, 80),
      args: 'out',
    )!;
    expect(
      controller.connect(
        PatchPortId(nodeId: object, side: PatchPortSide.output, index: 0),
        PatchPortId(nodeId: send, side: PatchPortSide.input, index: 0),
      ),
      isTrue,
    );

    final received = <Object>[];
    final sub = Bus.subscribe('patcher.$name.out')
        .listen((f) => received.add(f.value));
    addTearDown(sub.cancel);

    if (startedFirst) {
      // A patcher only mounts once it has a `~dac`.
      controller.createObject(
        desc: catalogue[Obj.dDac]!,
        position: const Offset(0, 160),
      );
      controller.mountAudio();
      await pumpUntil(() => gateway.isSourceReady(controller.instanceId));
      System.instance.renderOffline(8);
      controller.unmountAudio();
      // The engine lets a stopped sound go of its patcher on a worker thread,
      // a few blocks later.
      final patcher = gateway.patcherFor(controller.instanceId)!;
      await pumpUntil(() => !patcher.isMounted);
    }

    // No block is rendered from here on: the patch is stopped.
    Future<double> ask() async {
      received.clear();
      controller.setControlValue(object, inlet: 0, value: input);
      System.instance.update();
      await pumpEventQueue();
      expect(received, hasLength(1), reason: '$type answers once');
      return (received.single as BusFloat).value;
    }

    final first = await ask();
    controller.applyBoxEdit(object, desc: desc, args: after);
    expect(controller.argsOf(object), after);
    final second = await ask();
    controller.undo();
    expect(controller.argsOf(object), before);
    return (before: first, after: second, undone: await ask());
  }

  void expectAnswers(
    ({double before, double after, double undone}) got, {
    required double before,
    required double after,
  }) {
    expect(got.before, closeTo(before, 1e-4), reason: 'as created');
    expect(got.after, closeTo(after, 1e-4), reason: 'after the edit');
    expect(got.undone, closeTo(before, 1e-4), reason: 'after undoing it');
  }

  test('.+ in a patch never started adds its re-typed argument', () async {
    expectAnswers(
      await answers(
        name: 'phi664add',
        type: Obj.gAdd,
        before: '5',
        after: '100',
        input: 1,
      ),
      before: 6,
      after: 101,
    );
  });

  test(
    '.+ in a patch started and stopped adds its re-typed argument',
    () async {
      expectAnswers(
        await answers(
          name: 'phi664stopped',
          type: Obj.gAdd,
          before: '5',
          after: '100',
          input: 1,
          startedFirst: true,
        ),
        before: 6,
        after: 101,
      );
    },
  );

  test(
    '.* in a patch never started multiplies by its re-typed argument',
    () async {
      expectAnswers(
        await answers(
          name: 'phi664mul',
          type: Obj.gMultiply,
          before: '2',
          after: '10',
          input: 3,
        ),
        before: 6,
        after: 30,
      );
    },
  );

  test('.clip in a patch never started clips to its re-typed range', () async {
    expectAnswers(
      await answers(
        name: 'phi664clip',
        type: Obj.gClip,
        before: '0 1',
        after: '0 10',
        input: 7,
      ),
      before: 1,
      after: 7,
    );
  });

  test(
    '.scale in a patch never started scales to its re-typed range',
    () async {
      expectAnswers(
        await answers(
          name: 'phi664scale',
          type: Obj.gScale,
          before: '0 10 0 100',
          after: '0 10 0 1000',
          input: 5,
        ),
        before: 50,
        after: 500,
      );
    },
  );

  test(
    '.pow in a patch never started raises to its re-typed exponent',
    () async {
      expectAnswers(
        await answers(
          name: 'phi664pow',
          type: Obj.gPow,
          before: '2',
          after: '3',
          input: 4,
        ),
        before: 16,
        after: 64,
      );
    },
  );
}
