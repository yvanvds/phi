import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/fx/fx_definition.dart';
import 'package:phi/domain/fx/fx_kind.dart';
import 'package:phi/domain/project/entity_address.dart';
import 'package:phi/domain/project/project_registry.dart';
import 'package:phi/domain/tracks/devices/effect_device.dart';
import 'package:phi/domain/tracks/track.dart';
import 'package:phi/engine/bridge/no_op_registry_mirror.dart';
import 'package:phi/engine/bridge/registry_mirror_binder.dart';

import '../test_doubles/recording_registry_mirror.dart';

/// The binder is the adapter that proves "registry lifecycle events reach the
/// mirror" (issue #125): it forwards each event and classifies a move into a
/// rename (same parent group) or a regroup (new parent).
void main() {
  EntityAddress addr(String dotted) => EntityAddress.parse(dotted);

  late RecordingRegistryMirror spy;
  late RegistryMirrorBinder binder;
  late ProjectRegistry registry;

  setUp(() {
    spy = RecordingRegistryMirror();
    binder = RegistryMirrorBinder(spy);
    registry = ProjectRegistry();
    addTearDown(binder.dispose);
    addTearDown(registry.dispose);
  });

  test('create reaches the mirror as onCreate', () async {
    binder.bind(registry);

    registry.createEntity(addr('clip.lead'));
    await pumpEventQueue();

    expect(spy.creates, [addr('clip.lead')]);
    expect(binder.boundRegistry, same(registry));
  });

  test('delete reaches the mirror as onDelete', () async {
    binder.bind(registry);
    registry.createEntity(addr('clip.lead'));
    await pumpEventQueue();

    registry.remove(addr('clip.lead'));
    await pumpEventQueue();

    expect(spy.deletes, [addr('clip.lead')]);
  });

  test('a same-group move is classified as a rename', () async {
    binder.bind(registry);
    registry.createEntity(addr('clip.lead'));
    await pumpEventQueue();

    registry.move(addr('clip.lead'), addr('clip.melody'));
    await pumpEventQueue();

    expect(spy.renames, [(addr('clip.lead'), addr('clip.melody'))]);
    expect(spy.regroups, isEmpty);
  });

  test('a nested same-group rename is still a rename', () async {
    binder.bind(registry);
    registry.createEntity(addr('clip.solos.lead'));
    await pumpEventQueue();

    registry.move(addr('clip.solos.lead'), addr('clip.solos.melody'));
    await pumpEventQueue();

    expect(spy.renames, [(addr('clip.solos.lead'), addr('clip.solos.melody'))]);
    expect(spy.regroups, isEmpty);
  });

  test('a move to a new parent group is classified as a regroup', () async {
    binder.bind(registry);
    registry.createEntity(addr('clip.lead'));
    registry.createGroup(addr('clip.solos'));
    await pumpEventQueue();

    registry.move(addr('clip.lead'), addr('clip.solos.lead'));
    await pumpEventQueue();

    expect(spy.regroups, [(addr('clip.lead'), addr('clip.solos.lead'))]);
    expect(spy.renames, isEmpty);
  });

  test('rebinding a new registry stops forwarding the old one', () async {
    final other = ProjectRegistry();
    addTearDown(other.dispose);

    binder.bind(registry);
    binder.bind(other);
    expect(binder.boundRegistry, same(other));

    // The abandoned registry no longer reaches the mirror...
    registry.createEntity(addr('clip.stale'));
    await pumpEventQueue();
    expect(spy.creates, isEmpty);

    // ...while the newly bound one does.
    other.createEntity(addr('clip.fresh'));
    await pumpEventQueue();
    expect(spy.creates, [addr('clip.fresh')]);
  });

  test(
    'binding the same registry twice is a no-op (no double delivery)',
    () async {
      binder.bind(registry);
      binder.bind(registry);

      registry.createEntity(addr('clip.lead'));
      await pumpEventQueue();

      expect(spy.creates, [addr('clip.lead')]);
    },
  );

  test('resync full-syncs every node across kinds, parents first', () async {
    binder.bind(registry);
    registry.createEntity(addr('clip.drums.intro_fill'));
    registry.createEntity(addr('voice.bells'));
    await pumpEventQueue();

    binder.resync();

    // One full sync, listing the group before its child and covering both kinds.
    expect(spy.fullSyncs, hasLength(1));
    expect(spy.fullSyncs.single, [
      addr('clip.drums'),
      addr('clip.drums.intro_fill'),
      addr('voice.bells'),
    ]);
  });

  test('resync before any bind is a no-op', () async {
    binder.resync();
    expect(spy.fullSyncs, isEmpty);
  });

  test('resync after dispose is a no-op', () async {
    binder.bind(registry);
    registry.createEntity(addr('clip.lead'));
    await pumpEventQueue();
    binder.dispose();

    binder.resync();

    expect(spy.fullSyncs, isEmpty);
  });

  test('dispose detaches: later events do not reach the mirror', () async {
    binder.bind(registry);
    binder.dispose();
    expect(binder.boundRegistry, isNull);

    registry.createEntity(addr('clip.lead'));
    await pumpEventQueue();

    expect(spy.creates, isEmpty);
  });

  test(
    'NoOpRegistryMirror drops every notification without throwing',
    () async {
      final noop = RegistryMirrorBinder(const NoOpRegistryMirror());
      addTearDown(noop.dispose);
      noop.bind(registry);

      registry.createEntity(addr('clip.lead'));
      registry.move(addr('clip.lead'), addr('clip.melody'));
      registry.remove(addr('clip.melody'));
      noop.resync();

      await expectLater(pumpEventQueue(), completes);
    },
  );

  group('tracks', () {
    final bass = addr('track.bass');
    const filter = FxDefinition(kind: FxKind.lowpass);

    Future<void> after(void Function() change) async {
      spy.tracks.clear();
      change();
      await pumpEventQueue();
    }

    setUp(() async {
      binder.bind(registry);
      registry.createEntity(
        bass,
        payload: Track(effects: [EffectDevice(filter, name: 'filter')]),
      );
      await pumpEventQueue();
    });

    List<EntityAddress> pushed() => [
      for (final (address, _, _) in spy.tracks) address,
    ];

    test('a new one is pushed with what is on it, after its address', () {
      final (address, outline, renamed) = spy.tracks.single;
      expect(address, bass);
      expect(outline.devices.keys, ['filter']);
      expect(renamed, isEmpty);
    });

    test('an edit is pushed once, and nothing when it does not show', () async {
      await after(() {
        for (final volume in [0.6, 0.5]) {
          registry.updateEntityPayload(bass, Track(volume: volume));
        }
      });
      expect(spy.tracks.single.$2.volume, 0.5);

      await after(
        () => registry.updateEntityPayload(
          bass,
          Track(volume: 0.5, color: 'voice3'),
        ),
      );
      expect(spy.tracks, isEmpty);
    });

    test('a renamed device is pushed as such', () async {
      await after(
        () => registry.updateEntityPayload(
          bass,
          Track(effects: [EffectDevice(filter, name: 'tone')]),
        ),
      );
      expect(spy.tracks.single.$3, {'filter': 'tone'});
    });

    test(
      'a renamed track is not pushed again, and is still followed',
      () async {
        final low = addr('track.low');
        await after(() => registry.move(bass, low));
        expect(spy.tracks, isEmpty);
        await after(() => registry.updateEntityPayload(low, Track()));
        expect(pushed(), [low]);
      },
    );

    test('a new track that takes over a name ends up right', () async {
      await after(() {
        registry
          ..move(bass, addr('track.low'))
          ..createEntity(bass, payload: Track(volume: 0.3));
      });
      final last = {
        for (final (address, outline, _) in spy.tracks) address: outline,
      };
      expect(last[bass]!.volume, 0.3);
      expect(last[addr('track.low')]?.devices.keys, ['filter']);
    });

    test('a group made on the way is pushed too', () async {
      await after(() => registry.move(bass, addr('track.low.bass')));
      expect(pushed(), [addr('track.low')]);
      await after(() => registry.remove(addr('track.low')));
      expect(spy.tracks, isEmpty);
    });

    test('a full sync pushes every track after the names', () {
      spy.tracks.clear();
      binder.resync();
      expect(pushed(), [bass]);
      expect(spy.fullSyncs, hasLength(1));
    });

    test('a fader is pushed when it moved, and only then', () async {
      binder.syncVolume(bass, Track().volume);
      expect(spy.volumes, isEmpty, reason: 'the saved volume');
      binder
        ..syncVolume(bass, 0.4)
        ..syncVolume(bass, 0.4);
      expect(spy.volumes, [(bass, 0.4)]);

      // The mirror keeps it through another edit, and drops it for a new volume.
      await after(
        () => registry.updateEntityPayload(bass, Track(slots: const [null])),
      );
      binder.syncVolume(bass, 0.4);
      await after(() => registry.updateEntityPayload(bass, Track(volume: 0.6)));
      binder.syncVolume(bass, 0.6);
      expect(spy.volumes, hasLength(1));
    });

    test('a volume from code is not pushed back', () {
      binder
        ..syncVolume(bass, 0.4)
        ..volumeFromCode(bass, 0.7)
        ..syncVolume(bass, 0.7);
      expect(spy.volumes, [(bass, 0.4)]);
      binder.syncVolume(bass, 0.4);
      expect(spy.volumes, [(bass, 0.4), (bass, 0.4)]);
    });

    test('a fader waits until the mirror has heard of the track', () async {
      final low = addr('track.low');
      registry.move(bass, low);
      binder.syncVolume(low, 0.4);
      expect(spy.volumes, isEmpty);
      await pumpEventQueue();
      binder.syncVolume(low, 0.4);
      expect(spy.volumes, [(low, 0.4)]);
    });

    test('another project is not compared with this one', () async {
      final other = ProjectRegistry()..createEntity(bass, payload: Track());
      addTearDown(other.dispose);
      await after(() => binder.bind(other));
      expect(spy.tracks, isEmpty);
      binder.resync();
      expect(spy.tracks.single.$3, isEmpty);
    });
  });
}
