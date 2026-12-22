import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/fx/fx_definition.dart';
import 'package:phi/domain/fx/fx_kind.dart';
import 'package:phi/domain/tracks/devices/device_renames.dart';
import 'package:phi/domain/tracks/devices/effect_device.dart';
import 'package:phi/domain/tracks/track.dart';
import 'package:phi/domain/tracks/track_outline.dart';
import 'package:phi/domain/tracks/track_type.dart';

import '../track_fixtures.dart';

EffectDevice _effect(String name, FxKind kind, [double impact = 1]) =>
    EffectDevice(
      FxDefinition(kind: kind, params: {'impact': impact}),
      name: name,
    );

void main() {
  Map<String, String> between(
    List<EffectDevice> before,
    List<EffectDevice> after,
  ) => DeviceRenames.between(Track(effects: before), Track(effects: after));

  test('a renamed device is found', () {
    expect(
      between(
        [_effect('a', FxKind.lowpass), _effect('b', FxKind.phaser)],
        [_effect('a', FxKind.lowpass), _effect('space', FxKind.phaser)],
      ),
      {'b': 'space'},
    );
  });

  test('two alike are paired in order', () {
    expect(
      between(
        [_effect('a', FxKind.lowpass), _effect('b', FxKind.lowpass)],
        [_effect('c', FxKind.lowpass), _effect('d', FxKind.lowpass)],
      ),
      {'a': 'c', 'b': 'd'},
    );
  });

  test('one deleted and another added is no rename', () {
    final before = [_effect('a', FxKind.lowpass, 0.5)];
    expect(between(before, [_effect('b', FxKind.phaser, 0.5)]), isEmpty);
    expect(between(before, [_effect('b', FxKind.lowpass)]), isEmpty);
    expect(between(before, []), isEmpty);
  });

  test('an outline has the fader, the filled rows and every device', () {
    final outline = TrackOutline.of(fullTrack());
    expect(outline.type, TrackType.track);
    expect(outline.volume, 0.8);
    expect(outline.slots, [false, true, false, true, false]);
    expect(
      outline.devices.keys,
      containsAll(['transpose', 'up', 'inner', 'inversion', 'keys']),
    );
    expect(outline, TrackOutline.of(fullTrack()));
    expect(outline, isNot(TrackOutline.of(Track(volume: 0.8))));
  });
}
