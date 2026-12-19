import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/patcher/patch_node_id.dart';
import 'package:phi/domain/patcher/patch_port.dart';
import 'package:phi/domain/patcher/patch_port_id.dart';
import 'package:phi/engine/bridge/patch_connect_result.dart';
import 'package:phi/engine/bridge/patch_object_descriptor.dart';
import 'package:phi/engine/state/patcher_controller.dart';
import 'package:yse/yse.dart';

import '../test_doubles/fake_patcher_gateway.dart';

/// A `~poly` in the editor (issue #622): a box that holds objects like a
/// `patcher` — opened, filled, deleted, copied and undone with its contents —
/// whose contents are one voice, played as many times as it has voices. Its
/// pins are its own arguments, so the boundary objects that give a `patcher`
/// its pins have no place directly inside it, and neither has another
/// `~poly`, at any depth, nor the patch's own `~dac` / `~adc`.
void main() {
  late FakePatcherGateway gateway;
  late PatcherController controller;

  PatchObjectDescriptor entry(String type, {bool isDsp = true}) =>
      PatchObjectDescriptor(
        type: type,
        description: type,
        category: PatchObjectCategory.encapsulation,
        isDsp: isDsp,
        inlets: const [],
        outlets: const [],
        params: const [],
      );

  PatchObjectDescriptor desc(String type) =>
      gateway.objectTypes().firstWhere((d) => d.type == type);

  PatchNodeId? tryMake(
    String type, {
    String args = '',
    PatchNodeId? inside,
    Offset at = Offset.zero,
  }) => controller.createObject(
    desc: desc(type),
    position: at,
    args: args,
    container: inside,
  );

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

  setUp(() {
    gateway = FakePatcherGateway()
      ..objectTypesCatalogue = [
        ...FakePatcherGateway.defaultCatalogue,
        entry(Obj.dPoly),
        entry(Obj.dPfft),
        entry(Obj.dVoiceIn),
        entry(Obj.dVoiceOut),
        entry(Obj.gVoiceIn, isDsp: false),
        entry(Obj.gVoiceOut, isDsp: false),
        entry(Obj.dAdc),
      ];
    controller = PatcherController(gateway);
  });

  tearDown(() => controller.dispose());

  /// A `~poly synth 4` holding `~in 0` → `~sine` → `~out 0`.
  ({PatchNodeId box, PatchNodeId vin, PatchNodeId sine, PatchNodeId vout})
  voice() {
    final box = make(Obj.dPoly, args: 'synth 4', at: const Offset(100, 100));
    final vin = make(Obj.dVoiceIn, args: '0', inside: box);
    final sine = make(Obj.dSine, inside: box);
    final vout = make(Obj.dVoiceOut, args: '0', inside: box);
    controller
      ..connectViaGesture(outlet(vin), inlet(sine))
      ..connectViaGesture(outlet(sine), inlet(vout));
    return (box: box, vin: vin, sine: sine, vout: vout);
  }

  group('a box that holds a voice', () {
    test('is a container, but not a patcher subpatch', () {
      final box = make(Obj.dPoly, args: 'synth 4');
      expect(controller.isContainer(box), isTrue);
      expect(controller.isSubpatch(box), isFalse);
      expect(controller.abstractionOf(box), isNull);
    });

    test('objects made in it are put inside it, natively too', () {
      final v = voice();
      expect(controller.nodesIn(v.box).map((n) => n.id), [
        v.vin,
        v.sine,
        v.vout,
      ]);
      final inst = gateway.instances.values.single;
      for (final id in [v.vin, v.sine, v.vout]) {
        expect(inst.nodes[id.value]!.container, v.box.value);
      }
      expect(controller.graph.cables, hasLength(2));
    });

    test('its window is titled by its name, or its type when unnamed', () {
      final v = voice();
      expect(controller.subpatchNameOf(v.box), 'synth');
      expect(controller.scopeTitle(v.box), 'synth');
      expect(controller.scopeTitle(make(Obj.dPoly)), '~poly');
      final host = make(Obj.patcher, args: 'host');
      final inner = make(Obj.dPoly, args: 'pad 8 1 2', inside: host);
      expect(controller.scopeTitle(inner), 'host › pad');
    });
  });

  group('its pins are its arguments', () {
    test('~in, ~out, .in and .out inside change nothing on the box', () {
      final box = make(Obj.dPoly, args: 'synth 4 2 1 1');
      (int, int) shape() => (
        controller.graph.nodeById(box)!.inputs.length,
        controller.graph.nodeById(box)!.outputs.length,
      );
      // Two inlets; one signal outlet, one message outlet, the voice number.
      expect(shape(), (2, 3));
      make(Obj.dVoiceIn, args: '1', inside: box);
      make(Obj.gVoiceIn, args: '3', inside: box);
      make(Obj.dVoiceOut, args: '0', inside: box);
      make(Obj.gVoiceOut, args: '2', inside: box);
      expect(shape(), (2, 3));
    });

    test('a cable to its pin stays on the box itself', () {
      final v = voice();
      final src = make(Obj.dSine, args: '440');
      final dac = make(Obj.dDac);
      expect(
        controller.connectViaGesture(outlet(src), inlet(v.box)),
        PatchConnectResult.ok,
      );
      expect(
        controller.connectViaGesture(outlet(v.box), inlet(dac)),
        PatchConnectResult.ok,
      );
      expect(controller.resolvePin(inlet(v.box)), inlet(v.box));
      final into = controller.graph.cables.singleWhere(
        (c) => c.source.nodeId == src,
      );
      expect(controller.displayPort(into.target), inlet(v.box));
      expect(
        gateway.calls,
        contains('connect:${src.value}:0->${v.box.value}:0'),
      );
    });

    test('changing its arguments reshapes it; the voice stays', () {
      final v = voice();
      controller.applyParams(v.box, 'synth 4 2 2 1');
      final box = controller.graph.nodeById(v.box)!;
      expect(box.inputs, hasLength(2));
      expect(box.outputs, hasLength(4));
      expect(controller.nodesIn(v.box), hasLength(3));
    });
  });

  group('what goes inside', () {
    for (final type in [Obj.gInlet, Obj.dInlet, Obj.gOutlet, Obj.dOutlet]) {
      test('$type is refused, and said', () {
        final box = make(Obj.dPoly, args: 'synth');
        final said = <String?>[];
        controller.notice.addListener(() => said.add(controller.notice.value));
        expect(tryMake(type, args: '0', inside: box), isNull);
        expect(controller.nodesIn(box), isEmpty);
        expect(
          said.last,
          '$type does nothing in a ~poly · use ~in / ~out / .in / .out',
        );
      });
    }

    test('another ~poly is refused at any depth, a ~pfft too', () {
      final box = make(Obj.dPoly, args: 'synth');
      final group = make(Obj.patcher, args: 'g', inside: box);
      expect(tryMake(Obj.dPoly, inside: box), isNull);
      expect(controller.notice.value, 'a ~poly cannot go inside a ~poly');
      expect(tryMake(Obj.dPoly, inside: group), isNull);
      final fx = make(Obj.dPfft, args: 'fx', inside: box);
      expect(tryMake(Obj.dPoly, inside: fx), isNull);
      expect(controller.notice.value, 'a ~poly cannot go inside a ~pfft');
      expect(controller.nodesIn(box).map((n) => n.id).toSet(), {group, fx});
    });

    test('the patch output and input do nothing in a voice, at any depth', () {
      final box = make(Obj.dPoly, args: 'synth');
      final group = make(Obj.patcher, args: 'g', inside: box);
      expect(tryMake(Obj.dDac, inside: box), isNull);
      expect(
        controller.notice.value,
        '~dac does nothing in a ~poly · use ~in / ~out / .in / .out',
      );
      expect(tryMake(Obj.dAdc, inside: group), isNull);
      expect(controller.nodesIn(group), isEmpty);
    });

    test('a patcher inside it keeps boundary objects as its own pins', () {
      final box = make(Obj.dPoly, args: 'synth');
      final group = make(Obj.patcher, args: 'g', inside: box);
      expect(tryMake(Obj.dInlet, args: '0', inside: group), isNotNull);
      expect(controller.graph.nodeById(group)!.inputs, hasLength(1));
    });

    test('an object inside cannot be retyped into a ~poly', () {
      final v = voice();
      expect(
        controller.applyBoxEdit(v.sine, desc: desc(Obj.dPoly), args: ''),
        0,
      );
      expect(controller.graph.nodeById(v.sine)!.type, Obj.dSine);
      expect(controller.notice.value, 'a ~poly cannot go inside a ~poly');
    });

    test('a paste holding a ~poly or a ~dac is refused whole', () {
      final box = make(Obj.dPoly, args: 'synth');
      final other = make(Obj.dPoly, args: 'other');
      controller
        ..selectNodes({other})
        ..copySelection()
        ..pasteClipboard(container: box);
      expect(controller.nodesIn(box), isEmpty);

      final sine = make(Obj.dSine);
      final dac = make(Obj.dDac);
      controller
        ..connectViaGesture(outlet(sine), inlet(dac))
        ..selectNodes({sine, dac})
        ..copySelection()
        ..pasteClipboard(container: box);
      expect(controller.nodesIn(box), isEmpty);
      expect(controller.notice.value, contains('~dac does nothing'));

      controller
        ..selectNodes({sine})
        ..copySelection()
        ..pasteClipboard(container: box);
      expect(controller.nodesIn(box), hasLength(1));
    });
  });

  group('it goes and comes back whole', () {
    test('deleting it takes its voice; undo brings all back', () {
      final v = voice();
      final src = make(Obj.dSine, args: '220');
      controller.connectViaGesture(outlet(src), inlet(v.box));
      final before = controller.graph.cables.toSet();

      controller
        ..selectNodes({v.box})
        ..deleteSelection();
      expect(controller.graph.nodes.map((n) => n.id), [src]);
      expect(gateway.instances.values.single.nodes.keys, [src.value]);

      controller.undo();
      expect(controller.nodesIn(v.box).map((n) => n.id).toSet(), {
        v.vin,
        v.sine,
        v.vout,
      });
      expect(controller.graph.cables.toSet(), before);
      expect(
        gateway.instances.values.single.nodes.values.where(
          (n) => n.container != null,
        ),
        hasLength(3),
      );
    });

    test('duplicate and paste copy its voice inside the copy', () {
      final v = voice();
      controller
        ..selectNodes({v.box})
        ..duplicateSelection();
      final copy = controller.graph.selectedNodes.single;
      expect(controller.nodesIn(copy).map((n) => n.type).toSet(), {
        Obj.dVoiceIn,
        Obj.dSine,
        Obj.dVoiceOut,
      });
      expect(
        controller.cablesWithin(
          controller.nodesIn(copy).map((n) => n.id).toSet(),
        ),
        hasLength(2),
      );

      final host = make(Obj.patcher, args: 'host');
      controller
        ..selectNodes({v.box})
        ..copySelection()
        ..pasteClipboard(container: host);
      final pasted = controller.graph.selectedNodes.single;
      expect(controller.containerOf(pasted), host);
      expect(controller.nodesIn(pasted), hasLength(3));
    });

    test('with contents it keeps its type', () {
      final v = voice();
      expect(controller.canRetype(v.box, Obj.dSine), isFalse);
      expect(controller.canRetype(make(Obj.dPoly), Obj.dSine), isTrue);
    });

    test('containment survives a dump → parse', () {
      final v = voice();
      final dump = gateway.dumpJson(controller.instanceId);
      final other = gateway.createInstance();
      gateway.parseJson(other, dump);
      final reloaded = PatcherController.bound(gateway, instanceId: other)
        ..rebuildFromInstance();
      addTearDown(reloaded.dispose);
      final box = reloaded.graph.nodes.singleWhere((n) => n.type == Obj.dPoly);
      expect(reloaded.isContainer(box.id), isTrue);
      expect(reloaded.nodesIn(box.id), hasLength(3));
      expect(box.inputs, hasLength(1));
      expect(box.outputs, hasLength(2));
      expect(reloaded.graph.cables, hasLength(2));
      expect(v.box.value, box.id.value);
    });
  });

  group('patcher-only verbs leave it alone', () {
    test('de-encapsulate skips it', () {
      final v = voice();
      controller
        ..selectNodes({v.box})
        ..deencapsulateSelection();
      expect(controller.selectedSubpatches, isEmpty);
      expect(controller.containerOf(v.sine), v.box);
    });

    test('part of a voice can be encapsulated into a patcher inside it', () {
      final v = voice();
      controller
        ..focusScope(v.box)
        ..selectNodes({v.sine});
      final group = controller.encapsulateSelection();
      expect(group, isNotNull);
      expect(controller.containerOf(group!), v.box);
      expect(controller.containerOf(v.sine), group);
      // The cut cables run through the new patcher's own pins.
      final box = controller.graph.nodeById(group)!;
      expect(box.inputs, hasLength(1));
      expect(box.outputs, hasLength(1));
    });
  });
}
