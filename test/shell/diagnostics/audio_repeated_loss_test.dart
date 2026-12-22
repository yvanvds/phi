import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/project/app_settings/audio_settings.dart';
import 'package:phi/engine/engine.dart';
import 'package:phi/shell/diagnostics/audio_device_health.dart';
import 'package:phi/shell/diagnostics/audio_health_monitor.dart';
import 'package:phi/shell/diagnostics/notice_center.dart';

import '../../engine/test_doubles/fake_yse_gateway.dart';

/// [AudioHealthMonitor] on a real [PhiEngine]: it learns why audio went away
/// from the engine's notices alone, so a second total loss has to notify even
/// though its notice equals the first one (issue #726).
void main() {
  test('audio lost for good twice reads as lost both times', () {
    fakeAsync((async) {
      final gateway = FakeYseGateway();
      final hardware = gateway.devices;
      final engine = PhiEngine(
        gateway,
        telemetryInterval: const Duration(milliseconds: 20),
        audioRecoverySchedule: const [
          Duration(seconds: 1),
          Duration(seconds: 1),
        ],
      )..start();
      final notices = NoticeCenter.build();
      final monitor = AudioHealthMonitor(
        tick: engine.telemetry,
        readState: engine.activeAudioState,
        lastNotice: engine.lastAudioNotice,
        readRecovery: () => engine.audioRecovery,
        notices: notices,
      );
      final raised = <String>[];
      engine.lastAudioNotice.addListener(
        () => raised.add(engine.lastAudioNotice.value!.message),
      );

      void loseAudioForGood() {
        gateway.devices = const [];
        async.elapse(const Duration(milliseconds: 100));
        expect(monitor.health.value, AudioDeviceHealth.reconnecting);
        async.elapse(const Duration(seconds: 3));
        expect(engine.audioRecovery.gaveUp, isTrue);
      }

      loseAudioForGood();
      expect(monitor.health.value, AudioDeviceHealth.lost);
      // One notice for the whole run, not one per attempt.
      expect(raised, hasLength(1));

      gateway.devices = hardware;
      engine.rescanAudioDevices();
      expect(engine.activeAudioSettings, const AudioSettings());
      async.elapse(const Duration(milliseconds: 100));
      expect(monitor.health.value, AudioDeviceHealth.ok);

      loseAudioForGood();
      expect(monitor.health.value, AudioDeviceHealth.lost);
      expect(raised, hasLength(2));
      expect(raised.last, raised.first);

      monitor.dispose();
      notices.dispose();
      engine.dispose();
      gateway.dispose();
      async.flushMicrotasks();
    });
  });
}
