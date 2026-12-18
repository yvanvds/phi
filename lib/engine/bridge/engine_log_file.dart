import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:yse/yse.dart';

import '../../core/per_user_folders.dart';

/// Points libYSE's own log file at the per-user logs folder, so the engine
/// leaves nothing in the folder Phi was launched from (issue #594).
///
/// libYSE names its log file relative to the working directory
/// ([defaultFileName] by default). Since yse 0.4.0 it creates the file with the
/// first message written to it, never while `Log.messages` has a listener, and
/// `System.close()` closes it. So Phi, which listens, normally has no engine
/// log file at all. A message logged before the engine's stream has a listener,
/// or after the last one is gone, still goes to the file, and without a pin
/// that is a `YSElog.txt` in a shortcut's "Start in" folder or the user's home.
///
/// [pin] sets `Log.logfile` to an absolute [path] next to the session logs.
/// An engine before libYSE 3.3 (a local build behind `YSE_DLL_PATH`) creates
/// the default file in the working directory on the first touch of its log,
/// which the setter is; [pin] deletes that file again when it was not there
/// before. A file that was already there, such as one an older Phi left, stays
/// untouched. Call [pin] before anything else touches `package:yse`. Calling
/// it again is harmless.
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

  /// Points the engine log at [path] and removes the default file an older
  /// engine's switch leaves in [workingDirectory].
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
