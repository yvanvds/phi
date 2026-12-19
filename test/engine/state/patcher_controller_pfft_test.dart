import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/patcher/patch_node_id.dart';
import 'package:phi/domain/patcher/patch_port.dart';
import 'package:phi/domain/patcher/patch_port_id.dart';
import 'package:phi/engine/bridge/patch_connect_result.dart';
import 'package:phi/engine/bridge/patch_object_descriptor.dart';
import 'package:phi/engine/state/patcher_controller.dart';
import 'package:yse/yse.dart';

import '../test_doubles/fake_patcher_gateway.dart';

/// A `~pfft` in the editor (issue #608): a box that holds objects like a
/// `patcher` — opened, filled, deleted, copied and undone with its contents —
/// but whose pins are its own arguments, so the boundary objects that give a
/// `patcher` its pins have no place inside it.
void main() {
  late FakePatcherGateway gateway;
  late PatcherController controller;

  PatchObjectDescriptor spectral(String type, String description) =>
      PatchObjectDescriptor(
        type: type,
        description: description,
        category: PatchObjectCategory.spectral,
        isDsp: true,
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
        spectral(Obj.dPfft, 'a subpatch run once per spectral frame'),
        spectral(Obj.dFftin, 'the spectrum of a ~pfft inlet'),
        spectral(Obj.dFftout, 'the spectrum of a ~pfft outlet'),
        spectral(Obj.dPoly, 'voices'),
      ];
    controller = PatcherController(gateway);
  });

  tearDown(() => controller.dispose());

  /// A `~pfft fx 1024 4` holding `~fftin 0` → `~fftout 0`, real and imaginary.
  ({PatchNodeId box, PatchNodeId fftin, PatchNodeId fftout}) passThrough() {
    final box = make(Obj.dPfft, args: 'fx 1024 4', at: const Offset(100, 100));
    final i = make(Obj.dFftin, args: '0', inside: box);
    final o = make(Obj.dFftout, args: '0', inside: box);
    controller
      ..connectViaGesture(outlet(i), inlet(o))
      ..connectViaGesture(outlet(i, 1), inlet(o, 1));
    return (box: box, fftin: i, fftout: o);
  }

  group('a box that holds objects', () {
    test('is a container, but not a patcher subpatch', () {
      final box = make(Obj.dPfft, args: 'fx 1024 4');
      expect(controller.isContainer(box), isTrue);
      expect(controller.isSubpatch(box), isFalse);
      expect(controller.abstractionOf(box), isNull);
      final patcher = make(Obj.patcher);
      expect(controller.isContainer(patcher), isTrue);
      expect(controller.isContainer(make(Obj.dSine)), isFalse);
    });

    test('objects made in it are put inside it, natively too', () {
      final p = passThrough();
      expect(controller.nodesIn(p.box).map((n) => n.id), [p.fftin, p.fftout]);
      final inst = gateway.instances.values.single;
      expect(inst.nodes[p.fftin.value]!.container, p.box.value);
      expect(inst.nodes[p.fftout.value]!.container, p.box.value);
      expect(controller.graph.cables, hasLength(2));
    });

    test('its window is titled by its name, or its type when unnamed', () {
      final p = passThrough();
      expect(controller.subpatchNameOf(p.box), 'fx');
      expect(controller.scopeTitle(p.box), 'fx');
      final unnamed = make(Obj.dPfft);
      expect(controller.scopeTitle(unnamed), '~pfft');
      final host = make(Obj.patcher, args: 'host');
      final inner = make(Obj.dPfft, args: 'ring 512', inside: host);
      expect(controller.scopeTitle(inner), 'host › ring');
    });
  });

  group('its pins are its arguments', () {
    test('~fftin and ~fftout inside change nothing on the box', () {
      final box = make(Obj.dPfft, args: 'fx 1024 4 0 0 2 1');
      final shape = (
        controller.graph.nodeById(box)!.inputs.length,
        controller.graph.nodeById(box)!.outputs.length,
      );
      expect(shape, (2, 1));
      make(Obj.dFftin, args: '0', inside: box);
      make(Obj.dFftin, args: '1', inside: box);
      make(Obj.dFftout, args: '0', inside: box);
      expect(controller.graph.nodeById(box)!.inputs, hasLength(2));
      expect(controller.graph.nodeById(box)!.outputs, hasLength(1));
    });

    test('a cable to its pin stays on the box itself', () {
      final p = passThrough();
      final src = make(Obj.dSine, args: '440');
      final dac = make(Obj.dDac);
      expect(
        controller.connectViaGesture(outlet(src), inlet(p.box)),
        PatchConnectResult.ok,
      );
      expect(
        controller.connectViaGesture(outlet(p.box), inlet(dac)),
        PatchConnectResult.ok,
      );
      expect(controller.resolvePin(inlet(p.box)), inlet(p.box));
      final into = controller.graph.cables.singleWhere(
        (c) => c.source.nodeId == src,
      );
      expect(into.target, inlet(p.box));
      expect(controller.displayPort(into.target), inlet(p.box));
      expect(
        gateway.calls,
        contains('connect:${src.value}:0->${p.box.value}:0'),
      );
    });

    test('changing its arguments reshapes it; contents stay', () {
      final p = passThrough();
      controller.applyParams(p.box, 'fx 1024 4 0 0 2 2');
      final box = controller.graph.nodeById(p.box)!;
      expect(box.inputs, hasLength(2));
      expect(box.outputs, hasLength(2));
      expect(controller.nodesIn(p.box), hasLength(2));
    });
  });

  group('what goes inside', () {
    for (final type in [Obj.gInlet, Obj.dInlet, Obj.gOutlet, Obj.dOutlet]) {
      test('$type is refused, and said', () {
        final box = make(Obj.dPfft, args: 'fx');
        final said = <String?>[];
        controller.notice.addListener(() => said.add(controller.notice.value));
        expect(tryMake(type, args: '0', inside: box), isNull);
        expect(controller.nodesIn(box), isEmpty);
        expect(
          said.last,
          '$type does nothing in a ~pfft · use ~fftin / ~fftout',
        );
        expect(controller.graph.nodeById(box)!.inputs, hasLength(1));
      });
    }

    test('a patcher inside it keeps boundary objects as its own pins', () {
      final box = make(Obj.dPfft, args: 'fx');
      final group = make(Obj.patcher, args: 'g', inside: box);
      expect(tryMake(Obj.dInlet, args: '0', inside: group), isNotNull);
      expect(controller.graph.nodeById(group)!.inputs, hasLength(1));
    });

    test('a ~poly is refused at any depth', () {
      final box = make(Obj.dPfft, args: 'fx');
      final group = make(Obj.patcher, args: 'g', inside: box);
      expect(tryMake(Obj.dPoly, inside: box), isNull);
      expect(tryMake(Obj.dPoly, inside: group), isNull);
      expect(tryMake(Obj.dPoly), isNotNull, reason: 'fine at the top level');
    });

    test('an object inside cannot be retyped into a boundary object', () {
      final p = passThrough();
      expect(
        controller.applyBoxEdit(p.fftin, desc: desc(Obj.dInlet), args: '0'),
        0,
      );
      expect(controller.graph.nodeById(p.fftin)!.type, Obj.dFftin);
      expect(controller.notice.value, contains('does nothing in a ~pfft'));
    });

    test('a paste holding a boundary object is refused whole', () {
      final sub = make(Obj.patcher);
      final i = make(Obj.dInlet, args: '0', inside: sub);
      final s = make(Obj.dSine, inside: sub);
      final box = make(Obj.dPfft, args: 'fx');
      controller
        ..selectNodes({i, s})
        ..copySelection()
        ..pasteClipboard(container: box);
      expect(controller.nodesIn(box), isEmpty);
      expect(controller.notice.value, contains('does nothing in a ~pfft'));

      // The whole patcher pastes: its inlet is its own pin there.
      controller
        ..selectNodes({sub})
        ..copySelection()
        ..pasteClipboard(container: box);
      expect(controller.nodesIn(box), hasLength(1));
    });
  });

  group('it goes and comes back whole', () {
    test('deleting it takes its contents; undo brings all back', () {
      final p = passThrough();
      final src = make(Obj.dSine, args: '220');
      controller.connectViaGesture(outlet(src), inlet(p.box));
      final before = controller.graph.cables.toSet();

      controller
        ..selectNodes({p.box})
        ..deleteSelection();
      expect(controller.graph.nodes.map((n) => n.id), [src]);
      expect(gateway.instances.values.single.nodes.keys, [src.value]);

      controller.undo();
      expect(controller.nodesIn(p.box).map((n) => n.id).toSet(), {
        p.fftin,
        p.fftout,
      });
      expect(controller.graph.cables.toSet(), before);
      // Natively back inside the box too: everything but the outer sine.
      expect(
        gateway.instances.values.single.nodes.values.where(
          (n) => n.container != null,
        ),
        hasLength(2),
      );
    });

    test('duplicate and paste copy its contents inside the copy', () {
      final p = passThrough();
      controller
        ..selectNodes({p.box})
        ..duplicateSelection();
      final copy = controller.graph.selectedNodes.single;
      expect(controller.nodesIn(copy).map((n) => n.type).toSet(), {
        Obj.dFftin,
        Obj.dFftout,
      });
      expect(
        controller.cablesWithin(
          controller.nodesIn(copy).map((n) => n.id).toSet(),
        ),
        hasLength(2),
      );

      final host = make(Obj.patcher, args: 'host');
      controller
        ..selectNodes({p.box})
        ..copySelection()
        ..pasteClipboard(container: host);
      final pasted = controller.graph.selectedNodes.single;
      expect(controller.containerOf(pasted), host);
      expect(controller.nodesIn(pasted), hasLength(2));
    });

    test('with contents it keeps its type', () {
      final p = passThrough();
      expect(controller.canRetype(p.box, Obj.dSine), isFalse);
      expect(controller.canRetype(make(Obj.dPfft), Obj.dSine), isTrue);
    });

    test('containment survives a dump → parse', () {
      final p = passThrough();
      final dump = gateway.dumpJson(controller.instanceId);
      final other = gateway.createInstance();
      gateway.parseJson(other, dump);
      final reloaded = PatcherController.bound(gateway, instanceId: other)
        ..rebuildFromInstance();
      addTearDown(reloaded.dispose);
      final box = reloaded.graph.nodes.singleWhere((n) => n.type == Obj.dPfft);
      expect(reloaded.isContainer(box.id), isTrue);
      expect(reloaded.nodesIn(box.id), hasLength(2));
      expect(box.inputs, hasLength(1));
      expect(reloaded.graph.cables, hasLength(2));
      expect(p.box.value, box.id.value);
    });
  });

  group('patcher-only verbs leave it alone', () {
    test('de-encapsulate skips it', () {
      final p = passThrough();
      controller
        ..selectNodes({p.box})
        ..deencapsulateSelection();
      expect(controller.selectedSubpatches, isEmpty);
      expect(controller.containerOf(p.fftin), p.box);
    });

    test('its contents can be encapsulated into a patcher inside it', () {
      final p = passThrough();
      controller
        ..focusScope(p.box)
        ..selectNodes({p.fftin});
      final group = controller.encapsulateSelection();
      expect(group, isNotNull);
      expect(controller.containerOf(group!), p.box);
      expect(controller.containerOf(p.fftin), group);
      // The cut cables run out through the new patcher's own outlets.
      expect(controller.graph.nodeById(group)!.outputs, isNotEmpty);
    });
  });
}
