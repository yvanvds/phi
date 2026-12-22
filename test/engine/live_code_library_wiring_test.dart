import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/project/app_settings/audio_settings.dart';
import 'package:phi/engine/bridge/code_evaluator.dart';
import 'package:phi/engine/bridge/code_evaluator_factory.dart';
import 'package:phi/engine/bridge/registry_mirror_factory.dart';
import 'package:phi/engine/engine.dart';

import 'test_doubles/fake_code_evaluator.dart';
import 'test_doubles/fake_yse_gateway.dart';

/// Every new interpreter gets the bundled `phi` library before the first sync
/// (issue #718), wired as the app does it.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeYseGateway gateway;
  late FakeCodeEvaluator python;
  late CodeEvaluator evaluator;
  late PhiEngine engine;

  setUp(() {
    gateway = FakeYseGateway();
    python = FakeCodeEvaluator();
    evaluator = buildCodeEvaluator(pythonEnabled: true, python: python);
    engine = PhiEngine(
      gateway,
      registryMirror: buildRegistryMirror(evaluator, pythonEnabled: true),
      liveCodeLibrary: liveCodeLibraryOf(evaluator),
      telemetryInterval: const Duration(days: 1),
    )..stateScriptEvaluator = evaluator;
  });

  tearDown(() async {
    await engine.dispose();
    await evaluator.dispose();
    await gateway.dispose();
  });

  /// Waits for the asset, then checks that what was evaluated since the last time
  /// begins with the library.
  Future<void> expectLibraryFirst() async {
    await Future.doWhile(() async {
      await Future<void>.delayed(const Duration(milliseconds: 5));
      return python.calls.length < 3;
    });
    expect(python.calls.first, startsWith('exec('));
    expect(python.calls.first, contains('def _sync_replace(addresses)'));
    expect(python.calls.skip(1), [
      startsWith('phi._sync_replace('),
      "phi._sync_state_current('intro')",
    ]);
    python.calls.clear();
  }

  test('at boot', () async {
    engine.start();
    await expectLibraryFirst();
  });

  test('after a stop and a start', () async {
    engine.start();
    await expectLibraryFirst();

    await engine.stop();
    python.calls.clear();
    engine.start();
    await expectLibraryFirst();
  });

  test('after an audio session restart, and not after less', () async {
    engine.start();
    await expectLibraryFirst();

    expect(await engine.switchAudioDevice(const AudioSettings()), isTrue);
    expect(python.calls, isEmpty);

    final closes = gateway.calls.where((c) => c == 'close').length;
    expect(
      await engine.switchAudioDevice(const AudioSettings(sampleRate: 96000)),
      isTrue,
    );
    expect(gateway.calls.where((c) => c == 'close').length, closes + 1);
    await expectLibraryFirst();
  });

  test('an engine without Python loads nothing', () async {
    final none = buildCodeEvaluator(pythonEnabled: false);
    addTearDown(none.dispose);
    liveCodeLibraryOf(none).load();
    expect((await none.evaluate('x')).ok, isTrue);
  });
}
