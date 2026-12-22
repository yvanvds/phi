import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/code/completion/phi_completion_item.dart';
import 'package:phi/domain/code/completion/phi_completion_item_kind.dart';
import 'package:phi/domain/code/completion/phi_completion_resolver.dart';
import 'package:phi/domain/code/completion/phi_track_members.dart';
import 'package:phi/domain/fx/fx_definition.dart';
import 'package:phi/domain/fx/fx_kind.dart';
import 'package:phi/domain/project/project_registry.dart';
import 'package:phi/domain/tracks/devices/effect_device.dart';
import 'package:phi/domain/tracks/return_track.dart';
import 'package:phi/domain/tracks/track.dart';
import 'package:phi/domain/tracks/track_group.dart';

import '../../tracks/track_fixtures.dart';

/// Completion in the `track` namespace (issue #696).
void main() {
  late ProjectRegistry registry;

  setUp(() {
    EffectDevice effect(FxKind kind, String name) =>
        EffectDevice(FxDefinition(kind: kind), name: name);
    registry = ProjectRegistry()
      ..createEntity(
        addr('track.bass'),
        payload: Track(
          color: 'voice4',
          midi: [nestedRack()],
          effects: [effect(FxKind.lowpass, 'filter')],
        ),
      )
      ..createGroup(
        addr('track.drums'),
        payload: TrackGroup(effects: [effect(FxKind.phaser, 'room')]),
      )
      ..createEntity(addr('track.drums.kick'), payload: Track())
      ..createEntity(addr('track.verb'), payload: ReturnTrack());
  });

  tearDown(() => registry.dispose());

  List<PhiCompletionItem> items(String text) =>
      PhiCompletionResolver(registry).resolve(text)?.items ?? const [];
  List<String> words(String text) => [
    for (final item in items(text)) item.identifier,
  ];

  test('tracks, groups and returns, and stop', () {
    expect(words('track.'), ['bass', 'drums', 'verb', 'stop']);
    expect(items('track.').map((item) => item.kind), [
      PhiCompletionItemKind.entity,
      PhiCompletionItemKind.group,
      PhiCompletionItemKind.entity,
      PhiCompletionItemKind.method,
    ]);
    expect(items('track.').first.colorToken, 'voice4');
  });

  test('a track: its devices, those in racks too, then the verbs', () {
    expect(words('x = track.bass.'), [
      'rack',
      'up',
      'inner',
      'inversion',
      'filter',
      ...PhiTrackMembers.trackVerbs,
      'volume',
    ]);
    expect(items('track.bass.fil').single.kind, PhiCompletionItemKind.device);
    expect(items('track.bass.vol').single.kind, PhiCompletionItemKind.property);
  });

  test('a group: its tracks, devices and verbs', () {
    expect(words('track.drums.'), [
      'kick',
      'room',
      ...PhiTrackMembers.groupVerbs,
      'volume',
    ]);
    expect(words('track.drums.kick.pl'), ['play']);
  });

  test('a return has no clips to play', () {
    expect(words('track.verb.'), ['set', 'fade', 'volume']);
  });

  test('a device: its parameters, then the verbs', () {
    expect(words('track.bass.filter.'), [
      'active',
      'impact',
      'cutoff',
      'set',
      'fade',
    ]);
    expect(words('track.drums.room.im'), ['impact']);
  });

  test('nothing after a name that is not there', () {
    expect(words('track.bas.'), isEmpty);
    expect(words('track.bass.filtre.'), isEmpty);
    expect(words('track.bass.filter.cutoff.'), isEmpty);
    expect(words('track.Bass!.'), isEmpty);
  });
}
