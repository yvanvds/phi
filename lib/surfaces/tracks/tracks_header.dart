import 'package:material_ui/material_ui.dart';

import '../../design/tokens/phi_colors.dart';
import '../../design/tokens/phi_spacing.dart';
import '../../design/tokens/phi_type.dart';
import '../../design/widgets/button/phi_mini_button.dart';
import '../../engine/state/tracks/tracks_controller.dart';

/// The top row of the Tracks surface, with the `+` menu that adds a track, a
/// group or a return.
class TracksHeader extends StatelessWidget {
  const TracksHeader({required this.controller, super.key});

  final TracksController controller;

  static const Key addKey = Key('TracksHeader.add');

  Future<void> _openMenu(BuildContext context) async {
    final button = context.findRenderObject()! as RenderBox;
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final corner = button.localToGlobal(
      button.size.bottomLeft(Offset.zero),
      ancestor: overlay,
    );
    final add = await showMenu<VoidCallback>(
      context: context,
      color: PhiColors.bg2,
      position: RelativeRect.fromRect(
        corner & Size.zero,
        Offset.zero & overlay.size,
      ),
      items: [
        PopupMenuItem(
          value: controller.addTrack,
          child: const Text('add track'),
        ),
        PopupMenuItem(
          value: controller.addGroup,
          child: const Text('add group'),
        ),
        PopupMenuItem(
          value: controller.addReturn,
          child: const Text('add return'),
        ),
      ],
    );
    add?.call();
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(
      horizontal: PhiSpacing.s2,
      vertical: PhiSpacing.s1,
    ),
    child: Row(
      children: [
        Text('TRACKS', style: PhiType.caption()),
        const SizedBox(width: PhiSpacing.s2),
        Builder(
          builder: (context) => PhiMiniButton(
            key: addKey,
            label: '+',
            tooltip: 'Add a track, group or return',
            onPressed: () => _openMenu(context),
          ),
        ),
      ],
    ),
  );
}
