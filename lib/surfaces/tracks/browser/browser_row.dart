import 'package:material_ui/material_ui.dart';

import '../../../design/tokens/phi_colors.dart';
import '../../../design/tokens/phi_spacing.dart';
import '../../../design/tokens/phi_type.dart';
import '../../../design/widgets/inline_editable_text/inline_editable_text.dart';
import '../drag_label.dart';
import 'browser_menu_button.dart';

/// One thing in the browser: its name, which can be dragged, a [note] about it, and
/// a menu that a right-click opens too.
class BrowserRow extends StatelessWidget {
  const BrowserRow({
    required this.label,
    required this.drag,
    this.tooltip,
    this.leading,
    this.note,
    this.isDimmed = false,
    this.depth = 1,
    this.menu = const {},
    this.renaming = false,
    this.onTap,
    this.onRename,
    this.onRenameDone,
    super.key,
  });

  final String label;

  /// What a drop target gets.
  final Object drag;

  final String? tooltip;

  /// In front of the name.
  final Widget? leading;

  /// A few words behind the name.
  final String? note;

  final bool isDimmed;
  final int depth;

  /// The items of its menu. Without any there is no menu.
  final Map<String, VoidCallback?> menu;

  /// Whether the name is being edited.
  final bool renaming;

  final VoidCallback? onTap;
  final ValueChanged<String>? onRename;
  final VoidCallback? onRenameDone;

  static const double height = 22;

  /// How much a level of [depth] moves it to the right.
  static const double indent = PhiSpacing.s2;

  /// On the row of [id]: an address, or the section and label of a device.
  static Key keyFor(Object id) => Key('BrowserRow.$id');

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onSecondaryTapUp: menu.isEmpty
        ? null
        : (details) =>
              BrowserMenuButton.show(context, details.globalPosition, menu),
    child: SizedBox(
      height: height,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(width: depth * indent),
          Expanded(child: renaming ? _editor() : _handle()),
          if (menu.isNotEmpty) Center(child: BrowserMenuButton(items: menu)),
        ],
      ),
    ),
  );

  Widget _editor() => Align(
    alignment: Alignment.centerLeft,
    child: InlineEditableText(
      value: label,
      startsEditing: true,
      onChanged: (name) => onRename?.call(name),
      onEditingDone: onRenameDone,
      style: PhiType.monoS().copyWith(color: PhiColors.fg0),
    ),
  );

  Widget _handle() {
    final content = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: _content(),
    );
    final tooltip = this.tooltip;
    return Draggable<Object>(
      data: drag,
      dragAnchorStrategy: pointerDragAnchorStrategy,
      feedback: DragLabel(label),
      child: MouseRegion(
        cursor: SystemMouseCursors.grab,
        child: tooltip == null
            ? content
            : Tooltip(
                message: tooltip,
                waitDuration: const Duration(milliseconds: 600),
                child: content,
              ),
      ),
    );
  }

  Widget _content() => LayoutBuilder(
    builder: (context, constraints) => Row(
      children: [
        if (leading case final leading?) ...[
          leading,
          const SizedBox(width: PhiSpacing.s0),
        ],
        Expanded(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: PhiType.monoS().copyWith(
              color: isDimmed ? PhiColors.fg3 : PhiColors.fg0,
            ),
          ),
        ),
        if (note case final note?)
          // At the right, and never more than half of the row.
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: constraints.maxWidth / 2),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: PhiSpacing.s1),
              child: Text(
                note,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: PhiType.monoS().copyWith(color: PhiColors.fg2),
              ),
            ),
          ),
      ],
    ),
  );
}
