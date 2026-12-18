import 'package:path/path.dart' as p;
import 'package:yse/yse.dart';

/// Pins libYSE's own log file (`YSElog.txt`) to an absolute path in the
/// **current** working directory. Call it before a test moves
/// `Directory.current` into a temp folder it later deletes (issue #592).
///
/// libYSE names its log file relative to the working directory (`YSElog.txt`
/// by default) and opens it with the first message written to it, which is any
/// message logged while `Log.messages` has no listener (since yse 0.4.0; before,
/// any touch of the log opened it). It then keeps the file open until
/// `System.close()`. A test that logs after changing into a temp folder can
/// therefore leave `YSElog.txt` open inside it, and Windows refuses to delete a
/// folder holding an open file (errno 32).
///
/// Making the path absolute here keeps the file where every other test in the
/// process has it, whatever working directory the test moves to next.
void pinEngineLogFile() {
  Log.instance.logfile = p.absolute(Log.instance.logfile);
}
