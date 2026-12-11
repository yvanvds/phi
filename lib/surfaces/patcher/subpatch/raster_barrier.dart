import 'dart:ui' as ui;

/// Waits for the raster thread to finish every frame the UI thread has handed
/// it so far — so a native window can be destroyed with no frame of its still
/// being presented (issue #638).
///
/// On Linux, destroying a window disposes its renderer on the platform thread,
/// and the renderer clears the mutex the raster thread holds while it
/// composites a frame for that view. When the two meet, GLib aborts the app
/// (`g_mutex_clear() called on uninitialised or locked mutex`,
/// flutter/flutter#196679). Under Xvfb the same overlap can end in a GLX
/// `BadAccess` instead, when the platform thread makes current a GL context
/// the raster thread still holds. A busy machine widens the window for it: the
/// raster thread falls a frame behind.
///
/// The raster thread runs its tasks in order, and a frame's draw is queued on
/// it at the end of that frame on the UI thread. So once the frame that took a
/// window's widgets out of the tree has ended, a picture rasterized *after*
/// it comes back only when every earlier frame — the last one drawn into the
/// window among them — has been presented.
abstract final class RasterBarrier {
  /// Completes once every frame queued for the raster thread before this call
  /// has been presented.
  ///
  /// Only for [view]s the engine draws into. A view whose id the engine does
  /// not know (the stand-in windows of `flutter_test`) has no frame in flight,
  /// and there the raster round trip would never come back inside a
  /// fake-async test, so this completes at once. The id, not the object: a
  /// test binding hands out its own wrappers of the engine's views.
  static Future<void> untilDrawn(ui.FlutterView view) async {
    final engineViews = ui.PlatformDispatcher.instance.views;
    if (!engineViews.any((v) => v.viewId == view.viewId)) return;
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder);
    final picture = recorder.endRecording();
    try {
      final image = await picture.toImage(1, 1);
      image.dispose();
    } finally {
      picture.dispose();
    }
  }
}
