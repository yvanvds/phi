import 'package:material_ui/material_ui.dart';

import '../../../design/tokens/phi_colors.dart';
import '../../../design/tokens/phi_spacing.dart';
import '../../../design/tokens/phi_type.dart';
import 'browser_menu_button.dart';
import 'browser_model.dart';
import 'browser_row.dart';

/// A heading in the browser. A click opens or closes what is under it.
class BrowserHeading extends StatelessWidget {
  const BrowserHeading({
    required this.model,
    required this.title,
    this.depth = 0,
    this.menu = const {},
    super.key,
  });

  final BrowserModel model;

  /// One of the titles in [BrowserModel].
  final String title;

  final int depth;

  /// The items of its menu. Without any there is no button for it.
  final Map<String, VoidCallback?> menu;

  /// On the heading called [title].
  static Key keyFor(String title) => Key('BrowserHeading.$title');

  @override
  Widget build(BuildContext context) => SizedBox(
    key: keyFor(title),
    height: BrowserRow.height,
    child: Row(
      children: [
        SizedBox(width: depth * BrowserRow.indent),
        Expanded(
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => model.toggle(title),
              child: Row(
                children: [
                  Icon(
                    model.isOpen(title)
                        ? Icons.expand_more
                        : Icons.chevron_right,
                    size: 14,
                    color: PhiColors.fg2,
                  ),
                  const SizedBox(width: PhiSpacing.s0),
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: PhiType.caption(),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (menu.isNotEmpty) BrowserMenuButton(items: menu),
      ],
    ),
  );
}
