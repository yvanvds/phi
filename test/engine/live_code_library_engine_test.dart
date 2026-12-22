import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/code/phi_library_script.dart';
import 'package:phi/domain/project/app_settings/audio_settings.dart';
import 'package:phi/domain/project/entity_address.dart';
import 'package:phi/domain/project/project_registry.dart';
import 'package:phi/domain/tracks/track.dart';
import 'package:phi/engine/bridge/audio_device_descriptor.dart';
import 'package:phi/engine/bridge/code_evaluator.dart';
import 'package:phi/engine/bridge/code_evaluator_factory.dart';
import 'package:phi/engine/bridge/library_code_evaluator.dart';
import 'package:phi/engine/bridge/real_code_evaluator.dart';
import 'package:phi/engine/bridge/registry_mirror_factory.dart';
import 'package:phi/engine/engine.dart';
import 'package:yse/yse.dart'
    show Bus, BusFloat, BusInt, BusString, BusValue, LiveCoding;

import 'test_doubles/offline_yse_gateway.dart';

/// The `phi` library in the engine's own Python, on an offline session (issue
/// #718). Needs an engine with Python, which the bundled one is not yet: point
/// `YSE_DLL_PATH` at one.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const live = BusString('intro True');

  late OfflineYseGateway yse;
  late List<String> errors;
  late List<BusValue> heard;

  Future<void> run(
    CodeEvaluator Function() build,
    Future<void> Function(PhiEngine engine, CodeEvaluator evaluator) body,
  ) async {
    if (!LiveCoding.enabled) {
      markTestSkipped('this engine has no Python');
      return;
    }
    yse = _GatewayWithDevice();
    errors = [];
    heard = [];
    final evaluator = build();
    evaluator.events.listen((event) {
      if (event is EvalStderr) errors.add(event.text);
    });
    final engine = PhiEngine(
      yse,
      registryMirror: buildRegistryMirror(evaluator),
      liveCodeLibrary: liveCodeLibraryOf(evaluator),
      telemetryInterval: const Duration(days: 1),
    )..stateScriptEvaluator = evaluator;
    addTearDown(() async {
      await engine.dispose();
      await evaluator.dispose();
    });
    engine.start();
    await body(engine, evaluator);
  }

  /// Runs [code] and lets Python and the bus come round.
  Future<void> evaluate(CodeEvaluator evaluator, String code) async {
    final tap = Bus.tap('test').listen((frame) => heard.add(frame.value));
    await evaluator.evaluate(code);
    for (var i = 0; i < 50; i++) {
      yse.render(1);
      await Future<void>.delayed(const Duration(milliseconds: 4));
    }
    await tap.cancel();
  }

  test('live code works at boot and after both kinds of restart', () async {
    await run(buildCodeEvaluator, (engine, evaluator) async {
      const code =
          'yse.send("test.state", "%s %s" % (state.current, "verse" in state))';
      await evaluate(evaluator, code);
      expect(errors, isEmpty);
      expect(heard, [live]);

      await engine.switchAudioDevice(const AudioSettings(sampleRate: 96000));
      expect(yse.sessionSampleRate, 96000, reason: 'a new session');
      await evaluate(evaluator, code);
      expect(errors, isEmpty);
      expect(heard, [live, live]);

      await engine.stop();
      engine.start();
      await evaluate(evaluator, code);
      expect(errors, isEmpty);
      expect(heard, [live, live, live]);
    });
  });

  test('a fade starts where a state left the fader', () async {
    await run(buildCodeEvaluator, (engine, evaluator) async {
      final bass = EntityAddress.parse('track.bass');
      final registry = ProjectRegistry()
        ..createEntity(bass, payload: Track(volume: 0.8));
      addTearDown(registry.dispose);
      engine
        ..bindProject(registry)
        ..applyLiveBusLevel(bass, volume: 0.25, muted: false);

      const read = 'yse.send("test.volume", track.bass.volume)';
      await evaluate(evaluator, read);
      expect(errors, isEmpty);
      expect(heard, [const BusFloat(0.25)]);

      await evaluate(evaluator, 'track.bass.volume = 0.5');
      expect(engine.tracks.stripAt(bass)!.volume, 0.5);

      engine.applyLiveBusLevel(bass, volume: 0.25, muted: false);
      final sent = <double>[];
      final tap = Bus.tap('channel.track.bass.volume')
          .listen((frame) => sent.add((frame.value as BusFloat).value));
      await evaluate(evaluator, 'track.bass.fade(0.75, 2)');
      for (var i = 0; i < 20 && sent.length < 2; i++) {
        await evaluate(evaluator, 'pass');
      }
      await tap.cancel();
      expect(errors, isEmpty);
      expect(sent, [0.5, 0.75]);
    });
  });

  test('a library that does not load is one error', () async {
    await run(
      () => LibraryCodeEvaluator(
        RealCodeEvaluator(),
        readSource: () async => 'nowhere',
      ),
      (engine, evaluator) async {
        await evaluate(evaluator, 'yse.send("test.plain", 1)');
        expect(heard, [const BusInt(1)]);
        expect(errors, hasLength(1));
        expect(PhiLibraryScript.isLoadError(errors.single), isTrue);

        await evaluate(evaluator, 'track.bass');
        expect(errors, hasLength(2));
        expect(errors.last, contains('did not load'));
      },
    );
  });
}

/// Lists a device, which it never opens, so that another sample rate restarts the
/// session.
class _GatewayWithDevice extends OfflineYseGateway {
  @override
  AudioDeviceDescriptor? defaultAudioDevice() => const AudioDeviceDescriptor(
    name: 'none',
    hostName: 'none',
    sampleRates: [44100, 48000, 96000],
  );
}
