import 'dart:async';
import 'dart:isolate';

import 'package:yse/yse.dart';

/// Renders the running offline session from an isolate of its own, one
/// callback every [period], the way a sound card's audio thread renders a live
/// one (issue #675).
///
/// An offline session otherwise only renders when the test's own isolate says
/// so, which never shows what happens while Phi is busy on its side.
///
/// [stop] it before the session closes.
class BackgroundRenderer {
  BackgroundRenderer._(this._helper, this._stop);

  /// The time between two callbacks.
  static const Duration period = Duration(milliseconds: 10);

  /// The blocks of one callback, close to [period] of sound at 48 kHz.
  static const int _blocks = 4;

  final Future<void> _helper;
  final SendPort _stop;

  /// Starts rendering; completes once the helper isolate runs.
  static Future<BackgroundRenderer> start() async {
    final ready = ReceivePort();
    final port = ready.sendPort;
    final helper = Isolate.run(() => _render(port));
    final stop = await ready.first as SendPort;
    return BackgroundRenderer._(helper, stop);
  }

  /// Ends the rendering; completes after the last block.
  Future<void> stop() {
    _stop.send(null);
    return _helper;
  }

  static Future<void> _render(SendPort ready) async {
    final stop = ReceivePort();
    ready.send(stop.sendPort);
    final stopped = stop.first;
    var running = true;
    unawaited(stopped.then((_) => running = false));
    while (running) {
      System.instance.renderOffline(_blocks);
      await Future<void>.delayed(period);
    }
  }
}
