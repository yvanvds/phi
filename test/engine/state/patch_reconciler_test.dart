import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/patcher/patch_payload.dart';
import 'package:phi/domain/project/entity_address.dart';
import 'package:phi/domain/project/project_command.dart';
import 'package:phi/domain/project/project_registry.dart';
import 'package:phi/domain/project/registry_kinds.dart';
import 'package:phi/engine/state/patch_placement_notice.dart';
import 'package:phi/engine/state/patch_reconciler.dart';
import 'package:yse/yse.dart';

import '../test_doubles/fake_patcher_gateway.dart';

/// Engine-side `patch.` entity ↔ native instance reconciliation and the source
/// placement lifecycle (issue #220, design `docs/design/patcher.md` §3, §4, §8).
/// Exercised entirely through [FakePatcherGateway]: one native patcher per open
/// patch (its dump parsed on open), torn down on delete, placement mounted /
/// unmounted / started / stopped explicitly, dump refreshed into the payload on
/// save, and a stale placement bus degraded gracefully.
void main() {
  EntityAddress patch(String name) =>
      EntityAddress(kind: RegistryKinds.patch, segments: [name]);
  EntityAddress mix(String name) =>
      EntityAddress(kind: RegistryKinds.mix, segments: [name]);

  late FakePatcherGateway gateway;
  late List<PatchPlacementNotice> notices;

  /// A resolver over a mutable [buses] map: an address present resolves to its
  /// channel id (`null` = master), an absent one degrades (whole record `null`).
  final buses = <EntityAddress, int?>{};
  ({int? channelId})? resolve(EntityAddress address) =>
      buses.containsKey(address) ? (channelId: buses[address]) : null;

  PatchReconciler build() => PatchReconciler(
    gateway: gateway,
    resolveBus: resolve,
    onNotice: notices.add,
  );

  /// A registry holding [patches] keyed by address → payload (stored map-native,
  /// as the codec loads them).
  ProjectRegistry registryWith(Map<EntityAddress, PatchPayload> patches) {
    final registry = ProjectRegistry();
    patches.forEach((address, payload) {
      registry.createEntity(address, payload: payload);
    });
    return registry;
  }

  setUp(() {
    gateway = FakePatcherGateway();
    notices = [];
    buses.clear();
  });

  group('open / teardown', () {
    test('materialises one native patcher per patch, parsing its dump', () {
      final dump = {'objects': 2, 'cables': 1};
      final registry = registryWith({patch('swirl'): PatchPayload(dump: dump)});
      addTearDown(registry.dispose);

      build().sync(registry);

      expect(gateway.instances, hasLength(1));
      // The loaded dump was parsed into the fresh instance on open.
      expect(gateway.calls, contains('createInstance:1'));
      expect(gateway.calls.any((c) => c.startsWith('parseJson:')), isTrue);
    });

    test('keeps one instance across an unrelated re-sync (survives)', () {
      final registry = registryWith({patch('a'): PatchPayload.empty});
      addTearDown(registry.dispose);
      final reconciler = build();

      reconciler.sync(registry);
      final id = reconciler.instanceIdOf(patch('a'));
      // A second sync with the same entity must not re-create or re-parse.
      reconciler.sync(registry);

      expect(reconciler.instanceIdOf(patch('a')), id);
      expect(gateway.calls.where((c) => c.startsWith('createInstance')), [
        'createInstance:1',
      ]);
    });

    test('materialises independent instances per patch (keyed by address)', () {
      final registry = registryWith({
        patch('a'): PatchPayload.empty,
        patch('b'): PatchPayload.empty,
      });
      addTearDown(registry.dispose);
      final reconciler = build();

      reconciler.sync(registry);

      expect(reconciler.openPatches, containsAll([patch('a'), patch('b')]));
      expect(
        reconciler.instanceIdOf(patch('a')),
        isNot(reconciler.instanceIdOf(patch('b'))),
      );
    });

    test('tears the native patcher down when its entity is deleted', () {
      final registry = registryWith({patch('gone'): PatchPayload.empty});
      addTearDown(registry.dispose);
      final reconciler = build();

      reconciler.sync(registry);
      final id = reconciler.instanceIdOf(patch('gone'));
      registry.remove(patch('gone'));
      reconciler.sync(registry);

      expect(reconciler.isOpen(patch('gone')), isFalse);
      expect(gateway.calls, contains('disposeInstance:$id'));
      expect(gateway.instances, isEmpty);
    });

    test('teardown disposes every instance without touching the registry', () {
      final registry = registryWith({
        patch('a'): PatchPayload.empty,
        patch('b'): PatchPayload.empty,
      });
      addTearDown(registry.dispose);
      final reconciler = build();
      reconciler.sync(registry);

      reconciler.teardown();

      expect(reconciler.openPatches, isEmpty);
      expect(gateway.instances, isEmpty);
      // The entities are untouched — a later sync rebuilds from them.
      expect(registry.contains(patch('a')), isTrue);
    });
  });

  group('source placement lifecycle', () {
    test('a loaded, placed patch starts silent — not mounted', () {
      buses[mix('reverb')] = 7;
      final registry = registryWith({
        patch('src'): PatchPayload(placement: mix('reverb')),
      });
      addTearDown(registry.dispose);
      final reconciler = build();

      reconciler.sync(registry);

      // Placement persisted, but running state does not: no mount on open.
      expect(reconciler.placementOf(patch('src')), mix('reverb'));
      expect(reconciler.isRunning(patch('src')), isFalse);
      expect(gateway.mounted, isFalse);
    });

    test('start mounts the source on its placement bus', () {
      buses[mix('reverb')] = 7;
      final registry = registryWith({
        patch('src'): PatchPayload(placement: mix('reverb')),
      });
      addTearDown(registry.dispose);
      final reconciler = build();
      reconciler.sync(registry);
      final id = reconciler.instanceIdOf(patch('src'));

      final started = reconciler.start(patch('src'));

      expect(started, isTrue);
      expect(reconciler.isRunning(patch('src')), isTrue);
      expect(gateway.calls, contains('mountAsSource:$id:7:1.000'));
    });

    test('stop unmounts the source', () {
      buses[mix('reverb')] = 7;
      final registry = registryWith({
        patch('src'): PatchPayload(placement: mix('reverb')),
      });
      addTearDown(registry.dispose);
      final reconciler = build();
      reconciler.sync(registry);
      final id = reconciler.instanceIdOf(patch('src'));
      reconciler.start(patch('src'));

      reconciler.stop(patch('src'));

      expect(reconciler.isRunning(patch('src')), isFalse);
      expect(gateway.calls, contains('unmountSource:$id'));
      expect(gateway.mounted, isFalse);
    });

    test('a placement on master mounts with a null bus id', () {
      buses[mix('master')] = null; // master → null channel id
      final registry = registryWith({
        patch('src'): PatchPayload(placement: mix('master')),
      });
      addTearDown(registry.dispose);
      final reconciler = build();
      reconciler.sync(registry);
      final id = reconciler.instanceIdOf(patch('src'));

      reconciler.start(patch('src'));

      expect(gateway.calls, contains('mountAsSource:$id:null:1.000'));
    });

    test('an unplaced patch cannot be started', () {
      final registry = registryWith({patch('src'): PatchPayload.empty});
      addTearDown(registry.dispose);
      final reconciler = build();
      reconciler.sync(registry);

      expect(reconciler.start(patch('src')), isFalse);
      expect(gateway.mounted, isFalse);
      expect(notices, isEmpty); // unplaced is not a degradation.
    });
  });

  group('graceful degradation of a stale placement bus', () {
    test('start on an unknown bus stays unplaced and surfaces a notice', () {
      // The placement names a bus that is not in the live mix (buses empty).
      final registry = registryWith({
        patch('src'): PatchPayload(placement: mix('ghost')),
      });
      addTearDown(registry.dispose);
      final reconciler = build();
      reconciler.sync(registry);

      final started = reconciler.start(patch('src'));

      expect(started, isFalse);
      expect(reconciler.isRunning(patch('src')), isFalse);
      expect(gateway.mounted, isFalse);
      expect(notices, hasLength(1));
      expect(notices.single.patch, patch('src'));
      expect(notices.single.bus, mix('ghost'));
    });

    test('a bus that vanishes while running is unmounted + surfaced', () {
      buses[mix('reverb')] = 7;
      final registry = registryWith({
        patch('src'): PatchPayload(placement: mix('reverb')),
      });
      addTearDown(registry.dispose);
      final reconciler = build();
      reconciler.sync(registry);
      final id = reconciler.instanceIdOf(patch('src'));
      reconciler.start(patch('src'));
      expect(reconciler.isRunning(patch('src')), isTrue);

      // The bus is removed from the live mix, then the registry re-syncs.
      buses.remove(mix('reverb'));
      reconciler.sync(registry);

      expect(reconciler.isRunning(patch('src')), isFalse);
      expect(gateway.calls, contains('unmountSource:$id'));
      expect(notices, hasLength(1));
      expect(notices.single.bus, mix('reverb'));
    });

    test('a running source re-mounts when its bus channel id changes', () {
      buses[mix('reverb')] = 7;
      final registry = registryWith({
        patch('src'): PatchPayload(placement: mix('reverb')),
      });
      addTearDown(registry.dispose);
      final reconciler = build();
      reconciler.sync(registry);
      final id = reconciler.instanceIdOf(patch('src'));
      reconciler.start(patch('src'));

      // The bus was rebuilt with a new gateway channel id; a re-sync follows it.
      buses[mix('reverb')] = 9;
      reconciler.sync(registry);

      expect(reconciler.isRunning(patch('src')), isTrue);
      expect(gateway.calls, contains('mountAsSource:$id:9:1.000'));
      expect(notices, isEmpty);
    });
  });

  group('dump-to-payload on save', () {
    test('flush refreshes the entity payload from the live dump', () {
      final registry = registryWith({
        patch('p'): PatchPayload(placement: mix('reverb')),
      });
      addTearDown(registry.dispose);
      final reconciler = build();
      reconciler.sync(registry);
      final id = reconciler.instanceIdOf(patch('p'))!;

      // Edit the live native graph (two objects added).
      gateway.createObject(id, Obj.dSine);
      gateway.createObject(id, Obj.dDac);

      final recorded = <ProjectCommand>[];
      reconciler.flushToPayloads(registry, recorded.add);

      final payload = registry.entityAt(patch('p'))!.payload! as PatchPayload;
      // The fake dumps a structured, re-parseable graph: two objects, no cables.
      expect(payload.dump, hasLength(2));
      // Placement is carried through untouched by the dump refresh.
      expect(payload.placement, mix('reverb'));
      // The refresh is recorded so it dirty-tracks + journals like any edit.
      expect(recorded, hasLength(1));
    });

    test('flush writes nothing for a patch whose dump is unchanged', () {
      final registry = registryWith({patch('p'): PatchPayload.empty});
      addTearDown(registry.dispose);
      final reconciler = build();
      reconciler.sync(registry);
      final id = reconciler.instanceIdOf(patch('p'))!;
      gateway.createObject(id, Obj.dSine);

      final recorded = <ProjectCommand>[];
      reconciler.flushToPayloads(registry, recorded.add); // first: 1 object
      reconciler.flushToPayloads(registry, recorded.add); // second: no change

      expect(recorded, hasLength(1));
    });

    test('an edit round-trips: flush → reload parses the refreshed dump', () {
      final registry = registryWith({patch('p'): PatchPayload.empty});
      addTearDown(registry.dispose);
      final reconciler = build();
      reconciler.sync(registry);
      final id = reconciler.instanceIdOf(patch('p'))!;
      gateway.createObject(id, Obj.dSine);
      reconciler.flushToPayloads(registry, (_) {});

      // Simulate a reload: a fresh gateway + reconciler over the saved registry.
      final reloadedGateway = FakePatcherGateway();
      final reloaded = PatchReconciler(
        gateway: reloadedGateway,
        resolveBus: resolve,
        onNotice: notices.add,
      );
      reloaded.sync(registry);

      // On open, the reconciler hands the entity payload's (refreshed) dump to
      // parseJson — so a reload runs the edited patch, not the seed. The fake logs
      // only the content length, so assert against the exact re-encoded dump.
      final reloadedDump =
          (registry.entityAt(patch('p'))!.payload! as PatchPayload).dump;
      expect(reloaded.isOpen(patch('p')), isTrue);
      expect(
        reloadedGateway.calls,
        contains('parseJson:${jsonEncode(reloadedDump).length}'),
      );
    });
  });

  group('engine-direct bus name (issue #318)', () {
    test('names each open patcher by its kind-stripped address', () {
      final registry = registryWith({patch('swirl'): PatchPayload.empty});
      addTearDown(registry.dispose);
      final reconciler = build();

      reconciler.sync(registry);

      final id = reconciler.instanceIdOf(patch('swirl'))!;
      // The native instance registers under the kind-stripped address, so a
      // publish to patcher.swirl.<slot> reaches it engine-direct.
      expect(gateway.instances[id]!.busName, 'swirl');
      expect(gateway.deliverToPatcherBus('patcher.swirl.0', 1), isTrue);
    });

    test('a grouped patch is named by its full dotted path', () {
      final grouped = EntityAddress(
        kind: RegistryKinds.patch,
        segments: ['fx', 'swirl'],
      );
      final registry = registryWith({grouped: PatchPayload.empty});
      addTearDown(registry.dispose);
      final reconciler = build();

      reconciler.sync(registry);

      final id = reconciler.instanceIdOf(grouped)!;
      // patch.fx.swirl → bus name fx.swirl → patcher.fx.swirl.<slot>.
      expect(gateway.instances[id]!.busName, 'fx.swirl');
      expect(gateway.deliverToPatcherBus('patcher.fx.swirl.2', 5), isTrue);
    });

    test(
      'a patch gone and another added is a new instance under its own name',
      () {
        final reconciler = build();

        final before = registryWith({patch('swirl'): PatchPayload.empty});
        addTearDown(before.dispose);
        reconciler.sync(before);
        final oldId = reconciler.instanceIdOf(patch('swirl'))!;
        expect(gateway.instances[oldId]!.busName, 'swirl');

        // How a move made outside `following` reads.
        final after = registryWith({patch('whirl'): PatchPayload.empty});
        addTearDown(after.dispose);
        reconciler.sync(after);

        expect(reconciler.isOpen(patch('swirl')), isFalse);
        final newId = reconciler.instanceIdOf(patch('whirl'))!;
        expect(gateway.instances[newId]!.busName, 'whirl');
        // The old bus name no longer resolves; the new one does.
        expect(gateway.deliverToPatcherBus('patcher.swirl.0', 1), isFalse);
        expect(gateway.deliverToPatcherBus('patcher.whirl.0', 1), isTrue);
      },
    );

    test('a move made in following() keeps the instance and renames it '
        '(issue #731)', () {
      final reconciler = build();
      final registry = registryWith({patch('swirl'): PatchPayload.empty});
      addTearDown(registry.dispose);
      reconciler.sync(registry);
      final id = reconciler.instanceIdOf(patch('swirl'));

      reconciler.following(patch('swirl'), patch('whirl'), () {
        // A sync before the registry has moved changes nothing.
        reconciler.sync(registry);
        expect(reconciler.instanceIdOf(patch('swirl')), id);
        registry.move(patch('swirl'), patch('whirl'));
        reconciler.sync(registry);
      });

      expect(reconciler.isOpen(patch('swirl')), isFalse);
      expect(reconciler.instanceIdOf(patch('whirl')), id);
      expect(gateway.deliverToPatcherBus('patcher.swirl.0', 1), isFalse);
      expect(gateway.deliverToPatcherBus('patcher.whirl.0', 1), isTrue);
    });
  });

  group('over-long bus name (issue #452)', () {
    // Two valid segments (each well inside NameValidator.maxLength) whose
    // dotted path overruns the engine's patcher-name cap.
    final long = EntityAddress(
      kind: RegistryKinds.patch,
      segments: ['a' * 30, 'b' * (Patcher.maxNameLength - 30)],
    );

    test('surfaces a notice instead of going silently unreachable', () {
      final registry = registryWith({long: PatchPayload.empty});
      addTearDown(registry.dispose);

      build().sync(registry);

      final name = long.segments.join('.');
      expect(name.length, Patcher.maxNameLength + 1);
      // The patch still opens (it sounds), but nothing reaches it by name…
      expect(gateway.instances, hasLength(1));
      expect(gateway.deliverToPatcherBus('patcher.$name.0', 1), isFalse);
      // …and the user is told so, naming the patch and the limit.
      expect(notices, hasLength(1));
      final notice = notices.single;
      expect(notice.patch, long);
      expect(notice.bus, isNull);
      expect(notice.message, contains(long.format()));
      expect(notice.message, contains('${Patcher.maxNameLength}'));
    });

    test('warns once per open, not on every re-sync', () {
      final registry = registryWith({long: PatchPayload.empty});
      addTearDown(registry.dispose);
      final reconciler = build();

      reconciler
        ..sync(registry)
        ..sync(registry);

      expect(notices, hasLength(1));
    });

    test('warns again when a restart re-opens the patch', () {
      final registry = registryWith({long: PatchPayload.empty});
      addTearDown(registry.dispose);
      final reconciler = build()..sync(registry);

      // An audio-session restart tears every patcher down and rebuilds it.
      reconciler
        ..teardown()
        ..sync(registry);

      expect(notices, hasLength(2));
    });

    test('a name exactly at the limit stays addressable and quiet', () {
      final atLimit = EntityAddress(
        kind: RegistryKinds.patch,
        segments: ['c' * Patcher.maxNameLength],
      );
      final registry = registryWith({atLimit: PatchPayload.empty});
      addTearDown(registry.dispose);

      build().sync(registry);

      final name = atLimit.segments.single;
      expect(gateway.deliverToPatcherBus('patcher.$name.0', 1), isTrue);
      expect(notices, isEmpty);
    });
  });
}
