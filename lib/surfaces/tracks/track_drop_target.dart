import 'package:material_ui/material_ui.dart';

import '../../design/tokens/phi_colors.dart';
import '../../engine/state/tracks/tracks_controller.dart';
import 'track_drag.dart';
import 'track_drop_spot.dart';

/// Takes a dragged column. Its left half is the place [leading], its right half
/// [trailing]; without [trailing] all of it is [leading].
///
/// It shows where the column would go: a line at that side, or a frame. It shows
/// nothing when the drop would change nothing, but still takes it, so that a
/// column let go over itself does not land in what is around it.
class TrackDropTarget extends StatefulWidget {
  const TrackDropTarget({
    required this.controller,
    required this.leading,
    required this.child,
    this.trailing,
    this.forReturns = false,
    super.key,
  });

  final TracksController controller;
  final TrackDropSpot leading;
  final TrackDropSpot? trailing;

  /// Whether this is among the returns. Those and the tracks do not mix.
  final bool forReturns;

  final Widget child;

  @override
  State<TrackDropTarget> createState() => _TrackDropTargetState();
}

class _TrackDropTargetState extends State<TrackDropTarget> {
  /// The side under the pointer: `true` for trailing. `null` when a drop would
  /// do nothing.
  bool? _side;

  bool _sideAt(Offset global) {
    if (widget.trailing == null) return false;
    final box = context.findRenderObject()! as RenderBox;
    return box.globalToLocal(global).dx >= box.size.width / 2;
  }

  TrackDropSpot _spotOn(bool side) => side ? widget.trailing! : widget.leading;

  void _onMove(DragTargetDetails<TrackDrag> details) {
    if (details.data.isReturn != widget.forReturns) return;
    final side = _sideAt(details.offset);
    final spot = _spotOn(side);
    final changes = widget.controller.canMove(
      details.data.address,
      group: spot.group?.address,
      before: spot.before?.address,
    );
    _show(changes ? side : null);
  }

  void _onAccept(DragTargetDetails<TrackDrag> details) {
    _show(null);
    final spot = _spotOn(_sideAt(details.offset));
    widget.controller.move(
      details.data.address,
      group: spot.group?.address,
      before: spot.before?.address,
    );
  }

  void _show(bool? side) {
    if (side != _side) setState(() => _side = side);
  }

  @override
  Widget build(BuildContext context) {
    final side = _side;
    return DragTarget<TrackDrag>(
      onWillAcceptWithDetails: (details) =>
          details.data.isReturn == widget.forReturns,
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
    if (widget.trailing == null) return const Border.fromBorderSide(line);
    return side ? const Border(right: line) : const Border(left: line);
  }
}
