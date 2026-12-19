import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/project/commands/create_entity_command.dart';
import 'package:phi/domain/project/commands/create_group_command.dart';
import 'package:phi/domain/project/commands/move_entity_command.dart';
import 'package:phi/domain/project/commands/update_entity_payload_command.dart';
import 'package:phi/domain/project/commands/update_group_payload_command.dart';
import 'package:phi/domain/project/entity_address.dart';
import 'package:phi/domain/project/project_command.dart';
import 'package:phi/domain/project/project_registry.dart';
import 'package:phi/domain/project/recovery/registry_command_codec.dart';
import 'package:phi/domain/project/store/project_manifest.dart';
import 'package:phi/domain/project/store/project_snapshot.dart';
import 'package:phi/domain/project/store/registry_codecs.dart';
import 'package:phi/domain/tracks/device_preset.dart';
import 'package:phi/domain/tracks/return_track.dart';
import 'package:phi/domain/tracks/track.dart';
import 'package:phi/domain/tracks/track_group.dart';

import '../../tracks/track_fixtures.dart';
import '../test_doubles/fake_project_store.dart';

/// Tracks in a project (issue #682): saved, reloaded, renamed around, deleted
/// from under, and replayed after a crash.
void main() {
  final lead = addr('track.band.lead');
  final band = addr('track.band');
  final verb = addr('track.verb');
  final preset = addr('preset.rack');

  ProjectRegistry build() {
    final registry = ProjectRegistry();
    for (final target in [
      'clip.intro',
      'domain.drum',
      'patch.grain',
      'state.bridge',
    ]) {
      registry.createEntity(addr(target));
    }
    final full = fullTrack();
    registry.createEntity(verb, payload: ReturnTrack(volume: 0.5));
    registry.createGroup(
      band,
      payload: TrackGroup(sends: full.sends, soloed: true),
    );
    registry.createEntity(lead, payload: full);
    registry.createEntity(preset, payload: DevicePreset(nestedRack()));
    return registry;
  }

  Future<ProjectRegistry> reload(ProjectRegistry registry) async {
    final store = FakeProjectStore(
      // The targets above carry no payload, so only these kinds need codecs.
      codecs: typedPayloadCodecs,
      groupPayloadKinds: defaultGroupPayloadKinds(),
    );
    await store.save(
      ProjectSnapshot(
        manifest: const ProjectManifest(
          name: 'set',
          tempo: 120,
          sceneName: 'intro',
        ),
        registry: registry,
      ),
    );
    final loaded = (await store.load()).registry;
    addTearDown(loaded.dispose);
    return loaded;
  }

  void expectSame(ProjectRegistry actual, ProjectRegistry expected) {
    for (final address in [lead, verb, preset]) {
      expect(
        actual.entityAt(address)!.payload,
        expected.entityAt(address)!.payload,
      );
    }
    expect(actual.groupAt(band)!.payload, expected.groupAt(band)!.payload);
  }

  test('the store knows both kinds, and that track groups have a payload', () {
    expect(
      defaultEntityCodecs().keys,
      containsAll(<String>['track', 'preset']),
    );
    expect(defaultGroupPayloadKinds(), contains('track'));
  });

  test('every payload is unchanged after save and reload', () async {
    final registry = build();
    addTearDown(registry.dispose);
    expectSame(await reload(registry), registry);
  });

  test('renaming a target updates every user, also after a reload', () async {
    final registry = build();
    addTearDown(registry.dispose);
    for (final tree in [registry, await reload(registry)]) {
      final users = <EntityAddress, Set<EntityAddress>>{
        addr('clip.intro'): {lead},
        addr('domain.drum'): {lead},
        addr('patch.grain'): {lead},
        addr('state.bridge'): {lead, preset},
        verb: {lead, band},
      };
      users.forEach((target, expected) {
        expect(tree.impactOfRemoving(target).referrers.toSet(), expected);
        final renamed = addr('${target.kind}.renamed');
        final move = MoveEntityCommand(tree, target, renamed)..apply();
        expect(tree.referrersOf(renamed), expected);
        expect(
          jsonEncode(tree.entityAt(lead)!.payload),
          allOf(contains('$renamed'), isNot(contains('"$target"'))),
        );
        move.revert();
        expect(tree.entityAt(lead)!.payload, fullTrack());
      });
    }
  });

  test('a track with no such use is not listed', () {
    final registry = build()
      ..createEntity(addr('track.other'), payload: Track());
    addTearDown(registry.dispose);
    expect(
      registry.impactOfRemoving(addr('clip.intro')).referrers,
      isNot(contains(addr('track.other'))),
    );
  });

  test('a crash replay gives the same typed payloads, still renameable', () {
    final original = ProjectRegistry();
    final replayed = ProjectRegistry();
    addTearDown(original.dispose);
    addTearDown(replayed.dispose);
    final commands = <ProjectCommand>[
      CreateEntityCommand(original, addr('clip.intro')),
      CreateEntityCommand(original, verb, payload: ReturnTrack()),
      CreateGroupCommand(original, band, payload: TrackGroup()),
      CreateEntityCommand(original, lead, payload: Track()),
      CreateEntityCommand(
        original,
        preset,
        payload: DevicePreset(nestedRack()),
      ),
      UpdateEntityPayloadCommand(original, lead, fullTrack()),
      UpdateGroupPayloadCommand(
        original,
        band,
        TrackGroup(sends: fullTrack().sends),
      ),
      MoveEntityCommand(original, addr('clip.intro'), addr('clip.outro')),
    ];
    for (final command in commands) {
      command.apply();
      final line = jsonDecode(jsonEncode(command.toJson())) as Map;
      const RegistryCommandCodec().decode(line.cast(), replayed).apply();
    }
    expectSame(replayed, original);
    expect(replayed.referrersOf(addr('clip.outro')), {lead});
  });
}
