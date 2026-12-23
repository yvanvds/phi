import 'dart:ffi' as ffi;

/// Which OpenGL contexts the GTK thread holds on X11 (Linux only) — GTK draws
/// with GLX, the engine with EGL, and a thread can hold a context of only one
/// of the two (#556).
///
/// Dart runs on the GTK thread at the pinned engine, so what these calls see
/// is what GTK sees at its next paint.
abstract final class LinuxGlContexts {
  static final ffi.DynamicLibrary _process = ffi.DynamicLibrary.process();

  static final _Get _eglGetCurrentContext = ffi.DynamicLibrary.open(
    'libEGL.so.1',
  ).lookupFunction<_Get, _Get>('eglGetCurrentContext');

  static final _Get _glXGetCurrentContext = ffi.DynamicLibrary.open(
    'libGL.so.1',
  ).lookupFunction<_Get, _Get>('glXGetCurrentContext');

  static final _Get _gdkGetCurrent = _process.lookupFunction<_Get, _Get>(
    'gdk_gl_context_get_current',
  );
  static final _Of _contextWindow = _lookupOf('gdk_gl_context_get_window');
  static final _Of _toplevel = _lookupOf('gdk_window_get_toplevel');
  static final _Of _gdkWindowOf = _lookupOf('gtk_widget_get_window');

  static _Of _lookupOf(String name) => _process.lookupFunction<_Of, _Of>(name);

  /// Whether an EGL context is current. GTK's next paint ends the app if so.
  static bool get egl => _eglGetCurrentContext() != ffi.nullptr;

  /// Whether a GLX context is current: GTK has painted, and the window it
  /// painted last is still there.
  static bool get glx => _glXGetCurrentContext() != ffi.nullptr;

  /// Whether the `GtkWindow` at [gtkWindow] is the one GTK painted last.
  static bool paintedLast(ffi.Pointer<ffi.Void> gtkWindow) {
    final context = _gdkGetCurrent();
    if (context == ffi.nullptr) return false;
    return _toplevel(_contextWindow(context)) == _gdkWindowOf(gtkWindow);
  }
}

typedef _Get = ffi.Pointer<ffi.Void> Function();
typedef _Of = ffi.Pointer<ffi.Void> Function(ffi.Pointer<ffi.Void>);
