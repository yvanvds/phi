import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
import 'package:phi/engine/bridge/real_patcher_gateway.dart';
import 'package:yse/yse.dart';

import '../test_support/wall_clock_wait.dart';

/// Disposing a mounted patch and mounting the next one straight away, over
/// and over, must never hang (issue #548).
///
/// On libYSE 3.1.0 it could: the sound manager's delete job freed a mounted
/// patch on the engine's one background thread while holding the manager's
/// lock, and the patch's teardown waited for a reclaim pass queued behind it
/// on that same thread. The next mount then blocked on the lock for good
/// (yvanvds/yse-soundengine#1257, fixed in libYSE 3.2.1). The tutorial asset
/// test hit it, and the app can too: closing a tutorial or a patch disposes a
/// mounted patcher, and opening the next one mounts another.
///
/// Each cycle does what made the race likely: mount a patch, add objects to it
/// block by block while it plays, take them all out again, dispose it, and
/// mount the next. On 3.1.0 this deadlocked within 2000 cycles in every run
/// tried; [_cycles] is well past that.
///
/// A deadlocked native call blocks its Dart thread, so flutter_test's timeout
/// could never fire and the suite would hang. The cycles therefore run on a
/// helper isolate, and this test's isolate fails the test once they stop
/// making progress.
void main() {
  var engineUp = false;
  // Whether the helper isolate has returned. A deadlocked one never does, and
  // closing the engine would then wait on the same lock, so it stays open and
  // the test process takes it down at exit.
  var helperDone = true;

  setUpAll(() {
    System.instance
      ..requestedSampleRate = 48000
      ..initOffline();
    engineUp = true;
  });

  tearDownAll(() {
    if (engineUp && helperDone) System.instance.close();
  });

  test(
    'a mounted patch is disposed and the next one mounted, $_cycles times',
    () async {
      final progress = ReceivePort();
      addTearDown(progress.close);
      var done = 0;
      final sinceProgress = Stopwatch()..start();
      progress.listen((cycle) {
        done = cycle as int;
        sinceProgress.reset();
      });

      final report = progress.sendPort;
      helperDone = false;
      final helper = Isolate.run(() => _remount(report))
          .whenComplete(() => helperDone = true);

      // A cycle may wait up to [wallClockDeadline] for its sound to join the
      // mix on a loaded machine; a stall past that is the deadlock.
      final stallLimit = wallClockDeadline + const Duration(seconds: 10);
      while (!helperDone && sinceProgress.elapsed < stallLimit) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(
        helperDone,
        isTrue,
        reason:
            'cycle ${done + 1} of $_cycles made no progress for '
            '${stallLimit.inSeconds} s: disposing a mounted patch and '
            'mounting the next one deadlocked the engine (#548)',
      );
      // Rethrows a failure on the helper with its own message.
      expect(await helper, _cycles);
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
}

/// How many times the helper disposes a mounted patch and mounts the next.
const _cycles = 5000;

/// Objects added and taken out again per cycle.
const _edits = 8;

/// Runs on the helper isolate: [_cycles] times mount, edit, dispose and mount
/// the next, reporting each finished cycle's number to [progress]. Returns
/// how many cycles finished.
int _remount(SendPort progress) {
  final gateway = RealPatcherGateway();
  var cycle = 0;
  try {
    var patch = _mounted(gateway);
    while (cycle < _cycles) {
      cycle++;
      waitUntil(() => gateway.isSourceReady(patch), step: () => _render(1));
      if (!gateway.isSourceReady(patch)) {
        throw StateError('cycle $cycle: the patch never joined the mix');
      }
      // Each edit publishes a new graph and hands the old one to a reclaim
      // pass on the background thread, which goes on while blocks render.
      final added = <int>[];
      for (var i = 0; i < _edits; i++) {
        added.add(gateway.createObject(patch, Obj.gFloat));
        _render(1);
      }
      for (final object in added) {
        gateway.deleteObject(patch, object);
      }
      gateway.disposeInstance(patch);
      patch = _mounted(gateway);
      _render(3);
      progress.send(cycle);
    }
  } finally {
    gateway.disposeAll();
  }
  return cycle;
}

/// A fresh `~sine 440` → `~dac` patch, mounted on master.
int _mounted(RealPatcherGateway gateway) {
  final patch = gateway.createInstance(mainOutputs: 1);
  final dac = gateway.createObject(patch, Obj.dDac);
  final sine = gateway.createObject(patch, Obj.dSine, args: '440');
  gateway
    ..connect(patch, fromHandleId: sine, outlet: 0, toHandleId: dac, inlet: 0)
    ..mountAsSource(patch);
  return patch;
}

void _render(int blocks) {
  for (var i = 0; i < blocks; i++) {
    System.instance
      ..renderOffline(1)
      ..update();
  }
}
