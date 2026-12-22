import 'dart:ui' show PointerDeviceKind;

/// The devices that a drag gesture listens to.
abstract final class PhiDragDevices {
  /// For a drag that changes something: a value, a position or a size. Without the
  /// trackpad, which stands for two fingers that scroll (issue #733). A press and
  /// drag on a touchpad comes in as a mouse.
  ///
  /// Give it as `supportedDevices` to every `GestureDetector` with such a drag, or
  /// scrolling past the control changes it.
  static final Set<PointerDeviceKind> editing = Set.unmodifiable(
    {...PointerDeviceKind.values}..remove(PointerDeviceKind.trackpad),
  );
}
