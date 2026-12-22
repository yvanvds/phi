import 'dart:io';

/// The first working interpreter among `python3` / `python`, or null if neither
/// is on PATH (never on CI's Ubuntu runner).
Future<String?> findPython() async {
  for (final candidate in const ['python3', 'python']) {
    try {
      final probe = await Process.run(candidate, const ['--version']);
      if (probe.exitCode == 0) return candidate;
    } on ProcessException {
      // Not on PATH — try the next candidate.
    }
  }
  return null;
}
