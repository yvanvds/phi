import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/patcher/patch_node_id.dart';
import 'package:phi/domain/patcher/patch_port.dart';
import 'package:phi/domain/patcher/patch_port_id.dart';
import 'package:phi/engine/bridge/patch_connect_result.dart';
import 'package:phi/engine/bridge/real_patcher_gateway.dart';
import 'package:phi/engine/state/patcher_controller.dart';
import 'package:yse/yse.dart';

import '../test_support/midi_keyboard.dart';
import '../test_support/wall_clock_wait.dart';

/// A `~poly` built through the editor against the real engine (issue #622):
/// what the editor puts inside it is one voice in libYSE, the box keeps the
/// pins its arguments give it, notes played into it are allocated to voices
/// and heard, and the patch comes back the same from a dump.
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

  void wire(PatchNodeId from, int o, PatchNodeId to, int i) => expect(
    controller.connectViaGesture(outlet(from, o), inlet(to, i)),
    PatchConnectResult.ok,
    reason: 'cable $from:$o -> $to:$i',
  );

  // The loudest master peak over [blocks] blocks rendered offline.
  double loudness([int blocks = 100]) {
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

  /// `~poly synth 4 1 1` holding one sine voice: `.in 0` → `.unpack 0 0`,
  /// the pitch through `.mtof` to a `~sine`, the velocity / 127 as its gain
  /// (`~* 0`: silent until a note) and to `~thispoly` (busy while it
  /// sounds), out through `~out 0`.
  PatchNodeId sineVoices() {
    final poly = make(Obj.dPoly, args: 'synth 4 1 1');
    final vin = make(Obj.gVoiceIn, args: '0', inside: poly);
    final split = make(Obj.gUnpack, args: '0 0', inside: poly);
    final mtof = make(Obj.midiToFrequency, inside: poly);
    final sine = make(Obj.dSine, inside: poly);
    final level = make(Obj.gDivide, args: '127', inside: poly);
    final gain = make(Obj.dMultiply, args: '0', inside: poly);
    final busy = make(Obj.dThispoly, inside: poly);
    final vout = make(Obj.dVoiceOut, args: '0', inside: poly);
    wire(vin, 0, split, 0);
    wire(split, 0, mtof, 0);
    wire(mtof, 0, sine, 0);
    wire(split, 1, level, 0);
    wire(level, 0, gain, 1);
    wire(split, 1, busy, 0);
    wire(sine, 0, gain, 0);
    wire(gain, 0, vout, 0);
    return poly;
  }

  test('its pins come from its arguments: inlets, then signal outlets, '
      'message outlets and the voice number', () {
    final poly = make(Obj.dPoly, args: 'synth 4 2 1 1');
    final node = controller.graph.nodeById(poly)!;
    expect(node.inputs, hasLength(2));
    expect(node.outputs, hasLength(3));
    // What goes inside moves nothing.
    make(Obj.dVoiceIn, args: '0', inside: poly);
    make(Obj.dVoiceOut, args: '0', inside: poly);
    make(Obj.gVoiceOut, args: '0', inside: poly);
    expect(controller.graph.nodeById(poly)!.inputs, hasLength(2));
    expect(controller.graph.nodeById(poly)!.outputs, hasLength(3));
  });

  test('notes played in on a MIDI port are allocated to voices and heard; '
      'each note-off silences its own voice', () async {
    // A port no device holds, kept that way while the test plays it: the
    // keyboard holds the machine-wide MIDI lock, so another process's MIDI
    // test can't put a device on it mid-test and play its notes into the
    // patch (#626, #642).
    final keys = await MidiKeyboard.free();
    if (keys == null) {
      markTestSkipped('every MIDI input port is a device');
      return;
    }
    addTearDown(keys.close);
    final port = keys.port;
    final poly = sineVoices();
    final notein = make(Obj.mNotein, args: '$port');
    final pack = make(Obj.gPack, args: '0 0');
    final prepend = make(Obj.gPrepend, args: 'midinote');
    final dac = make(Obj.dDac);
    wire(notein, 0, pack, 0);
    wire(notein, 1, pack, 1);
    wire(pack, 0, prepend, 0);
    wire(prepend, 0, poly, 0);
    wire(poly, 0, dac, 0);
    wire(poly, 0, dac, 1);
    mount();
    expect(loudness(), lessThan(1e-4), reason: 'no note, no sound');

    keys.send([0x90, 60, 100]);
    final one = loudness();
    expect(one, greaterThan(0.3), reason: 'one voice');

    keys.send([0x90, 67, 100]);
    final two = loudness();
    expect(two, greaterThan(one * 1.5), reason: 'a second voice joins');

    keys.send([0x80, 60, 0]);
    expect(
      loudness(),
      closeTo(one, one * 0.1),
      reason: '60 ends; the voice playing 67 plays on',
    );

    keys.send([0x80, 67, 0]);
    expect(loudness(), lessThan(1e-4), reason: 'all notes off');
  });

  test('an edit inside rebuilds the voices; undo brings them back', () {
    final poly = sineVoices();
    final dac = make(Obj.dDac);
    wire(poly, 0, dac, 0);
    void note() => controller.sendControlMessage(
      poly,
      inlet: 0,
      message: 'midinote 69 127',
    );
    mount();
    expect(loudness(), lessThan(1e-4), reason: 'no note, no sound');
    note();
    expect(loudness(), greaterThan(0.5), reason: 'the note sounds');

    final vout = controller
        .nodesIn(poly)
        .singleWhere((n) => n.type == Obj.dVoiceOut)
        .id;
    controller
      ..selectNodes({vout})
      ..deleteSelection();
    expect(loudness(), lessThan(1e-4), reason: 'no ~out, nothing summed');

    controller.undo();
    expect(controller.containerOf(vout), poly);
    note();
    expect(loudness(), greaterThan(0.5), reason: 'back after undo');
  });

  test('containment and the cables survive a dump -> parse', () {
    final poly = sineVoices();
    final cables = controller.graph.cables.length;

    final copy = gateway.createInstance();
    gateway.parseJson(copy, gateway.dumpJson(controller.instanceId));
    final reloaded = PatcherController.bound(gateway, instanceId: copy)
      ..rebuildFromInstance();
    addTearDown(reloaded.dispose);

    final box = reloaded.graph.nodes.singleWhere((n) => n.type == Obj.dPoly);
    expect(reloaded.isContainer(box.id), isTrue);
    expect(reloaded.subpatchNameOf(box.id), 'synth');
    expect(reloaded.nodesIn(box.id), hasLength(8));
    expect(box.inputs, hasLength(1));
    expect(box.outputs, hasLength(2));
    expect(reloaded.graph.cables, hasLength(cables));
    expect(poly.value, box.id.value);
  });

  test('deleting a ~poly takes its contents out of the handle table', () {
    final poly = sineVoices();
    final keep = make(Obj.dDac);
    controller
      ..selectNodes({poly})
      ..deleteSelection();
    expect(
      gateway.enumerate(controller.instanceId).objects.map((o) => o.type),
      [Obj.dDac],
    );
    expect(controller.graph.nodes.single.id, keep);
  });

  test('what the engine would refuse or ignore inside is not made', () {
    final poly = make(Obj.dPoly, args: 'synth 2');
    final group = make(Obj.patcher, args: 'g', inside: poly);
    final fx = make(Obj.dPfft, args: 'fx', inside: poly);
    expect(tryMake(Obj.dPoly, inside: poly), isNull);
    expect(tryMake(Obj.dPoly, inside: group), isNull);
    expect(tryMake(Obj.dInlet, args: '0', inside: poly), isNull);
    expect(tryMake(Obj.dDac, inside: group), isNull);
    expect(tryMake(Obj.dAdc, inside: fx), isNull);
    // A patcher inside a voice keeps its boundary objects as its pins.
    expect(tryMake(Obj.dInlet, args: '0', inside: group), isNotNull);
    expect(
      gateway
          .enumerate(controller.instanceId)
          .objects
          .where((o) => o.container != null)
          .map((o) => o.type)
          .toSet(),
      {Obj.patcher, Obj.dPfft, Obj.dInlet},
    );
  });
}
