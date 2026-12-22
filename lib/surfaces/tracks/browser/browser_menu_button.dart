import 'package:material_ui/material_ui.dart';

import '../../../design/tokens/phi_colors.dart';
import '../../../design/widgets/button/phi_mini_button.dart';

/// The `⋯` of a row or heading in the browser. It opens a menu of [items], each with
/// what it does, or `null` when that cannot be done now.
class BrowserMenuButton extends StatelessWidget {
  const BrowserMenuButton({required this.items, super.key});

  final Map<String, VoidCallback?> items;

  /// Opens a menu of [items] at [position], a global one, and carries out what is
  /// picked.
  static Future<void> show(
    BuildContext context,
    Offset position,
    Map<String, VoidCallback?> items,
  ) async {
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final picked = await showMenu<VoidCallback>(
      context: context,
      color: PhiColors.bg2,
      position: RelativeRect.fromRect(
        overlay.globalToLocal(position) & Size.zero,
        Offset.zero & overlay.size,
      ),
      items: [
        for (final MapEntry(key: label, value: action) in items.entries)
          PopupMenuItem(
            enabled: action != null,
            value: action,
            child: Text(label),
          ),
      ],
    );
    if (context.mounted) picked?.call();
  }

  @override
  Widget build(BuildContext context) => PhiMiniButton(
    label: '⋯',
    onPressed: () {
      final box = context.findRenderObject()! as RenderBox;
      show(context, box.localToGlobal(box.size.bottomLeft(Offset.zero)), items);
    },
  );
}
