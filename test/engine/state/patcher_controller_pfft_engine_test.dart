import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/patcher/patch_node_id.dart';
import 'package:phi/domain/patcher/patch_port.dart';
import 'package:phi/domain/patcher/patch_port_id.dart';
import 'package:phi/engine/bridge/patch_connect_result.dart';
import 'package:phi/engine/bridge/real_patcher_gateway.dart';
import 'package:phi/engine/state/patcher_controller.dart';
import 'package:yse/yse.dart';

import '../test_support/wall_clock_wait.dart';

/// A `~pfft` built through the editor against the real engine (issue #608):
/// what the editor puts inside it is inside it in libYSE, the box keeps the
/// pins its arguments give it, a signal goes through `~fftin 0` → `~fftout 0`
/// and is heard, and the patch comes back the same from a dump.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late RealPatcherGateway gateway;
  late PatcherController controller;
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

  setUp(() {
    gateway = RealPatcherGateway();
    controller = PatcherController(gateway);
  });

  tearDown(() {
    controller.dispose();
    gateway.disposeAll();
  });

  PatchNodeId? tryMake(
    String type, {
    String args = '',
    PatchNodeId? inside,
    Offset at = Offset.zero,
  }) {
    final desc = controller.objectTypes().firstWhere((d) => d.type == type);
    return controller.createObject(
      desc: desc,
      position: at,
      args: args,
      container: inside,
    );
  }

  PatchNodeId make(
    String type, {
    String args = '',
    PatchNodeId? inside,
    Offset at = Offset.zero,
  }) => tryMake(type, args: args, inside: inside, at: at)!;

  PatchPortId inlet(PatchNodeId id, [int i = 0]) =>
      PatchPortId(nodeId: id, side: PatchPortSide.input, index: i);
  PatchPortId outlet(PatchNodeId id, [int i = 0]) =>
      PatchPortId(nodeId: id, side: PatchPortSide.output, index: i);

  // The loudest master peak over [blocks] blocks rendered offline.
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

  // libyse sets a new sound up on a worker thread in wall-clock time, while
  // an offline render runs far ahead of it (#525).
  void mount() {
    controller.mountAudio();
    waitUntil(
      () => gateway.isSourceReady(controller.instanceId),
      step: () => loudness(1),
    );
    expect(gateway.isSourceReady(controller.instanceId), isTrue);
  }

  test('a signal through ~fftin 0 -> ~fftout 0 inside a ~pfft is heard; '
      'taking the ~fftout away silences it, undo brings it back', () {
    final sine = make(Obj.dSine, args: '440');
    final box = make(Obj.dPfft, args: 'fx 512 4', at: const Offset(0, 120));
    final dac = make(Obj.dDac, at: const Offset(0, 240));
    final fftin = make(Obj.dFftin, args: '0', inside: box);
    final fftout = make(
      Obj.dFftout,
      args: '0',
      inside: box,
      at: const Offset(0, 120),
    );
    expect(
      controller.connectViaGesture(outlet(fftin), inlet(fftout)),
      PatchConnectResult.ok,
    );
    expect(
      controller.connectViaGesture(outlet(fftin, 1), inlet(fftout, 1)),
      PatchConnectResult.ok,
    );
    expect(
      controller.connectViaGesture(outlet(sine), inlet(box)),
      PatchConnectResult.ok,
    );
    expect(
      controller.connectViaGesture(outlet(box), inlet(dac)),
      PatchConnectResult.ok,
    );

    // The box's pins are its arguments' (one signal in, one out) and stay so.
    final node = controller.graph.nodeById(box)!;
    expect(node.inputs, hasLength(1));
    expect(node.outputs, hasLength(1));

    mount();
    loudness(40); // the ~pfft delays its input by its size
    expect(loudness(), greaterThan(0.3), reason: 'the sine comes through');

    controller
      ..selectNodes({fftout})
      ..deleteSelection();
    loudness(40);
    expect(loudness(), lessThan(1e-4), reason: 'nothing resynthesised');

    controller.undo();
    loudness(40);
    expect(loudness(), greaterThan(0.3), reason: 'back after undo');
  });

  test('containment and the cables survive a dump -> parse', () {
    final sine = make(Obj.dSine, args: '440');
    final box = make(Obj.dPfft, args: 'fx 1024 4');
    final fftin = make(Obj.dFftin, args: '0', inside: box);
    final fftout = make(Obj.dFftout, args: '0', inside: box);
    controller
      ..connectViaGesture(outlet(fftin), inlet(fftout))
      ..connectViaGesture(outlet(sine), inlet(box));

    final copy = gateway.createInstance();
    gateway.parseJson(copy, gateway.dumpJson(controller.instanceId));
    final reloaded = PatcherController.bound(gateway, instanceId: copy)
      ..rebuildFromInstance();
    addTearDown(reloaded.dispose);

    final reBox = reloaded.graph.nodes.singleWhere((n) => n.type == Obj.dPfft);
    expect(reloaded.isContainer(reBox.id), isTrue);
    expect(reloaded.subpatchNameOf(reBox.id), 'fx');
    expect(reloaded.nodesIn(reBox.id).map((n) => n.type).toSet(), {
      Obj.dFftin,
      Obj.dFftout,
    });
    expect(reBox.inputs, hasLength(1));
    expect(reloaded.graph.cables, hasLength(2));
  });

  test('deleting a ~pfft takes its contents out of the handle table', () {
    final box = make(Obj.dPfft, args: 'fx');
    make(Obj.dFftin, args: '0', inside: box);
    final keep = make(Obj.dDac);
    controller
      ..selectNodes({box})
      ..deleteSelection();
    expect(
      gateway.enumerate(controller.instanceId).objects.map((o) => o.type),
      [Obj.dDac],
    );
    expect(controller.graph.nodes.single.id, keep);
  });

  test('what the engine would refuse or ignore inside is not made', () {
    final box = make(Obj.dPfft, args: 'fx');
    expect(tryMake(Obj.dInlet, args: '0', inside: box), isNull);
    expect(tryMake(Obj.dPoly, inside: box), isNull);
    expect(
      gateway
          .enumerate(controller.instanceId)
          .objects
          .where((o) => o.container != null),
      isEmpty,
    );
  });
}
