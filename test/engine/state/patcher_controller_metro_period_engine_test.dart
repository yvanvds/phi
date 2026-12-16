import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/patcher/patch_node_id.dart';
import 'package:phi/domain/patcher/patch_port.dart';
import 'package:phi/domain/patcher/patch_port_id.dart';
import 'package:phi/engine/bridge/patch_object_descriptor.dart';
import 'package:phi/engine/bridge/real_patcher_gateway.dart';
import 'package:phi/engine/state/patcher_controller.dart';
import 'package:yse/yse.dart';

/// Regression for issues #438 and #466: re-typing a **running** timer's
/// argument in its object box changes the rate it ticks at, against the real
/// engine, whether or not the patch is started.
///
/// The edit enters exactly where the canvas hands an Enter over —
/// [PatcherController.applyBoxEdit] — and runs the whole production path
/// (`SetPatchParamsCommand` → `setNodeParams` → [RealPatcherGateway.setParams]
/// → yse `setParams`). The canvas → `applyBoxEdit` leg is driven through the
/// real app by `integration_test/patcher_edit_object_box_test.dart`; what a
/// fake gateway cannot show, and what this pins, is the engine actually
/// retiming a timer that is already running.
///
/// The ticks are counted where they leave the patch: the timer drives a `.s`
/// slot of a named patcher, read back on the bus.
///
/// - #438, **started** patch (mounted as a source, what the placement bar's
///   start does through `PatchReconciler.start`): the edit retimes the metro
///   (yvanvds/yse-soundengine#625, libYSE v3.1.0).
/// - #466, **stopped** patch (unplaced, or placed but stopped, so never
///   rendered): a live `setParams` used to be queued for the patcher's next
///   audio block, which never comes, so the metro kept its old rate for good.
///   libYSE 3.2.1 (yse 0.3.0) applies `.metro` and `.clocker` params on the
///   control thread (yvanvds/yse-soundengine#1218). Nothing renders here: the
///   timer thread ticks on its own and `update()` delivers its publishes.
///
/// The session is offline, so the test pumps it itself.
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

  /// Pump the offline session for [span] and return how many messages
  /// arrived on [ticks] meanwhile. [render] runs audio blocks too, which only
  /// a mounted patcher takes part in.
  Future<int> countTicks(
    List<Object> ticks,
    Duration span, {
    required bool render,
  }) async {
    final start = ticks.length;
    final clock = Stopwatch()..start();
    while (clock.elapsed < span) {
      if (render) System.instance.renderOffline(1);
      System.instance.update();
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    System.instance.update();
    return ticks.length - start;
  }

  /// Build `[type 200] → [.s tick]` in a patcher named [name], start the
  /// timer, re-type its box to `40` while it runs, and return the ticks per
  /// second before and after the edit.
  Future<({int slow, int fast})> retime({
    required String name,
    required String type,
    required bool mounted,
  }) async {
    final gateway = RealPatcherGateway();
    final controller = PatcherController(gateway, name: name);
    addTearDown(() {
      if (mounted) controller.unmountAudio();
      controller.dispose();
      gateway.disposeAll();
    });

    final catalogue = {for (final d in gateway.objectTypes()) d.type: d};
    final PatchObjectDescriptor timerDesc = catalogue[type]!;

    final timer = controller.createObject(
      desc: timerDesc,
      position: Offset.zero,
      args: '200',
    )!;
    final PatchNodeId send = controller.createObject(
      desc: catalogue[Obj.gSend]!,
      position: const Offset(0, 80),
      args: 'tick',
    )!;
    expect(
      controller.connect(
        PatchPortId(nodeId: timer, side: PatchPortSide.output, index: 0),
        PatchPortId(nodeId: send, side: PatchPortSide.input, index: 0),
      ),
      isTrue,
    );

    final ticks = <Object>[];
    final sub = Bus.subscribe('patcher.$name.tick')
        .listen((f) => ticks.add(f.value));
    addTearDown(sub.cancel);

    if (mounted) {
      // A patcher only mounts once it has a `~dac` (an empty one crashes the
      // audio thread), so give it one, as any sounding patch has.
      controller.createObject(
        desc: catalogue[Obj.dDac]!,
        position: const Offset(0, 160),
      );
      controller.mountAudio();
    }

    // Start the timer and let it settle into its 200 ms beat.
    controller.setControlInt(timer, inlet: 0, value: 1);
    await countTicks(ticks, const Duration(milliseconds: 250), render: mounted);
    final slow = await countTicks(
      ticks,
      const Duration(milliseconds: 1000),
      render: mounted,
    );

    // The user re-types the box: `<type> 200` → `<type> 40`, timer still on.
    controller.applyBoxEdit(timer, desc: timerDesc, args: '40');
    expect(controller.argsOf(timer), '40');
    // The live param path lands one tick later (the engine re-asserts the
    // interval on the next tick), so skip past that before measuring.
    await countTicks(ticks, const Duration(milliseconds: 300), render: mounted);
    final fast = await countTicks(
      ticks,
      const Duration(milliseconds: 1000),
      render: mounted,
    );

    controller.setControlInt(timer, inlet: 0, value: 0);
    return (slow: slow, fast: fast);
  }

  /// ~5 ticks a second before the edit, ~25 after. Loose bounds: this is a
  /// real timer thread on a shared machine, and the bugs left it at ~5.
  void expectRetimed(({int slow, int fast}) rate, String what) {
    expect(rate.slow, inInclusiveRange(3, 7), reason: '$what 200 ticks ~5/s');
    expect(
      rate.fast,
      greaterThanOrEqualTo(15),
      reason: 'after the edit to 40 ms the running $what speeds up',
    );
  }

  test(
    'a running metro whose argument is edited ticks at the new rate (#438)',
    () async {
      expectRetimed(
        await retime(name: 'phi438', type: Obj.gMetro, mounted: true),
        '.metro',
      );
    },
  );

  test('a running metro in a stopped patch whose argument is edited ticks at '
      'the new rate (#466)', () async {
    expectRetimed(
      await retime(name: 'phi466m', type: Obj.gMetro, mounted: false),
      '.metro',
    );
  });

  test('a running clocker in a stopped patch whose argument is edited reports '
      'at the new rate (#466)', () async {
    expectRetimed(
      await retime(name: 'phi466c', type: Obj.gClocker, mounted: false),
      '.clocker',
    );
  });
}
