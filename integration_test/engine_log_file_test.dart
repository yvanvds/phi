import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:phi/engine/bridge/engine_log_file.dart';
import 'package:phi/engine/bridge/real_engine_log_source.dart';
import 'package:phi/engine/bridge/real_yse_gateway.dart';
import 'package:yse/yse.dart';

import '../test/engine/test_support/midi_machine_lock.dart';

/// The real engine leaves no log file in the folder Phi was launched from
/// (issue #594).
///
/// libYSE writes a message nobody listens for to its log file, `YSElog.txt` in
/// the working directory by default. The app pins the log to the per-user logs
/// folder before anything touches the engine. This walk does the same boot in a
/// fresh working directory: pin, subscribe `Log.messages` as the engine does,
/// start and stop a session, then log a message with no listener left. Then
/// the working directory must be empty, and deleting it must succeed. On
/// Windows a file still held open there would fail the delete (errno 32), as
/// it did in #592.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('booting the engine from any folder leaves no YSElog.txt in it', (
    tester,
  ) async {
    final launch = Directory.systemTemp.createTempSync('engine_log_launch_');
    // Left behind on purpose: the engine holds the log it opens for the last
    // message below until a session closes, so on Windows this folder cannot
    // be deleted while the test runs.
    final logs = Directory.systemTemp.createTempSync('engine_log_logs_').path;
    final previous = Directory.current;
    StreamSubscription<String>? messages;
    // A session opens every MIDI input the machine lists (#645).
    await MidiMachineLock.acquire();
    addTearDown(MidiMachineLock.release);
    try {
      Directory.current = launch;

      EngineLogFile(directory: logs, workingDirectory: launch.path).pin();
      messages = const RealEngineLogSource().messages.listen((_) {});
      final gateway = RealYseGateway()
        ..requestedSampleRate = 48000
        ..initOffline();
      gateway.close();

      expect(
        launch.listSync().map((e) => p.basename(e.path)),
        isEmpty,
        reason: 'nothing of the engine lands in the launch folder',
      );
      final engineLog = File(p.join(logs, EngineLogFile.fileName));
      expect(
        engineLog.existsSync(),
        isFalse,
        reason: 'no file while the app listens (yse 0.4.0)',
      );
      await messages.cancel();
      Log.instance.sendMessage('nobody listens');
      expect(
        engineLog.existsSync(),
        isTrue,
        reason: 'the engine logs next to the session logs instead',
      );
      expect(launch.listSync(), isEmpty, reason: 'still nothing here');
      if (Platform.isLinux) {
        final held = Directory('/proc/self/fd')
            .listSync()
            .map((fd) {
              try {
                return Link(fd.path).targetSync();
              } on FileSystemException {
                return '';
              }
            })
            .where(
              (target) =>
                  p.isAbsolute(target) && p.isWithin(launch.path, target),
            )
            .toList();
        expect(held, isEmpty, reason: 'no file in the launch folder is open');
      }
    } finally {
      await messages?.cancel();
      Directory.current = previous;
    }

    // On Windows this throws while the engine holds a file in the folder.
    launch.deleteSync(recursive: true);
    expect(launch.existsSync(), isFalse);
  });
}
