import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/project/app_settings/audio_settings.dart';
import 'package:phi/engine/bridge/audio_device_state.dart';
import 'package:phi/engine/engine.dart';
import 'package:phi/engine/state/engine_telemetry.dart';

import 'test_doubles/fake_midi_gateway.dart';
import 'test_doubles/fake_patcher_gateway.dart';
import 'test_doubles/fake_scene_renderer.dart';
import 'test_doubles/fake_yse_gateway.dart';

void main() {
  group('PhiEngine', () {
    late FakeYseGateway gateway;
    late PhiEngine engine;

    setUp(() {
      gateway = FakeYseGateway();
      engine = PhiEngine(
        gateway,
        telemetryInterval: const Duration(milliseconds: 20),
      );
    });

    tearDown(() async {
      await engine.dispose();
      await gateway.dispose();
    });

    test('start() initialises gateway and begins update loop', () {
      engine.start();

      expect(engine.isStarted, isTrue);
      expect(gateway.initialised, isTrue);
      expect(gateway.calls, containsAllInOrder(<String>['initOffline']));
      expect(
        gateway.calls.any((c) => c.startsWith('startUpdateTimer')),
        isTrue,
      );
    });

    test('start() is idempotent', () {
      engine.start();
      engine.start();

      final inits = gateway.calls.where((c) => c == 'initOffline').length;
      expect(inits, 1);
    });

    test('stop() closes gateway and clears test-signal armed state', () async {
      engine.start();
      engine.setTestSignal(on: true);
      expect(engine.testSignal.value, isTrue);

      await engine.stop();

      expect(engine.isStarted, isFalse);
      expect(gateway.initialised, isFalse);
      expect(engine.testSignal.value, isFalse);
    });

    // The scenario issue #399 named: the fake used to keep reporting the last
    // opened device after `close()`, so a restart could not be told apart from
    // a device that never went down. Both halves of the round trip are asserted
    // on the gateway, because `PhiEngine.activeAudioState()` short-circuits to
    // `none` while stopped and would pass either way.
    test('a second start() in one process brings the device back up', () async {
      engine.start();
      expect(gateway.activeAudioState().sampleRate, 48000);

      await engine.stop();
      expect(gateway.activeAudioState(), AudioDeviceState.none);
      expect(engine.activeAudioState(), AudioDeviceState.none);

      engine.start();
      expect(engine.isStarted, isTrue);
      expect(engine.activeAudioState().sampleRate, 48000);
    });

    // The session rate is locked at init (yse 0.2.0), so a stored rate only
    // reaches the device when it is requested before start (issues #443, #449).
    test('a boot rate requested before start() is the session rate', () {
      expect(engine.sessionSampleRate, 0);
      engine.requestBootAudio(const AudioSettings(sampleRate: 96000));
      engine.start();

      expect(engine.sessionSampleRate, 96000);
      expect(engine.activeAudioState().sampleRate, 96000);

      // A later request only affects a later start.
      engine.requestBootAudio(const AudioSettings());
      expect(engine.sessionSampleRate, 96000); // the running session keeps it
    });

    test('setTestSignal forwards to gateway and updates listenable', () {
      engine.start();

      engine.setTestSignal(on: true);
      expect(gateway.audioTestOn, isTrue);
      expect(engine.testSignal.value, isTrue);

      engine.setTestSignal(on: false);
      expect(gateway.audioTestOn, isFalse);
      expect(engine.testSignal.value, isFalse);
    });

    test('setTestSignal is a no-op before start()', () {
      engine.setTestSignal(on: true);

      expect(gateway.audioTestOn, isFalse);
      expect(engine.testSignal.value, isFalse);
    });

    test('start() re-asserts the master gain instead of reading it back', () {
      // The gateway's *reported* master volume is a stale process-lifetime
      // mirror that survives a close, while the gain the engine applies goes
      // back to unity on every `init()` (issue #402). So a start must never seed
      // itself from the getter — it must push what Phi knows.
      gateway.masterVolumeValue = 0.7; // as if a previous session had set it
      engine.start();

      expect(engine.masterChannel.volume, closeTo(1.0, 1e-9));
      expect(gateway.appliedMasterVolume, closeTo(1.0, 1e-9));
    });

    test('a restart restores the master gain the engine forgot', () async {
      engine.start();
      engine.setMasterVolume(0.3);
      expect(gateway.appliedMasterVolume, closeTo(0.3, 1e-9));

      await engine.stop();
      engine.start();

      // `init()` reset the engine's own gain to unity and the getter still
      // reports 0.3 — the exact divergence that made the old read-back look
      // right. What matters is that the master is *audibly* back at 0.3.
      expect(gateway.masterVolumeValue, closeTo(0.3, 1e-9));
      expect(engine.masterChannel.volume, closeTo(0.3, 1e-9));
      expect(gateway.appliedMasterVolume, closeTo(0.3, 1e-9));
    });

    test(
      'a restart while muted keeps the master silent, volume remembered',
      () async {
        engine.start();
        engine.setMasterVolume(0.6);
        engine.setMasterMuted(muted: true);

        await engine.stop();
        engine.start();

        // Reading the *effective* volume back would have written 0.0 over the
        // remembered user volume; pushing preserves both halves.
        expect(engine.masterChannel.volume, closeTo(0.6, 1e-9));
        expect(engine.masterChannel.muted, isTrue);
        expect(gateway.appliedMasterVolume, 0.0);
      },
    );

    test('setMasterVolume clamps to [0, 1] and updates the master strip', () {
      engine.start();

      engine.setMasterVolume(0.42);
      expect(gateway.masterVolumeValue, closeTo(0.42, 1e-9));
      expect(engine.masterChannel.volume, closeTo(0.42, 1e-9));

      engine.setMasterVolume(1.7);
      expect(gateway.masterVolumeValue, closeTo(1.0, 1e-9));
      expect(engine.masterChannel.volume, closeTo(1.0, 1e-9));

      engine.setMasterVolume(-0.3);
      expect(gateway.masterVolumeValue, closeTo(0.0, 1e-9));
      expect(engine.masterChannel.volume, closeTo(0.0, 1e-9));
    });

    test('setMasterVolume is a no-op before start()', () {
      engine.setMasterVolume(0.5);

      expect(gateway.calls.any((c) => c.startsWith('masterVolume')), isFalse);
      expect(engine.masterChannel.volume, closeTo(1.0, 1e-9));
    });

    test('setMasterMuted collapses the effective gateway volume to zero', () {
      engine.start();
      engine.setMasterVolume(0.8);

      engine.setMasterMuted(muted: true);
      // The gateway is silenced …
      expect(gateway.masterVolumeValue, 0.0);
      expect(engine.masterChannel.muted, isTrue);
      // … but the user-set volume is remembered and still reported.
      expect(engine.masterChannel.volume, closeTo(0.8, 1e-9));

      // A volume move while muted stays silent at the gateway.
      engine.setMasterVolume(0.5);
      expect(gateway.masterVolumeValue, 0.0);
      expect(engine.masterChannel.volume, closeTo(0.5, 1e-9));

      // Unmuting restores the effective volume.
      engine.setMasterMuted(muted: false);
      expect(gateway.masterVolumeValue, closeTo(0.5, 1e-9));
    });

    test('telemetry stream emits gateway snapshots while running', () async {
      engine.start();
      // After boot, so the device `init()` brought up doesn't overwrite the
      // snapshot under test — the first telemetry tick lands after this
      // synchronous setup.
      gateway.cpuLoadValue = 0.42;
      gateway.deviceStallTicksValue = 3;
      gateway.masterPeakValue = 0.6;
      gateway.activeSampleRateValue = 48000;
      gateway.activeBufferSizeValue = 128;
      gateway.activeOutputLatencyValue = 256;

      final EngineTelemetry first = await engine.telemetry.first.timeout(
        const Duration(seconds: 1),
      );

      expect(first.cpuLoad, closeTo(0.42, 1e-9));
      expect(first.deviceStallTicks, 3);
      expect(first.masterPeak, closeTo(0.6, 1e-9));
      expect(first.sampleRate, closeTo(48000, 1e-9));
      expect(first.bufferSize, 128);
      // 256 samples / 48000 Hz * 1000 = 5.333... ms
      expect(first.latencyMs, closeTo(5.333, 1e-3));
    });

    test('telemetry latencyMs is zero when no device is open', () async {
      // A machine with no audio hardware: boot finds no platform default to
      // bring up, so the live state stays empty.
      gateway.devices = const [];
      engine.start();

      final EngineTelemetry first = await engine.telemetry.first.timeout(
        const Duration(seconds: 1),
      );

      expect(first.latencyMs, 0);
      expect(first.sampleRate, 0);
      expect(first.bufferSize, 0);
    });

    // ── Stall interpretation (issue #350) ────────────────────────────────────
    // The engine's raw gauge counts consecutive control ticks that saw no audio
    // callback, so a healthy device at a 16 ms tick reads `1` routinely. The
    // engine must publish the *interpreted* drop count, never the gauge.
    //
    // Every gauge below is seeded *after* `start()`, never before: `initShared()`
    // zeroes `currentlyMissedCallbacks`, so the engine cannot come up already
    // stalling (issue #402). A stall the app can ever observe is one that accrued
    // while the session was running.

    test('drives the control tick at the interval the threshold assumes', () {
      engine.start();

      expect(
        gateway.calls,
        contains(
          'startUpdateTimer:${PhiEngine.engineUpdateInterval.inMilliseconds}',
        ),
      );
    });

    test('a flickering stall gauge never registers a drop', () async {
      gateway.activeSampleRateValue = 48000;
      gateway.activeBufferSizeValue = 1024;
      engine.start();
      gateway.deviceStallTicksValue = 1; // the idle flicker

      final samples = await engine.telemetry
          .take(4)
          .toList()
          .timeout(const Duration(seconds: 2));

      expect(samples.map((t) => t.audioStalls), everyElement(0));
      // The raw gauge is still carried for diagnostics.
      expect(samples.last.deviceStallTicks, 1);
      expect(samples.last.peakStallTicks, 1);
    });

    test('a sustained stall registers exactly one drop', () async {
      gateway.activeSampleRateValue = 48000;
      gateway.activeBufferSizeValue = 1024;
      engine.start();
      gateway.deviceStallTicksValue = 12; // well past the 3-tick threshold

      final samples = await engine.telemetry
          .take(4)
          .toList()
          .timeout(const Duration(seconds: 2));

      // Latched on the leading edge: counted once, not once per tick.
      expect(samples.map((t) => t.audioStalls), everyElement(1));
      expect(samples.last.peakStallTicks, 12);
      expect(engine.audioStalls, 1);
    });

    test('the drop count is scoped to the running session', () async {
      gateway.activeSampleRateValue = 48000;
      gateway.activeBufferSizeValue = 1024;
      engine.start();
      gateway.deviceStallTicksValue = 12;
      await engine.telemetry.first.timeout(const Duration(seconds: 1));
      expect(engine.audioStalls, 1);

      await engine.stop();
      expect(engine.audioStalls, 0); // nothing to report while stopped

      // No manual reset of the gauge here: `close()` leaves
      // `currentlyMissedCallbacks` alone and the next `initShared()` zeroes it,
      // so the fresh session starts from a clean gauge on its own (issue #402).
      engine.start();
      await engine.telemetry.first.timeout(const Duration(seconds: 1));
      expect(engine.audioStalls, 0);
      expect(engine.peakStallTicks, 0);
    });

    test('midiActivity stream forwards gateway ticks', () async {
      engine.start();
      final received = <void>[];
      final sub = engine.midiActivity.listen(received.add);

      gateway.emitMidiActivity();
      gateway.emitMidiActivity();
      await Future<void>.delayed(Duration.zero);

      expect(received, hasLength(2));
      await sub.cancel();
    });

    test('sceneRenderer getter is null when none is injected', () {
      expect(engine.sceneRenderer, isNull);
    });

    test('masterChannel is present and never destroyed', () {
      expect(engine.masterChannel.isMaster, isTrue);
      expect(engine.masterChannel.name, 'master');
    });

    test('addChannel before start() throws StateError', () {
      expect(engine.addChannel, throwsStateError);
    });

    test('addChannel creates a gateway channel and appends to channels', () {
      engine.start();

      final ch1 = engine.addChannel(name: 'drum');
      final ch2 = engine.addChannel(name: 'pad');

      expect(engine.channels.value, [ch1, ch2]);
      expect(gateway.channels[ch1.id]?.name, 'drum');
      expect(gateway.channels[ch2.id]?.name, 'pad');
      expect(ch1.voice, 1);
      expect(ch2.voice, 2);
    });

    test('addChannel cycles voice indices 1..6 then wraps', () {
      engine.start();

      final voices = <int>[
        for (var i = 0; i < 7; i++) engine.addChannel().voice,
      ];

      expect(voices, [1, 2, 3, 4, 5, 6, 1]);
    });

    test('removeChannel destroys the gateway channel and removes it', () {
      engine.start();
      final ch = engine.addChannel(name: 'drum');

      engine.removeChannel(ch);

      expect(engine.channels.value, isEmpty);
      expect(gateway.channels, isEmpty);
      expect(gateway.calls, contains('destroyChannel:${ch.id}'));
    });

    test('removeChannel on master is a no-op', () {
      engine.start();
      engine.removeChannel(engine.masterChannel);

      expect(gateway.calls.any((c) => c.startsWith('destroyChannel')), isFalse);
    });

    test('setChannelVolume clamps and forwards the effective value', () {
      engine.start();
      final ch = engine.addChannel();

      engine.setChannelVolume(ch, 0.4);
      expect(ch.volume, closeTo(0.4, 1e-9));
      expect(gateway.channels[ch.id]!.volume, closeTo(0.4, 1e-9));

      engine.setChannelVolume(ch, 1.7);
      expect(ch.volume, closeTo(1.0, 1e-9));
      expect(gateway.channels[ch.id]!.volume, closeTo(1.0, 1e-9));
    });

    test('setChannelVolume on master routes through setMasterVolume', () {
      engine.start();

      engine.setChannelVolume(engine.masterChannel, 0.3);

      expect(gateway.masterVolumeValue, closeTo(0.3, 1e-9));
      expect(engine.masterChannel.volume, closeTo(0.3, 1e-9));
      expect(engine.masterChannel.volume, closeTo(0.3, 1e-9));
    });

    test('setChannelMuted silences the gateway but preserves user volume', () {
      engine.start();
      final ch = engine.addChannel();
      engine.setChannelVolume(ch, 0.7);

      engine.setChannelMuted(ch, muted: true);
      expect(ch.muted, isTrue);
      expect(ch.volume, closeTo(0.7, 1e-9));
      expect(gateway.channels[ch.id]!.volume, 0.0);

      engine.setChannelMuted(ch, muted: false);
      expect(gateway.channels[ch.id]!.volume, closeTo(0.7, 1e-9));
    });

    test('soloing one channel silences the others; clearing restores them', () {
      engine.start();
      final drum = engine.addChannel();
      final pad = engine.addChannel();
      engine.setChannelVolume(drum, 0.8);
      engine.setChannelVolume(pad, 0.5);

      engine.setChannelSoloed(drum, soloed: true);

      expect(gateway.channels[drum.id]!.volume, closeTo(0.8, 1e-9));
      expect(gateway.channels[pad.id]!.volume, 0.0);

      engine.setChannelSoloed(drum, soloed: false);

      expect(gateway.channels[drum.id]!.volume, closeTo(0.8, 1e-9));
      expect(gateway.channels[pad.id]!.volume, closeTo(0.5, 1e-9));
    });

    test('mute on a soloed channel still silences it', () {
      engine.start();
      final drum = engine.addChannel();
      final pad = engine.addChannel();
      engine.setChannelVolume(drum, 0.8);
      engine.setChannelVolume(pad, 0.5);

      engine.setChannelSoloed(drum, soloed: true);
      engine.setChannelMuted(drum, muted: true);

      expect(gateway.channels[drum.id]!.volume, 0.0);
      expect(gateway.channels[pad.id]!.volume, 0.0);
    });

    test('telemetry tick updates each channel\'s peak', () async {
      engine.start();
      final ch = engine.addChannel();
      gateway.masterPeakValue = 0.42;
      gateway.channels[ch.id]!.peak = 0.6;

      await engine.telemetry.first.timeout(const Duration(seconds: 1));

      expect(engine.masterChannel.peak.value, closeTo(0.42, 1e-9));
      expect(ch.peak.value, closeTo(0.6, 1e-9));
    });

    test('stop() disposes user channels and clears the list', () async {
      engine.start();
      engine.addChannel();
      engine.addChannel();
      expect(engine.channels.value, hasLength(2));

      await engine.stop();

      expect(engine.channels.value, isEmpty);
    });

    test('MixerChannel ChangeNotifier fires when its state changes', () {
      engine.start();
      final ch = engine.addChannel();
      var ticks = 0;
      ch.addListener(() => ticks++);

      engine.setChannelVolume(ch, 0.4);
      engine.setChannelMuted(ch, muted: true);
      engine.setChannelSoloed(ch, soloed: true);

      expect(ticks, greaterThanOrEqualTo(3));
    });
  });

  group('PhiEngine with patcher', () {
    late FakeYseGateway gateway;
    late FakePatcherGateway patcherGateway;
    late PhiEngine engine;

    setUp(() {
      gateway = FakeYseGateway();
      patcherGateway = FakePatcherGateway();
      engine = PhiEngine(
        gateway,
        patcherGateway: patcherGateway,
        telemetryInterval: const Duration(milliseconds: 20),
      );
    });

    tearDown(() async {
      await engine.dispose();
      await gateway.dispose();
    });

    test('patcher getter throws before start()', () {
      expect(() => engine.patcher, throwsStateError);
    });

    test('start() initialises the patcher gateway but does not mount', () {
      engine.start();

      expect(patcherGateway.instances, isNotEmpty);
      // Mounting on an empty patcher crashes the audio thread; the
      // surface mounts after seeding a `~dac`.
      expect(patcherGateway.mounted, isFalse);
      expect(
        patcherGateway.calls.any((c) => c.startsWith('createInstance')),
        isTrue,
      );
      expect(
        patcherGateway.calls.any((c) => c.startsWith('mountAsSource')),
        isFalse,
      );
    });

    test('controller.mountAudio is idempotent', () {
      engine.start();

      engine.patcher.mountAudio();
      engine.patcher.mountAudio();

      final mounts = patcherGateway.calls.where(
        (c) => c.startsWith('mountAsSource'),
      );
      expect(mounts, hasLength(1));
    });

    test('stop() disposes the patcher gateway and resets the getter', () async {
      engine.start();
      await engine.stop();

      expect(patcherGateway.instances, isEmpty);
      expect(() => engine.patcher, throwsStateError);
      expect(patcherGateway.calls, contains('closeAll'));
    });

    test('stop() keeps the session open until the patches have written their '
        'files (#611)', () async {
      engine.start();
      patcherGateway.fileRequestsInFlight = 1;

      var stopped = false;
      final stopping = engine.stop().whenComplete(() => stopped = true);
      expect(engine.isStarted, isFalse);
      expect(patcherGateway.instances, isEmpty);
      await pumpEventQueue();
      expect(stopped, isFalse);
      expect(gateway.calls, isNot(contains('close')));
      expect(engine.start, throwsStateError);

      patcherGateway.fileRequestsInFlight = 0;
      await stopping;
      expect(gateway.calls.last, 'close');
      engine.start();
      expect(engine.isStarted, isTrue);
    });

    test('dispose() completes only once that session is closed', () async {
      // Its own engine: the tear-down disposes the shared one.
      final yse = FakeYseGateway();
      final patches = FakePatcherGateway();
      final own = PhiEngine(
        yse,
        patcherGateway: patches,
        telemetryInterval: const Duration(milliseconds: 20),
      )..start();
      patches.fileRequestsInFlight = 1;
      var disposed = false;
      final disposing = own.dispose().whenComplete(() => disposed = true);
      await pumpEventQueue();
      expect(disposed, isFalse);

      patches.fileRequestsInFlight = 0;
      await disposing;
      expect(yse.calls.last, 'close');
      await yse.dispose();
    });
  });

  group('PhiEngine with sceneRenderer', () {
    late FakeYseGateway gateway;
    late FakeSceneRenderer renderer;
    late PhiEngine engine;

    setUp(() {
      gateway = FakeYseGateway();
      renderer = FakeSceneRenderer();
      engine = PhiEngine(
        gateway,
        sceneRenderer: renderer,
        telemetryInterval: const Duration(milliseconds: 20),
      );
    });

    tearDown(() async {
      await engine.dispose();
      await gateway.dispose();
    });

    test('sceneRenderer getter returns the injected renderer', () {
      expect(engine.sceneRenderer, same(renderer));
    });

    test('start() initialises the renderer', () {
      engine.start();

      expect(renderer.initialised, isTrue);
      expect(renderer.calls, contains('init'));
    });

    test('stop() disposes the renderer', () async {
      engine.start();
      await engine.stop();

      expect(renderer.initialised, isFalse);
      expect(renderer.calls, containsAllInOrder(<String>['init', 'dispose']));
    });
  });

  group('PhiEngine with midiGateway', () {
    late FakeYseGateway gateway;
    late FakeMidiGateway midiGateway;
    late PhiEngine engine;

    setUp(() {
      gateway = FakeYseGateway();
      midiGateway = FakeMidiGateway();
      engine = PhiEngine(
        gateway,
        midiGateway: midiGateway,
        telemetryInterval: const Duration(milliseconds: 20),
      );
    });

    tearDown(() async {
      await engine.dispose();
      await gateway.dispose();
    });

    test('midi is null before start, present after', () {
      expect(engine.midiOrNull, isNull);
      expect(() => engine.midi, throwsStateError);

      engine.start();

      expect(engine.midiOrNull, isNotNull);
      // The seeded demo clip (`phrase A`, 10 notes) is loaded into the player.
      expect(engine.midi.chain.source.notes, hasLength(10));
    });

    test('midi player shares one source clip with its editor', () {
      engine.start();
      expect(engine.midi.editor.clip, same(engine.midi.chain.source));
    });

    test('stop() disposes the player back to null', () async {
      engine.start();
      await engine.stop();
      expect(engine.midiOrNull, isNull);
    });
  });

  group('PhiEngine without midiGateway', () {
    test('midi stays null after start', () {
      final gateway = FakeYseGateway();
      final engine = PhiEngine(
        gateway,
        telemetryInterval: const Duration(milliseconds: 20),
      );
      addTearDown(() async {
        await engine.dispose();
        await gateway.dispose();
      });

      engine.start();
      expect(engine.midiOrNull, isNull);
      expect(() => engine.midi, throwsStateError);
    });
  });
}
