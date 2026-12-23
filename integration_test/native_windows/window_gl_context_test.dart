// ignore_for_file: invalid_use_of_internal_member, implementation_imports
import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:flutter/src/widgets/_window.dart';
import 'package:flutter/src/widgets/_window_linux.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../test/engine/test_support/wall_clock_wait.dart';
import 'linux_gl_contexts.dart';
import 'linux_window_pixels.dart';
import 'native_windows_test_binding.dart';

/// Native windows open and close at any time on Linux X11 (issue #556),
/// through the app's own runner (`linux/runner/x11_gl_contexts.cc`).
///
/// GTK draws with GLX there and the engine with EGL, on one thread that can
/// hold only one of the two. The pinned engine leaves its context behind when a
/// window opens before GTK has painted, and when the window that painted last
/// closes. The next GTK paint then ends the app: `flutter test` reports "did
/// not complete". Both orders are set up on purpose here, so a run without the
/// runner's fix fails every time.
///
/// Plain coloured windows: what is in them makes no difference.
void main() {
  NativeWindowsTestBinding.ensureInitialized();
  final x11 =
      Platform.isLinux && Platform.environment['WAYLAND_DISPLAY'] == null;

  // Opened while this file loads, as a window restored at boot would be: no
  // frame has been drawn yet, so GTK has not painted the main window.
  WindowController? atBoot;
  var paintedAtBoot = false;
  var leftBehindAtBoot = false;
  if (x11) {
    paintedAtBoot = LinuxGlContexts.glx;
    atBoot = WindowController(size: const Size(320, 240), title: 'At boot');
    leftBehindAtBoot = LinuxGlContexts.egl;
  }

  const mainColour = Color(0xFF203040);

  Widget app({
    Color main = mainColour,
    WindowController? window,
    Color inWindow = const Color(0xFF000000),
  }) => ViewAnchor(
    view: window == null
        ? null
        : Window(
            controller: window,
            child: ColoredBox(color: inWindow),
          ),
    child: ColoredBox(color: main),
  );

  ffi.Pointer<ffi.Void> handleOf(WindowController window) =>
      (window as WindowControllerLinux).windowHandle;

  // Lets GTK and the engine run for a moment, without a Flutter frame.
  Future<void> turn(WidgetTester tester) => tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 20)),
  );

  Future<void> frame(WidgetTester tester) async {
    await turn(tester);
    await tester.pump();
  }

  // The window shows [colour] on the display, not only in Flutter's layers.
  Future<void> expectShows(
    WidgetTester tester,
    WindowController window,
    Color colour,
  ) async {
    int? shown() {
      final pixels = LinuxWindowPixels.read(handleOf(window));
      return pixels?.at(pixels.width ~/ 2, pixels.height ~/ 2);
    }

    await waitUntilAsync(
      () => shown() == colour.toARGB32(),
      step: () {
        // Xvfb has no window manager to stack the windows, and X hands out no
        // pixels of a covered one. The main window can come up over [window].
        window.activate();
        return frame(tester);
      },
      pause: Duration.zero,
    );
    expect(shown(), colour.toARGB32(), reason: 'on the display');
  }

  // Closes [window] as the last one GTK painted: its context is the current
  // one, and it goes with the window.
  Future<void> closePaintedLast(
    WidgetTester tester,
    WindowController window,
  ) async {
    await tester.pumpWidget(app());
    await frame(tester);
    final handle = handleOf(window);
    final queueDraw = ffi.DynamicLibrary.process()
        .lookupFunction<
          ffi.Void Function(ffi.Pointer<ffi.Void>),
          void Function(ffi.Pointer<ffi.Void>)
        >('gtk_widget_queue_draw');
    await waitUntilAsync(
      () => LinuxGlContexts.paintedLast(handle),
      step: () {
        queueDraw(handle);
        return turn(tester);
      },
      pause: Duration.zero,
    );
    expect(LinuxGlContexts.paintedLast(handle), isTrue);

    window.destroy();
    // The engine lets go of the view a little later.
    for (var i = 0; i < 5; i++) {
      expect(LinuxGlContexts.egl, isFalse, reason: 'closed, turn $i');
      await turn(tester);
    }

    // The main window paints on.
    await tester.pumpWidget(app(main: const Color(0xFF402030)));
    await waitUntilAsync(
      () => LinuxGlContexts.glx,
      step: () => frame(tester),
      pause: Duration.zero,
    );
    expect(LinuxGlContexts.glx, isTrue, reason: 'GTK painted the main window');
    expect(tester.binding.platformDispatcher.views, hasLength(1));
  }

  testWidgets('a window opened before the main window has painted shows, '
      'and closes', (tester) async {
    final window = atBoot!;
    addTearDown(window.destroy);
    expect(paintedAtBoot, isFalse, reason: 'opened before GTK painted');
    expect(leftBehindAtBoot, isFalse, reason: 'no EGL context left behind');

    const colour = Color(0xFF20C040);
    await tester.pumpWidget(app(window: window, inWindow: colour));
    await expectShows(tester, window, colour);
    await closePaintedLast(tester, window);
  }, skip: !x11);

  testWidgets('windows open and close, one after another, with the main '
      'window painted', (tester) async {
    await tester.pumpWidget(app());
    await waitUntilAsync(
      () => LinuxGlContexts.glx,
      step: () => frame(tester),
      pause: Duration.zero,
    );

    for (var i = 0; i < 4; i++) {
      expect(LinuxGlContexts.glx, isTrue, reason: 'GTK has painted');
      final window = WindowController(
        size: Size(320.0 + 40 * i, 240),
        title: 'Window $i',
      );
      addTearDown(window.destroy);
      expect(LinuxGlContexts.egl, isFalse, reason: 'window $i opened');
      expect(
        LinuxGlContexts.glx,
        isTrue,
        reason: "window $i opened: GTK's context is back",
      );

      final colour = Color.fromARGB(0xFF, 0x20, 0x30 + 0x20 * i, 0xC0);
      await tester.pumpWidget(app(window: window, inWindow: colour));
      await expectShows(tester, window, colour);
      await closePaintedLast(tester, window);
    }
  }, skip: !x11);
}
