import 'package:material_ui/material_ui.dart';

import '../../design/tokens/phi_colors.dart';

/// Takes a dragged [T] on its left or right half, or as a whole when it has no
/// [sides].
///
/// It shows where the drop would go: a line at that side, or a frame. It shows
/// nothing when the drop would change nothing, but still takes it, so that a
/// thing let go over itself does not land in what is around it.
class SideDropTarget<T extends Object> extends StatefulWidget {
  const SideDropTarget({
    required this.accepts,
    required this.canDrop,
    required this.onDrop,
    required this.child,
    this.sides = true,
    super.key,
  });

  /// Whether the drag belongs here at all. If not, the target around this one
  /// gets it.
  final bool Function(T data) accepts;

  /// Whether a drop on the right half ([trailing]) or the left would change
  /// anything.
  final bool Function(T data, {required bool trailing}) canDrop;

  /// Carries out a drop at [position], a global one.
  final void Function(
    T data, {
    required bool trailing,
    required Offset position,
  })
  onDrop;

  /// Whether the halves differ. If not, `trailing` is always `false`.
  final bool sides;

  final Widget child;

  @override
  State<SideDropTarget<T>> createState() => _SideDropTargetState<T>();
}

class _SideDropTargetState<T extends Object> extends State<SideDropTarget<T>> {
  /// The side under the pointer: `true` for trailing. `null` when a drop would
  /// do nothing.
  bool? _side;

  bool _sideAt(Offset global) {
    if (!widget.sides) return false;
    final box = context.findRenderObject()! as RenderBox;
    return box.globalToLocal(global).dx >= box.size.width / 2;
  }

  void _onMove(DragTargetDetails<T> details) {
    if (!widget.accepts(details.data)) return;
    final side = _sideAt(details.offset);
    _show(widget.canDrop(details.data, trailing: side) ? side : null);
  }

  void _onAccept(DragTargetDetails<T> details) {
    _show(null);
    widget.onDrop(
      details.data,
      trailing: _sideAt(details.offset),
      position: details.offset,
    );
  }

  void _show(bool? side) {
    if (side != _side) setState(() => _side = side);
  }

  @override
  Widget build(BuildContext context) {
    final side = _side;
    return DragTarget<T>(
      onWillAcceptWithDetails: (details) => widget.accepts(details.data),
      onMove: _onMove,
      onLeave: (_) => _show(null),
      onAcceptWithDetails: _onAccept,
      builder: (context, _, _) => Stack(
        fit: StackFit.passthrough,
        children: [
          widget.child,
          if (side != null)
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(border: _borderFor(side)),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Border _borderFor(bool side) {
    const line = BorderSide(color: PhiColors.lineHot, width: 2);
    if (!widget.sides) return const Border.fromBorderSide(line);
    return side ? const Border(right: line) : const Border(left: line);
  }
}
