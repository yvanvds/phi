import 'package:path/path.dart' as p;
import 'package:yse/yse.dart';

/// Pins libYSE's own log file (`YSElog.txt`) to an absolute path in the
/// **current** working directory. Call it before a test moves
/// `Directory.current` into a temp folder it later deletes (issue #592).
///
/// libYSE names its log file relative to the working directory (`YSElog.txt`
/// by default) and opens it the first time the log is touched — `Log.instance`
/// or the first `System.init*` — even while `Log.messages` routes the
/// messages elsewhere. It then keeps the file open for the rest of the
/// process: `System.close()` does not close it; only a new
/// [Log.logfile] does. A test that starts the engine after changing into a
/// temp folder therefore leaves `YSElog.txt` open inside it, and Windows
/// refuses to delete a folder holding an open file (errno 32).
///
/// Making the path absolute here keeps the file where every other test in the
/// process has it, whatever working directory the test moves to next.
void pinEngineLogFile() {
  Log.instance.logfile = p.absolute(Log.instance.logfile);
}
