import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/fx/fx_definition.dart';
import 'package:phi/domain/fx/fx_kind.dart';
import 'package:phi/domain/project/project_registry.dart';
import 'package:phi/domain/tracks/devices/device_name_problem.dart';
import 'package:phi/domain/tracks/devices/effect_device.dart';
import 'package:phi/domain/tracks/return_track.dart';
import 'package:phi/domain/tracks/track.dart';
import 'package:phi/domain/tracks/track_group.dart';
import 'package:phi/domain/tracks/track_tree.dart';

import 'track_fixtures.dart';

void main() {
  late ProjectRegistry registry;
  late TrackTree tree;

  EffectDevice phaser(String name) =>
      EffectDevice(const FxDefinition(kind: FxKind.phaser), name: name);

  setUp(() {
    registry = ProjectRegistry();
    tree = TrackTree(registry);
    registry.createEntity(addr('track.bass'), payload: Track());
    registry.createGroup(
      addr('track.drums'),
      payload: TrackGroup(effects: [phaser('glue')]),
    );
    registry.createEntity(addr('track.drums.kick'), payload: Track());
    registry.createEntity(addr('track.verb'), payload: ReturnTrack());
  });
  tearDown(() => registry.dispose());

  test('reads tracks, groups and returns in order', () {
    expect(tree.all.map((e) => '${e.$1}: ${e.$2.type.wire}'), [
      'track.bass: track',
      'track.drums: group',
      'track.drums.kick: track',
      'track.verb: return',
    ]);
    expect(tree.trackAt(addr('track.drums.kick')), Track());
    expect(tree.trackAt(addr('track.drums')), isNull);
    expect(tree.payloadAt(addr('track.nope')), isNull);
    expect(tree.payloadAt(addr('clip.intro')), isNull);
  });

  test('a group made by creating a track in it reads as a default group', () {
    registry.createEntity(addr('track.keys.pad'), payload: Track());
    expect(tree.payloadAt(addr('track.keys')), TrackGroup());
  });

  test('a map payload reads like a typed one', () {
    registry.createEntity(addr('track.mapped'), payload: fullTrack().toJson());
    expect(tree.trackAt(addr('track.mapped')), fullTrack());
  });

  test('only a return can be sent to, and not by itself', () {
    final bass = addr('track.bass');
    final verb = addr('track.verb');
    tree.validateSend(bass, verb);
    for (final target in [
      bass,
      addr('track.drums'),
      addr('track.drums.kick'),
      addr('track.nope'),
      addr('clip.intro'),
    ]) {
      expect(tree.isReturn(target), isFalse);
      expect(() => tree.validateSend(bass, target), throwsArgumentError);
    }
    expect(() => tree.validateSend(verb, verb), throwsArgumentError);
  });

  test('a return is top level only', () {
    tree.validatePlacement(addr('track.delay'), ReturnTrack());
    expect(
      () => tree.validatePlacement(addr('track.drums.delay'), ReturnTrack()),
      throwsArgumentError,
    );
    registry.createEntity(addr('track.drums.delay'), payload: ReturnTrack());
    expect(tree.isReturn(addr('track.drums.delay')), isFalse);
  });

  test('a group device and a child track cannot share a name', () {
    final drums = addr('track.drums');
    tree.validatePlacement(drums, TrackGroup(effects: [phaser('glue')]));
    expect(
      () =>
          tree.validatePlacement(drums, TrackGroup(effects: [phaser('kick')])),
      throwsArgumentError,
    );
    expect(
      () => tree.validatePlacement(addr('track.drums.glue'), Track()),
      throwsArgumentError,
    );
    expect(
      () => tree.validatePlacement(
        addr('track.kit'),
        TrackGroup(effects: [phaser('kick')]),
        movedFrom: drums,
      ),
      throwsArgumentError,
    );
    expect(
      () => tree.validatePlacement(addr('mix.kick'), Track()),
      throwsArgumentError,
    );
  });

  test('checkDeviceName knows the track and its children', () {
    final drums = addr('track.drums');
    expect(tree.checkDeviceName(drums, 'filter'), isNull);
    expect(tree.checkDeviceName(drums, 'glue'), DeviceNameProblem.taken);
    expect(tree.checkDeviceName(drums, 'glue', renaming: 'glue'), isNull);
    expect(tree.checkDeviceName(drums, 'kick'), DeviceNameProblem.childTrack);
    expect(tree.checkDeviceName(drums, 'play'), DeviceNameProblem.reserved);
  });
}
