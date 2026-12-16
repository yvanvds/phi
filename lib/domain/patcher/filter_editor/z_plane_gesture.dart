import 'z_plane_edit.dart';
import 'z_plane_root.dart';
import 'z_plane_view.dart';

/// One pointer on a `~zplane`: which moves each drag sends (issue #485).
/// Positions are in the box's own pixels ([ZPlaneView]).
///
/// A press on a pole or a zero takes it ([selected]), and the drag moves it,
/// holding the point it was grabbed by under the pointer, kept on the plane,
/// snapped, and put on the real axis near it. A press anywhere else takes
/// nothing. The object moves the root's partner as its mirror image.
class ZPlaneGesture {
  ZPlaneGesture({required this._view, required this._roots});

  final ZPlaneView _view;
  final List<ZPlaneRoot> _roots;

  ZPlaneRoot? _root;
  double _grabX = 0;
  double _grabY = 0;
  ZPlaneEdit? _last;

  /// The root the gesture holds, or null.
  ZPlaneRoot? get selected => _root;

  /// The pointer went down at ([px], [py]). Answers the root taken, or null.
  ZPlaneRoot? down(double px, double py) {
    final root = _root = _view.hit(_roots, px, py);
    if (root == null) return null;
    final (x, y) = _view.toPixel(root.real, root.imaginary);
    _grabX = px - x;
    _grabY = py - y;
    _last = ZPlaneEdit(root.kind, root.index, root.real, root.imaginary);
    return root;
  }

  /// The pointer moved to ([px], [py]). Answers the edit to send, or null when
  /// nothing changed.
  ZPlaneEdit? moveTo(double px, double py) {
    final root = _root;
    if (root == null) return null;
    final (re, im) = _view.snappedAt(px - _grabX, py - _grabY);
    final edit = ZPlaneEdit(root.kind, root.index, re, im);
    if (edit == _last) return null;
    _last = edit;
    return edit;
  }

  /// The pointer lifted.
  void up() => _root = null;
}
