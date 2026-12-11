import 'package:path/path.dart' as p;

/// Whether a file is a sound file the engine plays from disk (issue #654).
///
/// Read off the extension alone, case ignored: the formats the engine's
/// sound file reader opens. A file that turns out not to open is still
/// refused by the object that tries, with a line in the log.
abstract final class SoundFileName {
  /// The extensions taken as sound files, lower case, without the dot.
  static const Set<String> extensions = {
    'wav',
    'wave',
    'aif',
    'aiff',
    'aifc',
    'flac',
    'ogg',
    'oga',
    'opus',
    'mp3',
  };

  /// Whether [path] names a sound file.
  static bool matches(String path) {
    final ext = p.extension(path).toLowerCase();
    return ext.length > 1 && extensions.contains(ext.substring(1));
  }
}
