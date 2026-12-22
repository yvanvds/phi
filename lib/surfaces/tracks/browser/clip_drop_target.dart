import 'package:material_ui/material_ui.dart';

import '../../../design/tokens/phi_colors.dart';
import '../../../domain/project/entity_address.dart';
import '../../../engine/state/tracks/tracks_library.dart';
import 'clip_drag.dart';

/// Takes a clip or a group of clips that is dragged into [group], or to the top
/// level for `null`.
class ClipDropTarget extends StatelessWidget {
  const ClipDropTarget({
    required this.library,
    required this.group,
    required this.child,
    super.key,
  });

  final TracksLibrary library;
  final EntityAddress? group;
  final Widget child;

  @override
  Widget build(BuildContext context) => DragTarget<ClipDrag>(
    onWillAcceptWithDetails: (details) =>
        library.canMove(details.data.address, group),
    onAcceptWithDetails: (details) => library.move(details.data.address, group),
    builder: (context, dragged, _) => ColoredBox(
      color: dragged.isEmpty ? Colors.transparent : PhiColors.bg4,
      child: child,
    ),
  );
}
