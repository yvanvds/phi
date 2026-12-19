import 'package:material_ui/material_ui.dart';

import '../../design/tokens/phi_colors.dart';
import '../../design/tokens/phi_spacing.dart';
import '../../design/tokens/phi_type.dart';
import '../../design/widgets/button/phi_mini_button.dart';

/// The collapsible area at the left of the columns. Empty until the browser
/// (#692) moves in.
class TracksBrowserArea extends StatelessWidget {
  const TracksBrowserArea({
    required this.open,
    required this.width,
    required this.onToggle,
    super.key,
  });

  final bool open;

  /// The width while [open].
  final double width;

  final VoidCallback onToggle;

  static const double openWidth = 200;
  static const double closedWidth = 26;

  static const Key toggleKey = Key('TracksBrowserArea.toggle');

  @override
  Widget build(BuildContext context) => Container(
    width: open ? width : closedWidth,
    padding: const EdgeInsets.all(PhiSpacing.s0),
    decoration: const BoxDecoration(
      color: PhiColors.bg1,
      border: Border(
        top: BorderSide(color: PhiColors.line1),
        right: BorderSide(color: PhiColors.line1),
      ),
    ),
    child: Align(
      alignment: Alignment.topLeft,
      child: Row(
        children: [
          PhiMiniButton(
            key: toggleKey,
            label: open ? '‹' : '›',
            tooltip: open ? 'Hide the browser' : 'Show the browser',
            onPressed: onToggle,
          ),
          if (open) ...[
            const SizedBox(width: PhiSpacing.s1),
            Expanded(
              child: Text(
                'BROWSER',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: PhiType.caption(),
              ),
            ),
          ],
        ],
      ),
    ),
  );
}
