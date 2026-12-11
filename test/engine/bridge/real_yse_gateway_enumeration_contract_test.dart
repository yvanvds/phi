import 'package:flutter_test/flutter_test.dart';
import 'package:phi/engine/bridge/audio_device_exception.dart';
import 'package:phi/engine/bridge/real_yse_gateway.dart';

import '../test_support/midi_machine_lock.dart';

/// Holds **libyse itself** — not the fake — to the device-enumeration contract
/// the boot and recovery paths are built on (issues #403, #445).
///
/// Why this file exists: the stored-device boot path used `initOffline()` and
/// resolved the stored device against `audioDevices()`. Every test passed,
/// because `FakeYseGateway.initOffline()` handed back its fabricated hardware.
/// The engine hands back nothing — `deviceManager::init(false)` skips both
/// `Pa_Initialize()` and `updateDeviceList()`, and the accessor behind
/// `System.devices` has no lazy refresh — so a real performer with a stored
/// device booted silent. No test written against the double could have caught
/// that; only a test that asks the engine can.
///
/// It runs wherever the native library is loadable (a developer machine, the
/// Windows tiers) and **skips itself** where it is not — CI's Linux
/// analyze+test job checks out `dart-yse` without building the engine, so
/// `flutter test` there sees no `libyse.so`. A skip is honest: the contract is
/// still asserted on every machine that has the engine, which is every machine
/// that could ever run the app.
///
/// Since issue #449 boot *is* offline again — `initOffline()` →
/// `refreshDevices()` → open the stored device — and the second test below is
/// the real-engine proof that this works where libYSE 2.4's could not.
void main() {
  late RealYseGateway gateway;
  late bool engineAvailable;

  // A session opens every MIDI input the machine lists (RealYseGateway's
  // activity pulse), so the file holds the machine's MIDI lock (#645).
  setUpAll(() async {
    await MidiMachineLock.acquire();
    gateway = RealYseGateway();
    try {
      // Any call touching `System.instance` resolves + loads the library.
      gateway.engineVersion;
      engineAvailable = true;
    } catch (_) {
      engineAvailable = false;
    }
  });

  tearDownAll(() async {
    if (engineAvailable) {
      try {
        gateway.close();
      } catch (_) {
        // Closing an engine that never came up is not a test failure.
      }
    }
    await MidiMachineLock.release();
  });

  test('initOffline() enumerates nothing on its own; refreshDevices() lists '
      'the devices without opening one', () {
    if (!engineAvailable) {
      markTestSkipped(
        'libyse is not loadable here — engine contract unchecked',
      );
      return;
    }

    // ── the invariant, hardware or not ────────────────────────────────────
    // An offline session enumerates nothing. True on a machine with 19 devices
    // and on a bare CI runner alike, which is what makes it assertable here.
    expect(
      gateway.audioDevices(),
      isEmpty,
      reason: 'before any init the engine has not enumerated',
    );

    gateway.initOffline();
    expect(
      gateway.audioDevices(),
      isEmpty,
      reason:
          'initOffline() must not be treated as a device-enumerating boot: '
          'the boot path resolves stored devices against this list',
    );

    // yse 0.2.0's `refreshDevices()` is the enumerate-without-opening call
    // libYSE 2.4 lacked (issue #445): recovery calls it on every attempt, and
    // relies on it never opening a stream behind the coordinator's back.
    final reachable = gateway.refreshDevices();
    expect(
      gateway.activeAudioState().sampleRate,
      0,
      reason: 'refreshDevices() must not open a device',
    );
    if (!reachable) {
      expect(gateway.audioDevices(), isEmpty);
    }
    final enumerated = gateway.audioDevices();
    if (enumerated.isEmpty) {
      // A machine with no audio hardware at all: nothing more to prove, and
      // the invariant above already holds.
      markTestSkipped(
        'no audio devices on this machine — enumeration half '
        'of the contract unchecked',
      );
      return;
    }
    // Every descriptor is usable as an identity (name + host), which is what
    // the coordinator matches a stored device on.
    expect(enumerated.every((d) => d.name.isNotEmpty), isTrue);
    expect(enumerated.every((d) => d.hostName.isNotEmpty), isTrue);
  });

  test('boot opens exactly the chosen device from an offline session, at the '
      'requested rate (#449)', () {
    if (!engineAvailable) {
      markTestSkipped(
        'libyse is not loadable here — engine contract unchecked',
      );
      return;
    }
    _closeQuietly(gateway);

    // The boot sequence `AudioDeviceCoordinator.boot` runs: request a rate,
    // start offline, list the devices, resolve, open exactly that one. Under
    // libYSE 2.4 the open had nothing to resolve against (#403); this proves
    // yse 0.2.0's refresh is enough to open on an offline session, which no
    // test against the fake can.
    gateway.initOffline();
    gateway.refreshDevices();
    var target = gateway.defaultAudioDevice();
    if (target == null || target.outputChannelNames.isEmpty) {
      markTestSkipped(
        'no platform-default output device on this machine — offline-boot '
        'open unchecked',
      );
      return;
    }
    // Ask for a rate the device reports, the way the coordinator fits the
    // session to the device before it opens (#443).
    final rate = target.sampleRates.contains(48000.0)
        ? 48000
        : target.sampleRates.first.toInt();
    _closeQuietly(gateway);
    gateway.requestedSampleRate = rate;
    gateway.initOffline();
    gateway.refreshDevices();
    expect(gateway.sessionSampleRate, rate);
    expect(
      gateway.activeAudioState().sampleRate,
      0,
      reason: 'nothing may open before the chosen device does',
    );
    target = gateway.defaultAudioDevice();
    expect(target, isNotNull, reason: 'the default survives a re-enumeration');

    // Opened by name + host — how a stored device is opened.
    gateway.openAudioDevice(target);
    expect(gateway.activeAudioState().sampleRate, rate);
    gateway.requestedSampleRate = 0;
  });

  test('a refused open is reported as a failure, not as success', () {
    if (!engineAvailable) {
      markTestSkipped(
        'libyse is not loadable here — engine contract unchecked',
      );
      return;
    }

    // libYSE 2.4 reported a refused `openDevice` only to its log and returned
    // `YSE_OK` (dart-yse #52), so `RealYseGateway` used to confirm every open
    // by reading `activeSampleRate` back. yse 0.2.0 throws instead, and the
    // read-back is gone (issue #445) — this test is what proves the engine's
    // throw reaches the device rules (design §5) as a failure to fall back
    // from, rather than a silent "success" on a device that is not playing.
    //
    // The reproducer needs a device the engine will refuse. The session sample
    // rate is locked from `initOffline()` (dart-yse #53), and a device that
    // cannot run at it refuses to open. The session is pinned to the platform
    // default's own rate, the one a boot with no stored rate fits to (#443):
    // since yse 0.3.0 an unrequested offline session runs at 48 kHz, not at
    // the previous session's rate (upstream #1033).
    //
    // A device that does not *list* the session rate is only a candidate: the
    // list is PortAudio's probe of standard rates, and many devices (an HDMI
    // output listing 44.1 kHz alone, a resampling ALSA `default`) open at 48
    // kHz anyway. So each candidate is tried in turn. One that opens must be
    // playing — an open that neither throws nor runs is the silent refusal
    // this guards against — and the first one that refuses proves the throw.
    _closeQuietly(gateway);
    gateway.initOffline();
    gateway.refreshDevices();
    final defaultRates = gateway.defaultAudioDevice()?.sampleRates ?? const [];
    if (defaultRates.isNotEmpty) {
      _closeQuietly(gateway);
      gateway.requestedSampleRate = defaultRates.first.toInt();
      gateway.initOffline();
      gateway.refreshDevices();
      gateway.requestedSampleRate = 0;
    }
    final sessionRate = gateway.sessionSampleRate;
    final candidates = gateway
        .audioDevices()
        .where(
          (d) =>
              d.outputChannelNames.isNotEmpty &&
              d.sampleRates.isNotEmpty &&
              !d.sampleRates.contains(sessionRate),
        )
        .toList();

    for (final candidate in candidates) {
      try {
        gateway.openAudioDevice(candidate);
      } on AudioDeviceException {
        // The refusal reached the bridge as a failure. And the read-back
        // agrees with the exception: nothing is open.
        expect(gateway.activeAudioState().sampleRate, 0);
        return;
      }
      expect(
        gateway.activeAudioState().sampleRate,
        isNot(0),
        reason:
            'the engine refused "${candidate.name}" on "${candidate.hostName}" '
            'without raising an error; the bridge must turn that into one',
      );
    }
    markTestSkipped(
      'no device on this machine refuses the session rate '
      '($sessionRate Hz) — silent-refusal detection unchecked',
    );
  });
}

/// Ends whatever session a previous test left running; closing an engine that
/// is not up is not a failure.
void _closeQuietly(RealYseGateway gateway) {
  try {
    gateway.close();
  } catch (_) {
    // Nothing was running.
  }
}
