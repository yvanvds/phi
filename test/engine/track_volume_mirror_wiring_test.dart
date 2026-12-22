import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/code/code_script.dart';
import 'package:phi/domain/project/app_settings/audio_settings.dart';
import 'package:phi/domain/project/entity_address.dart';
import 'package:phi/domain/project/project_registry.dart';
import 'package:phi/domain/state_machine/slices/mix_slice_entry.dart';
import 'package:phi/domain/state_machine/slices/state_slices.dart';
import 'package:phi/domain/state_machine/store/state_document.dart';
import 'package:phi/domain/state_machine/store/state_seed.dart';
import 'package:phi/domain/tracks/track.dart';
import 'package:phi/engine/bridge/bus_tap.dart';
import 'package:phi/engine/bridge/real_registry_mirror.dart';
import 'package:phi/engine/engine.dart';

import 'test_doubles/fake_code_evaluator.dart';
import 'test_doubles/fake_yse_gateway.dart';

/// Live code hears where the faders are, through the real [PhiEngine] (issue
/// #722).
void main() {
  final bass = EntityAddress.parse('track.bass');

  late FakeYseGateway yse;
  late FakeCodeEvaluator python;
  late PhiEngine engine;
  late ProjectRegistry registry;

  List<String> volumes() => [
    for (final call in python.calls)
      if (call.startsWith('phi._sync_volume')) call,
  ];

  /// Lets the engine's tick come by a few times.
  Future<void> ticks() =>
      Future<void>.delayed(const Duration(milliseconds: 100));

  setUp(() async {
    yse = FakeYseGateway();
    python = FakeCodeEvaluator();
    engine = PhiEngine(
      yse,
      registryMirror: RealRegistryMirror(python),
      telemetryInterval: const Duration(milliseconds: 20),
    )..stateScriptEvaluator = python;
    final script = EntityAddress.parse('code.hello');
    registry = ProjectRegistry()
      ..createEntity(bass, payload: Track(volume: 0.8))
      ..createEntity(
        script,
        payload: const CodeScript(source: 'on_enter()').toJson(),
      )
      ..createEntity(introStateAddress, payload: introStateDocument())
      ..createEntity(
        verseStateAddress,
        payload: StateDocument(
          position: const Offset(400, 160),
          onEnter: script,
          slices: StateSlices(mix: [MixSliceEntry(bus: bass, volume: 0.2)]),
        ),
      );
    engine
      ..bindProject(registry)
      ..start();
    await pumpEventQueue();
  });

  tearDown(() async {
    await engine.dispose();
    registry.dispose();
    await python.dispose();
    await yse.dispose();
  });

  test('a saved volume needs no push of its own', () async {
    await ticks();
    expect(volumes(), isEmpty);
  });

  test('the script of a state starts from the volume it recalled', () {
    engine.stateMachine.setLive(verseStateAddress);
    expect(volumes(), ["phi._sync_volume('track.bass', 0.2)"]);
    expect(
      python.calls.indexOf(volumes().single),
      lessThan(python.calls.indexOf('on_enter()')),
    );
  });

  test('a drag is not a push per step', () async {
    for (var step = 1; step <= 50; step++) {
      engine.tracks.setLiveVolume(bass, step / 100);
    }
    expect(volumes(), isEmpty);
    await ticks();
    expect(volumes(), ["phi._sync_volume('track.bass', 0.5)"]);
  });

  test('a volume from code stays out of its way', () async {
    for (final volume in [0.7, 0.6, 0.5]) {
      yse.busTap.publish('channel.track.bass.volume', BusFloat(volume));
      await ticks();
      expect(engine.tracks.stripAt(bass)!.volume, volume);
    }
    expect(volumes(), isEmpty);

    engine.tracks.setLiveVolume(bass, 0.8);
    await ticks();
    expect(volumes(), ["phi._sync_volume('track.bass', 0.8)"]);
  });

  test('a new interpreter hears of a live volume again', () async {
    engine.tracks.setLiveVolume(bass, 0.3);
    await ticks();

    python.calls.clear();
    await engine.switchAudioDevice(const AudioSettings(sampleRate: 96000));
    await ticks();
    expect(volumes(), ["phi._sync_volume('track.bass', 0.3)"]);

    // A stop drops the live volume, so there is nothing to tell.
    python.calls.clear();
    await engine.stop();
    engine.start();
    await ticks();
    expect(engine.tracks.stripAt(bass)!.volume, 0.8);
    expect(volumes(), isEmpty);
  });

  test('another project starts at its own volumes', () async {
    engine.tracks.setLiveVolume(bass, 0.3);
    await ticks();
    python.calls.clear();

    final other = ProjectRegistry()
      ..createEntity(bass, payload: Track(volume: 0.8));
    addTearDown(other.dispose);
    engine.bindProject(other);
    await ticks();
    expect(engine.tracks.stripAt(bass)!.volume, 0.8);
    expect(volumes(), isEmpty);
  });
}
