import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:yse/yse.dart';

import '../../core/per_user_folders.dart';

/// Points libYSE's own log file at the per-user logs folder, so the engine
/// leaves nothing in the folder Phi was launched from (issue #594).
///
/// libYSE names its log file relative to the working directory
/// ([defaultFileName] by default) and creates it the first time the log is
/// touched, even while `Log.messages` routes the messages into Phi's unified
/// log. It keeps that file open for the rest of the process: `System.close()`
/// does not close it, only a new `Log.logfile` does (yvanvds/dart-yse#141).
/// Without a pin, an installed Phi left an empty `YSElog.txt` in a shortcut's
/// "Start in" folder or the user's home, held open (and locked on Windows)
/// until exit.
///
/// [pin] sets `Log.logfile` to an absolute [path] next to the session logs.
/// The setter is the first touch of the log, and libYSE still creates the
/// default file in the working directory (holding only its start-of-log
/// header) before it switches and closes it; [pin] deletes that file again
/// when it was not there before. A file that was already there, such as one an
/// older Phi left, stays untouched. Call [pin] before anything else touches
/// `package:yse`. Calling it again is harmless.
class EngineLogFile {
  /// Binds the pin to a logs [directory] and the [workingDirectory] whose
  /// stray default file it removes. [setLogfile] stands in for the engine's
  /// `Log.logfile` setter in tests that run without the native library.
  EngineLogFile({
    required this.directory,
    required this.workingDirectory,
    void Function(String path)? setLogfile,
  }) : _setLogfile = setLogfile ?? _setEngineLogfile;

  /// The pin for the running app: the per-user logs folder
  /// ([PerUserFolders.logsDirectory]) and the process working directory.
  factory EngineLogFile.production() => EngineLogFile(
    directory: PerUserFolders.host().logsDirectory(),
    workingDirectory: Directory.current.path,
  );

  /// The file name libYSE logs to until [pin] runs, relative to the working
  /// directory.
  static const String defaultFileName = 'YSElog.txt';

  /// The engine log's file name inside [directory]. It is not a `phi-*.log`
  /// session file, so session-log rotation never takes it for one.
  static const String fileName = 'yse-engine.log';

  /// The folder the engine log goes to.
  final String directory;

  /// The folder libYSE would otherwise log to.
  final String workingDirectory;

  final void Function(String path) _setLogfile;

  /// The absolute path the engine logs to once [pin] has run.
  String get path => p.absolute(p.join(directory, fileName));

  /// Points the engine log at [path] and removes the default file the switch
  /// leaves in [workingDirectory].
  void pin() {
    final stray = File(p.join(workingDirectory, defaultFileName));
    final strayExisted = stray.existsSync();
    try {
      Directory(directory).createSync(recursive: true);
    } on FileSystemException {
      // libYSE then fails to open the file, silently. The messages still reach
      // the unified log through `Log.messages`; only the fallback sink is lost.
    }
    _setLogfile(path);
    if (strayExisted) return;
    try {
      if (stray.existsSync()) stray.deleteSync();
    } on FileSystemException {
      // A file we cannot remove is the pre-#594 state, not a reason to fail
      // the boot.
    }
  }

  static void _setEngineLogfile(String path) => Log.instance.logfile = path;
}
