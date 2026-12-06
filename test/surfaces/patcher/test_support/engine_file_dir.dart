import 'dart:io';

/// The folder where libYSE puts a patcher file named by a **relative** path:
/// `write cues.txt` on a `.coll`, `read lines.txt` on a `.textfile` (#541).
///
/// Since libYSE 3.2 (yse 0.3.0) that is the process's working directory on
/// every platform, so a test that switches `Directory.current` to a temp
/// folder finds the file there. (libYSE 3.1 used the executable's folder on
/// Windows, upstream #1249.) A patch may also only *write* inside it: an
/// absolute or `..` name is refused.
Directory engineFileDir() => Directory.current;

/// Where a relative [name] lands, and whether a file is there now, in the
/// folders a reader might look: for a failure message that names what was
/// actually seen.
String whereIs(String name) {
  final places = {
    'engine folder': engineFileDir().path,
    'working directory': Directory.current.path,
    'executable folder': File(Platform.resolvedExecutable).parent.path,
  };
  return [
    for (final MapEntry(:key, :value) in places.entries)
      '$key $value: ${File('$value${Platform.pathSeparator}$name').existsSync() ? 'present' : 'absent'}',
  ].join('; ');
}
