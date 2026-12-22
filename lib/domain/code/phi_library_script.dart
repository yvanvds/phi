import 'dart:convert';

/// The script that puts the `phi` library (`python/phi/__init__.py`) into a new
/// Python interpreter (design `docs/design/live-coding.md` §3).
///
/// A library that does not load must not turn everything after it into a
/// `NameError`. So the script then leaves stand-ins behind: the host's
/// `phi._sync_…` calls do nothing, and `track`, `clip` and the other names say
/// why they do not work as soon as code uses one.
abstract final class PhiLibraryScript {
  /// Where the app bundles the library.
  static const String asset = 'python/phi/__init__.py';

  /// Loads the library from [source].
  static String load(String source) => _boot(source: source);

  /// For when the source could not be read, because of [reason]: only the
  /// stand-ins.
  static String unavailable(String reason) => _boot(reason: reason);

  /// Whether [traceback] says that the library did not load, and not that code
  /// used one of the stand-ins.
  static bool isLoadError(String traceback) => _loadFrame.hasMatch(traceback);

  static final RegExp _loadFrame = RegExp(
    'File "$_bootFile", line \\d+, in load_phi\\b',
  );

  static const String _bootFile = '<phi boot>';

  static String _boot({String? source, String? reason}) =>
      'exec(compile(${_literal(_bootSource)}, "$_bootFile", "exec"), '
      '{"__name__": "__main__", "scope": globals(), '
      '"source": ${_literal(source)}, "reason": ${_literal(reason)}})';

  /// A JSON string is a Python string too.
  static String _literal(String? text) =>
      text == null ? 'None' : jsonEncode(text);

  static const String _bootSource = r'''
import sys

NAMES = (
    'track', 'voice', 'clip', 'mix', 'fx', 'patch', 'domain', 'var', 'state',
    'every', 'after',
)


class PhiLibraryError(RuntimeError):
    pass


class Missing:
    """Stands in for a name of the library and says why it is not there."""

    def _fail(self, *_args, **_options):
        raise PhiLibraryError(message)

    __call__ = __iter__ = __contains__ = __setattr__ = _fail

    def __getattr__(self, name):
        if name.startswith('__') and name.endswith('__'):
            raise AttributeError(name)
        self._fail()


def missing_attribute(name):
    if name.startswith('_sync_'):
        return lambda *_args: None
    if name.startswith('__') and name.endswith('__'):
        raise AttributeError(name)
    raise PhiLibraryError(message)


def describe(error):
    text = '%s: %s' % (type(error).__name__, error)
    frame = error.__traceback__
    while frame.tb_next is not None:
        frame = frame.tb_next
    if frame.tb_frame.f_code.co_filename == '<phi>':
        text += ' (<phi>, line %d)' % frame.tb_lineno
    return text


def load_phi():
    global message, reason
    phi = type(sys)('phi')
    if source is not None:
        try:
            exec(compile(source, '<phi>', 'exec'), phi.__dict__)
            phi.install(scope)
        except Exception as error:
            reason = describe(error)
    if reason is not None:
        message = (
            "Phi's live-code library did not load, so track, clip and its other "
            'names do not work. ' + reason
        )
        phi = type(sys)('phi')
        phi.__getattr__ = missing_attribute
        for name in NAMES:
            scope[name] = Missing()
            setattr(phi, name, scope[name])
    sys.modules['phi'] = phi
    scope['phi'] = phi
    if reason is not None:
        raise PhiLibraryError(message)


load_phi()
''';
}
