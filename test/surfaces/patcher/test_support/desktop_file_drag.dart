import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Drives `desktop_drop` as the platform side does when files are dragged in
/// from the desktop (issue #654): the plugin's method channel reports where
/// the drag is, in the window's logical pixels, and the paths it drops.
///
/// Every message goes through the real binary messenger, so each
/// `DropTarget` in the tree sees it exactly as it would from GTK or Win32.
abstract final class DesktopFileDrag {
  static const String _channel = 'desktop_drop';
  static const MethodCodec _codec = StandardMethodCodec();

  /// Files dragged in from outside the window, now over [at].
  static Future<void> hover(WidgetTester tester, Offset at) async {
    await _send(tester, 'entered', [at.dx, at.dy]);
    await _send(tester, 'updated', [at.dx, at.dy]);
  }

  /// The drag left the window without dropping.
  static Future<void> leave(WidgetTester tester) => _send(tester, 'exited', 0);

  /// Files [paths] dragged to [at] and dropped there.
  static Future<void> drop(
    WidgetTester tester,
    Offset at,
    List<String> paths,
  ) async {
    await hover(tester, at);
    await _send(tester, 'performOperation', paths);
  }

  static Future<void> _send(
    WidgetTester tester,
    String method,
    Object? arguments,
  ) async {
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      _channel,
      _codec.encodeMethodCall(MethodCall(method, arguments)),
      (_) {},
    );
    await tester.pump();
  }
}
