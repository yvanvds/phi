import 'package:flutter/widgets.dart' show Matrix4;
import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/patcher/patch_payload.dart';
import 'package:phi/domain/project/commands/move_entity_command.dart';
import 'package:phi/domain/project/commands/update_entity_payload_command.dart';
import 'package:phi/domain/project/entity_address.dart';
import 'package:phi/domain/project/project_command.dart';
import 'package:phi/domain/project/project_registry.dart';
import 'package:phi/domain/project/registry_kinds.dart';
import 'package:phi/engine/state/patch_bus_option.dart';
import 'package:phi/engine/state/patch_library_controller.dart';
import 'package:phi/engine/state/patch_placement_notice.dart';
import 'package:phi/engine/state/patch_reconciler.dart';
import 'package:yse/yse.dart';

import '../test_doubles/fake_patcher_gateway.dart';

/// Unit coverage for the patcher **entity strip** controller (issue #224): the
/// tree over the `patch.` namespace, opening / switching patches over the
/// reconciler's per-entity instances (no leaks), the strip affordances (new /
/// duplicate / rename / delete / group / regroup / reorder), and source
/// placement + start / stop + placement persistence — all against the fake
/// gateway.
void main() {
  EntityAddress patch(String name) =>
      EntityAddress(kind: RegistryKinds.patch, segments: [name]);
  EntityAddress patchIn(String group, String name) =>
      EntityAddress(kind: RegistryKinds.patch, segments: [group, name]);
  EntityAddress mix(String name) =>
      EntityAddress(kind: RegistryKinds.mix, segments: [name]);

  late FakePatcherGateway gateway;
  late ProjectRegistry registry;
  late PatchReconciler reconciler;
  late List<ProjectCommand> recorded;
  late List<PatchPlacementNotice> notices;

  // A resolver over a fixed bus map: an address present resolves to its channel
  // id (`null` = master), an absent one degrades (whole record `null`).
  final buses = <EntityAddress, int?>{mix('reverb'): 7, mix('master'): null};
  ({int? channelId})? resolve(EntityAddress address) =>
      buses.containsKey(address) ? (channelId: buses[address]) : null;

  List<PatchBusOption> busOptions() => [
    PatchBusOption(address: mix('master'), label: 'master'),
    PatchBusOption(address: mix('reverb'), label: 'reverb'),
  ];

  PatchLibraryController build() => PatchLibraryController(
    registry: registry,
    patches: reconciler,
    gateway: gateway,
    busOptions: busOptions,
    recordCommand: recorded.add,
  );

  setUp(() {
    gateway = FakePatcherGateway();
    registry = ProjectRegistry();
    recorded = [];
    notices = [];
    reconciler = PatchReconciler(
      gateway: gateway,
      resolveBus: resolve,
      onNotice: notices.add,
    );
  });

  tearDown(() => registry.dispose());

  group('tree', () {
    test('renders the patch namespace as an ordered forest', () {
      registry.createEntity(patch('a'), payload: PatchPayload.empty);
      registry.createGroup(
        EntityAddress(kind: RegistryKinds.patch, segments: ['fx']),
      );
      registry.createEntity(patchIn('fx', 'b'), payload: PatchPayload.empty);
      final controller = build();
      addTearDown(controller.dispose);

      final tree = controller.tree;
      expect(tree.map((n) => n.name), ['a', 'fx']);
      final group = tree.firstWhere((n) => n.isGroup);
      expect(group.children.single.name, 'b');
      expect(controller.isEmpty, isFalse);
    });
  });

  group('open / switch (no instance leaks)', () {
    test('open binds an editor to the reconciler instance', () {
      registry.createEntity(patch('a'), payload: PatchPayload.empty);
      final controller = build();
      addTearDown(controller.dispose);

      controller.open(patch('a'));

      expect(controller.openAddress, patch('a'));
      expect(
        controller.openEditor!.instanceId,
        reconciler.instanceIdOf(patch('a')),
      );
    });

    test('switching patches leaks no instances and preserves editors', () {
      registry.createEntity(patch('a'), payload: PatchPayload.empty);
      registry.createEntity(patch('b'), payload: PatchPayload.empty);
      final controller = build();
      addTearDown(controller.dispose);

      controller.open(patch('a'));
      final editorA = controller.openEditor;
      controller.open(patch('b'));
      controller.open(patch('a'));

      // Two entities → exactly two native instances, no matter how often we
      // switch: the editor binds the reconciler's instance, never mints a new one.
      expect(gateway.instances, hasLength(2));
      // The cached editor survives the round-trip (same live graph on return).
      expect(identical(controller.openEditor, editorA), isTrue);
    });

    test('openFirst finds the first patch at any depth, past empty groups '
        '(#732)', () {
      registry.createGroup(patch('empty'));
      registry.createEntity(
        EntityAddress.parse('patch.kit.drums.kick'),
        payload: PatchPayload.empty,
      );
      registry.createEntity(patch('song'), payload: PatchPayload.empty);
      final controller = build();
      addTearDown(controller.dispose);

      controller.openFirst();

      expect(
        controller.openAddress,
        EntityAddress.parse('patch.kit.drums.kick'),
      );
    });

    test('openFirst opens nothing when there are only groups', () {
      registry.createGroup(patch('empty'));
      final controller = build();
      addTearDown(controller.dispose);

      controller.openFirst();

      expect(controller.openAddress, isNull);
      expect(controller.openEditor, isNull);
    });

    test('opening a group is a no-op', () {
      registry.createGroup(
        EntityAddress(kind: RegistryKinds.patch, segments: ['fx']),
      );
      final controller = build();
      addTearDown(controller.dispose);

      controller.open(
        EntityAddress(kind: RegistryKinds.patch, segments: ['fx']),
      );

      expect(controller.openAddress, isNull);
    });
  });

  group('canvas rebuild from a loaded dump (issue #308)', () {
    // A structured, fake-parseable dump: sine → dac, one cable.
    Map<String, Object?> loadedDump() => {
      'objects': [
        {'id': 1, 'type': Obj.dSine, 'args': '440', 'x': 40.0, 'y': 60.0},
        {'id': 2, 'type': Obj.dDac, 'args': '', 'x': 240.0, 'y': 60.0},
      ],
      'cables': [
        {'from': 1, 'outlet': 0, 'to': 2, 'inlet': 0},
      ],
    };

    test('opening a patch loaded from a dump rebuilds the editor graph', () {
      registry.createEntity(
        patch('loaded'),
        payload: PatchPayload(dump: loadedDump()),
      );
      final controller = build();
      addTearDown(controller.dispose);

      controller.open(patch('loaded'));

      final editor = controller.openEditor!;
      expect(editor.graph.nodes, hasLength(2));
      expect(editor.graph.cables, hasLength(1));
    });

    test('renaming the open patch re-materialises its graph on the canvas', () {
      registry.createEntity(
        patch('loaded'),
        payload: PatchPayload(dump: loadedDump()),
      );
      final controller = build();
      addTearDown(controller.dispose);
      controller.open(patch('loaded'));
      expect(controller.openEditor!.graph.nodes, hasLength(2));

      controller.rename(patch('loaded'), 'renamed');

      // The reopened editor rebuilds from the live instance rather than showing
      // an empty canvas.
      expect(controller.openAddress, patch('renamed'));
      expect(controller.openEditor!.graph.nodes, hasLength(2));
      expect(controller.openEditor!.graph.cables, hasLength(1));
    });
  });

  group('strip affordances', () {
    test('newPatch creates an empty patch and opens it', () {
      final controller = build();
      addTearDown(controller.dispose);

      final address = controller.newPatch();

      expect(address, isNotNull);
      expect(registry.entityAt(address!), isNotNull);
      expect(controller.openAddress, address);
      expect(recorded, hasLength(1)); // journaled create
    });

    test(
      'duplicate copies the payload (dump + placement) and opens the copy',
      () {
        registry.createEntity(
          patch('src'),
          payload: PatchPayload(
            dump: const {'objects': 3},
            placement: mix('reverb'),
          ),
        );
        final controller = build();
        addTearDown(controller.dispose);

        final copy = controller.duplicate(patch('src'));

        expect(copy, isNotNull);
        expect(copy!.name, 'src_copy');
        final payload = registry.entityAt(copy)!.payload! as PatchPayload;
        expect(payload.dump, const {'objects': 3});
        expect(payload.placement, mix('reverb'));
        expect(controller.openAddress, copy);
      },
    );

    test('newGroup creates a group folder', () {
      final controller = build();
      addTearDown(controller.dispose);

      final group = controller.newGroup();

      expect(registry.groupAt(group), isNotNull);
    });

    test('rename moves the open patch and re-opens it at the new address', () {
      registry.createEntity(patch('old'), payload: PatchPayload.empty);
      final controller = build();
      addTearDown(controller.dispose);
      controller.open(patch('old'));

      controller.rename(patch('old'), 'fresh');

      expect(registry.contains(patch('old')), isFalse);
      expect(registry.contains(patch('fresh')), isTrue);
      expect(controller.openAddress, patch('fresh'));
      // The live instance goes by the new address only.
      expect(reconciler.isOpen(patch('fresh')), isTrue);
      expect(reconciler.isOpen(patch('old')), isFalse);
    });

    test(
      'delete removes the patch, tears its instance down, opens another',
      () {
        registry.createEntity(patch('a'), payload: PatchPayload.empty);
        registry.createEntity(patch('b'), payload: PatchPayload.empty);
        final controller = build();
        addTearDown(controller.dispose);
        controller.open(patch('a'));
        expect(gateway.instances, hasLength(2));

        controller.delete(patch('a'));

        expect(registry.contains(patch('a')), isFalse);
        expect(reconciler.isOpen(patch('a')), isFalse);
        expect(gateway.instances, hasLength(1)); // a's native patcher torn down
        // The open patch went away → it falls back to the remaining one.
        expect(controller.openAddress, patch('b'));
      },
    );

    test('deleting the open patch opens one in a group when no other is '
        'left (#732)', () {
      registry.createEntity(patch('a'), payload: PatchPayload.empty);
      registry.createEntity(patchIn('fx', 'b'), payload: PatchPayload.empty);
      final controller = build();
      addTearDown(controller.dispose);
      controller.open(patch('a'));

      controller.delete(patch('a'));

      expect(controller.openAddress, patchIn('fx', 'b'));
      expect(controller.openEditor, isNotNull);
    });

    test('regroup re-parents a patch under a group', () {
      registry.createEntity(patch('a'), payload: PatchPayload.empty);
      registry.createGroup(
        EntityAddress(kind: RegistryKinds.patch, segments: ['fx']),
      );
      final controller = build();
      addTearDown(controller.dispose);

      controller.regroup(
        patch('a'),
        EntityAddress(kind: RegistryKinds.patch, segments: ['fx']),
      );

      expect(registry.contains(patch('a')), isFalse);
      expect(registry.contains(patchIn('fx', 'a')), isTrue);
    });

    group('unsaved edits survive (issue #729)', () {
      final fx = patch('fx');
      final open = patchIn('fx', 'gain');
      final deep = EntityAddress.parse('patch.fx.inner.tone');
      late PatchLibraryController controller;

      void addToOpen(String type) {
        final editor = controller.openEditor!;
        editor.createObject(
          desc: editor.objectTypes().singleWhere((d) => d.type == type),
          position: Offset.zero,
        );
      }

      List<String> native(EntityAddress address) => [
        for (final object
            in gateway.enumerate(reconciler.instanceIdOf(address)!).objects)
          object.type,
      ];

      setUp(() {
        for (final address in [open, deep]) {
          registry.createEntity(address, payload: PatchPayload.empty);
        }
        registry.createGroup(patch('band'));
        controller = build();
        addTearDown(controller.dispose);
        controller.open(deep);
        addToOpen(Obj.dSine);
        controller.open(open);
        addToOpen(Obj.dDac);
      });

      test('a rename of their group, and the open patch stays open', () {
        controller.rename(fx, 'kit');

        expect(native(EntityAddress.parse('patch.kit.inner.tone')), [
          Obj.dSine,
        ]);
        expect(native(patchIn('kit', 'gain')), [Obj.dDac]);
        expect(controller.openAddress, patchIn('kit', 'gain'));
        expect(controller.openEditor!.graph.nodes.single.type, Obj.dDac);
      });

      test('a move of their group, and the open patch stays open', () {
        controller.regroup(fx, patch('band'));

        final gain = EntityAddress.parse('patch.band.fx.gain');
        expect(native(EntityAddress.parse('patch.band.fx.inner.tone')), [
          Obj.dSine,
        ]);
        expect(native(gain), [Obj.dDac]);
        expect(controller.openAddress, gain);
        expect(controller.openEditor!.graph.nodes.single.type, Obj.dDac);
      });

      test('the edits are journaled before the move that follows them', () {
        recorded.clear();
        controller.rename(fx, 'kit');

        expect(recorded.last, isA<MoveEntityCommand>());
        expect(
          recorded.whereType<UpdateEntityPayloadCommand>().map(
            (c) => c.address,
          ),
          unorderedEquals([open, deep]),
        );
      });

      test('a patch changed without an editor keeps the change', () {
        registry.createEntity(patch('played'), payload: PatchPayload.empty);
        reconciler.sync(registry);
        gateway.createObject(
          reconciler.instanceIdOf(patch('played'))!,
          Obj.dSine,
        );

        controller.rename(patch('played'), 'level');

        expect(native(patch('level')), [Obj.dSine]);
      });

      test('a rename elsewhere leaves the open patch alone', () {
        final editor = controller.openEditor;
        controller.rename(patch('band'), 'crew');

        expect(controller.openAddress, open);
        expect(controller.openEditor, same(editor));
      });
    });

    group('a renamed or moved patch plays on (issue #731)', () {
      final fx = patch('fx');
      final gain = patchIn('fx', 'gain');
      final deep = EntityAddress.parse('patch.fx.inner.tone');
      final idle = patchIn('fx', 'idle');
      late PatchLibraryController controller;

      FakeInstance native(EntityAddress address) =>
          gateway.instances[reconciler.instanceIdOf(address)!]!;

      /// Nothing was unmounted, opened or closed: no gap, nothing forgotten.
      void expectUntouched() => expect(
        gateway.calls.where(
          (c) => RegExp('ount|createInstance|disposeInstance').hasMatch(c),
        ),
        isEmpty,
      );

      setUp(() {
        for (final address in [gain, deep, idle]) {
          registry.createEntity(address, payload: PatchPayload.empty);
        }
        registry.createGroup(patch('band'));
        controller = build();
        addTearDown(controller.dispose);
        controller.open(gain);
        for (final address in [gain, deep, idle]) {
          controller.place(address, mix('reverb'));
        }
        expect(controller.start(gain), isTrue);
        expect(controller.start(deep), isTrue);
        gateway.calls.clear();
      });

      test('when it is renamed itself', () {
        controller.rename(gain, 'level');

        final level = patchIn('fx', 'level');
        expect(controller.isRunning(level), isTrue);
        expect(controller.isRunning(gain), isFalse);
        expect(controller.placementOf(level), mix('reverb'));
        expect(native(level).mountedBus, 7);
        expect(native(level).busName, 'fx.level');
        expectUntouched();
      });

      test('when it is moved out of its group', () {
        controller.regroup(gain, null);

        expect(controller.isRunning(patch('gain')), isTrue);
        expect(native(patch('gain')).busName, 'gain');
        expectUntouched();
      });

      test('when a group around it is renamed or moved, and a stopped one '
          'stays stopped', () {
        controller
          ..rename(fx, 'kit')
          ..regroup(patch('kit'), patch('band'));

        EntityAddress at(String text) => EntityAddress.parse(text);
        expect(controller.isRunning(at('patch.band.kit.gain')), isTrue);
        expect(controller.isRunning(at('patch.band.kit.inner.tone')), isTrue);
        expect(controller.isRunning(at('patch.band.kit.idle')), isFalse);
        expect(
          native(at('patch.band.kit.inner.tone')).busName,
          'band.kit.inner.tone',
        );
        expectUntouched();
      });

      test('and can be stopped and started again', () {
        controller.rename(gain, 'level');
        final level = patchIn('fx', 'level');

        controller.stop(level);
        expect(native(level).mounted, isFalse);
        expect(controller.start(level), isTrue);
        expect(native(level).mountedBus, 7);
      });

      test('and keeps its editor: undo history, selection and zoom '
          '(issue #738)', () {
        final editor = controller.openEditor!;
        final dac = editor.createObject(
          desc: editor.objectTypes().singleWhere((d) => d.type == Obj.dDac),
          position: Offset.zero,
        );
        final zoom = Matrix4.diagonal3Values(2, 2, 1);
        editor.transform.value = zoom;

        controller
          ..rename(gain, 'level')
          ..rename(fx, 'kit');

        final level = patchIn('kit', 'level');
        expect(controller.openAddress, level);
        expect(controller.openEditor, same(editor));
        expect(controller.editorFor(level), same(editor));
        expect(controller.isLive(editor), isTrue);
        expect(controller.addressOf(editor), level);
        expect(editor.graph.selectedNodes, {dac});
        expect(editor.transform.value, zoom);
        editor.undo();
        expect(editor.graph.nodes, isEmpty);
      });

      test('an editor that is not the open one is kept too (issue #738)', () {
        final editor = controller.editorFor(deep)!;

        controller.rename(fx, 'kit');

        final moved = EntityAddress.parse('patch.kit.inner.tone');
        expect(controller.openAddress, patchIn('kit', 'gain'));
        expect(controller.editorFor(moved), same(editor));
      });

      test('a rename beside it leaves the open patch and its '
          'editor alone', () {
        final editor = controller.openEditor;
        controller.rename(idle, 'rest');
        expect(controller.openAddress, gain);
        expect(controller.openEditor, same(editor));
      });

      test('a name taken over from a patch deleted behind its back has its own '
          'editor (issue #738)', () {
        controller.editorFor(idle);
        registry.remove(idle);
        reconciler.sync(registry); // as the engine does on every change
        gateway.calls.clear();
        final editor = controller.openEditor!;

        controller.rename(gain, 'idle');

        expect(controller.openAddress, idle);
        expect(controller.openEditor, same(editor));
        expect(controller.isRunning(idle), isTrue);
      });

      test('a name too long for the bus is said, and it still plays', () {
        gateway.maxInstanceNameLength = 8;
        controller.rename(gain, 'loudness');

        final loud = patchIn('fx', 'loudness');
        expect(controller.isRunning(loud), isTrue);
        expect(notices.single.patch, loud);
      });
    });

    test('reorderBefore reorders within a section', () {
      registry.createEntity(patch('a'), payload: PatchPayload.empty);
      registry.createEntity(patch('b'), payload: PatchPayload.empty);
      registry.createEntity(patch('c'), payload: PatchPayload.empty);
      final controller = build();
      addTearDown(controller.dispose);

      controller.reorderBefore(patch('c'), patch('a'));

      expect(controller.tree.map((n) => n.name), ['c', 'a', 'b']);
    });
  });

  group('source placement + start / stop', () {
    setUp(() {
      registry.createEntity(patch('src'), payload: PatchPayload.empty);
    });

    test('place records the bus in the payload (persists) and syncs', () {
      final controller = build();
      addTearDown(controller.dispose);
      controller.open(patch('src'));

      controller.place(patch('src'), mix('reverb'));

      final payload = registry.entityAt(patch('src'))!.payload! as PatchPayload;
      expect(payload.placement, mix('reverb'));
      expect(controller.placementOf(patch('src')), mix('reverb'));
      // Journaled so save/undo carry it.
      expect(recorded.whereType<ProjectCommand>(), isNotEmpty);
    });

    test('start mounts the placed source, stop unmounts it', () {
      final controller = build();
      addTearDown(controller.dispose);
      controller.open(patch('src'));
      controller.place(patch('src'), mix('reverb'));
      final id = reconciler.instanceIdOf(patch('src'));

      final started = controller.start(patch('src'));
      expect(started, isTrue);
      expect(controller.isRunning(patch('src')), isTrue);
      expect(gateway.calls, contains('mountAsSource:$id:7:1.000'));

      controller.stop(patch('src'));
      expect(controller.isRunning(patch('src')), isFalse);
      expect(gateway.calls, contains('unmountSource:$id'));
    });

    test('an unplaced patch cannot start', () {
      final controller = build();
      addTearDown(controller.dispose);
      controller.open(patch('src'));

      expect(controller.start(patch('src')), isFalse);
      expect(controller.isRunning(patch('src')), isFalse);
    });

    test('unplace clears the placement', () {
      final controller = build();
      addTearDown(controller.dispose);
      controller.open(patch('src'));
      controller.place(patch('src'), mix('reverb'));

      controller.unplace(patch('src'));

      expect(controller.placementOf(patch('src')), isNull);
      final payload = registry.entityAt(patch('src'))!.payload! as PatchPayload;
      expect(payload.placement, isNull);
    });

    test('busOptions surfaces the injected buses', () {
      final controller = build();
      addTearDown(controller.dispose);

      expect(
        controller.busOptions().map((b) => b.label),
        containsAll(['master', 'reverb']),
      );
    });
  });
}
