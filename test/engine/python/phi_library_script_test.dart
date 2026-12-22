import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/code/phi_library_script.dart';
import 'package:phi/domain/code/python_traceback.dart';

import 'python_interpreter.dart';

/// Runs [PhiLibraryScript] in the system's Python, the way the engine runs a
/// script: compiled as `<script>`, all in the same globals, and a traceback for
/// each that fails (issue #718).
void main() {
  String? python;
  late String source;

  setUpAll(() async {
    python = await findPython();
    source = File(PhiLibraryScript.asset)
        .readAsStringSync()
        .replaceAll('\r\n', '\n');
  });

  /// What [scripts] sent on the bus and the tracebacks they ended in.
  Future<({List<Object?> sent, List<String> errors})> run(
    List<String> scripts,
  ) async {
    const host = r'''
import json, sys, traceback, types
sent, errors = [], []
yse = types.ModuleType('yse')
yse.send = lambda address, value: sent.append([address, value])
sys.modules['yse'] = yse
scope = {'__name__': '__main__', '__builtins__': __builtins__}
for script in json.loads(sys.stdin.buffer.read()):
    try:
        exec(compile(script, '<script>', 'exec'), scope)
    except Exception as error:
        lines = traceback.format_exception(type(error), error, error.__traceback__.tb_next)
        errors.append(''.join(lines))
print(json.dumps({'sent': sent, 'errors': errors}))
''';
    // Out of the repo, so that `import phi` finds nothing else.
    final process = await Process.start(python!, const [
      '-I',
      '-c',
      host,
    ], workingDirectory: Directory.systemTemp.path);
    process.stdin.add(utf8.encode(jsonEncode(scripts)));
    await process.stdin.close();
    final errors = process.stderr.transform(utf8.decoder).join();
    final output = await process.stdout.transform(utf8.decoder).join();
    expect(await process.exitCode, 0, reason: await errors);
    final result = jsonDecode(output) as Map<String, Object?>;
    return (
      sent: result['sent']! as List<Object?>,
      errors: (result['errors']! as List<Object?>).cast<String>(),
    );
  }

  /// What the host and the performer do after the library went in.
  const sync = [
    "phi._sync_replace(['track.bass', 'state.verse'])",
    "phi._sync_track('track.bass', 'track', 0.8, [True], {}, {})",
    "phi._sync_state_current('verse')",
  ];

  void inPython(String description, Future<void> Function() body) =>
      test(description, () async {
        if (python == null) {
          markTestSkipped('no python interpreter found on PATH');
          return;
        }
        await body();
      });

  inPython('the library takes the sync and works in a script', () async {
    final result = await run([
      PhiLibraryScript.load(source),
      ...sync,
      'track.bass.volume = 0.5',
      'import phi\nphi.track.bass.volume = 0.25',
    ]);

    expect(result.errors, isEmpty);
    expect(result.sent, [
      ['channel.track.bass.volume', 0.5],
      ['channel.track.bass.volume', 0.25],
    ]);
  });

  inPython('any text of the library survives the way there', () async {
    const text = 'quote " \' back\\slash \t é 𝄞 \u2028 \$x';
    final result = await run([
      PhiLibraryScript.load(
        'import yse\r\n'
        'def install(scope): yse.send("text", ${jsonEncode(text)})\r\n',
      ),
    ]);

    expect(result.errors, isEmpty);
    expect(result.sent, [
      ['text', text],
    ]);
  });

  for (final (what, script, reason) in [
    (
      'cannot be read',
      PhiLibraryScript.unavailable('no such asset'),
      'no such asset',
    ),
    ('is not Python', PhiLibraryScript.load('x = 1\ndef ('), '(<phi>, line 2)'),
    (
      'fails halfway',
      PhiLibraryScript.load('track = 1\n\nnowhere'),
      "NameError: name 'nowhere' is not defined (<phi>, line 3)",
    ),
  ]) {
    inPython('a library that $what is one error, not a stream', () async {
      final result = await run([script, ...sync]);

      expect(result.errors, hasLength(1));
      final traceback = PythonTraceback.parse(result.errors.single);
      expect(traceback.summary, contains('live-code library did not load'));
      expect(traceback.summary, contains(reason));
      expect(traceback.scriptLine, isNull, reason: 'no line of the user');
    });
  }

  inPython('code that needs a missing library hears why', () async {
    final names = RegExp(r"^    '(\w+)',$", multiLine: true)
        .allMatches(source.substring(0, source.indexOf(']\n')))
        .map((match) => match.group(1)!)
        .toList();
    expect(names, containsAll(['track', 'every']));
    final uses = [
      '\ntrack.bass.play(clip.intro)',
      'var.section = "b"',
      'every(1, print)',
      '"bass" in track',
      'for t in track: pass',
      'import phi\nphi.track.bass',
      'from phi import track\ntrack.bass',
      for (final name in names) '$name.x',
    ];
    final result = await run([
      PhiLibraryScript.unavailable('no such asset'),
      ...uses,
      'import yse\nyse.send("plain", 1)',
    ]);

    expect(result.sent, [
      ['plain', 1],
    ]);
    expect(result.errors, hasLength(1 + uses.length));
    for (final error in result.errors) {
      expect(error, contains('PhiLibraryError: Phi\'s live-code library did'));
      expect(error, contains('no such asset'));
    }
    expect(PythonTraceback.parse(result.errors[1]).scriptLine, 2);
  });
}
