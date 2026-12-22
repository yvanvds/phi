import 'package:material_ui/material_ui.dart';

import '../../design/gestures/phi_drag_devices.dart';
import '../../design/tokens/phi_colors.dart';
import '../../design/tokens/phi_spacing.dart';
import '../../design/widgets/button/phi_mini_button.dart';

/// The area below the columns that shows more about what is selected, under a
/// [header]. It can be collapsed, and resized by dragging its top edge.
class TracksDetailArea extends StatelessWidget {
  const TracksDetailArea({
    required this.open,
    required this.height,
    required this.onToggle,
    required this.onResize,
    required this.header,
    required this.child,
    super.key,
  });

  final bool open;

  /// The height while [open].
  final double height;

  final VoidCallback onToggle;

  /// Reports by how much a drag makes the area taller.
  final ValueChanged<double> onResize;

  /// Next to the button that opens and closes it, always in view.
  final Widget header;

  /// The content, built only while [open].
  final Widget child;

  static const double minHeight = 72;
  static const double closedHeight = 26;

  static const Key toggleKey = Key('TracksDetailArea.toggle');
  static const Key resizeKey = Key('TracksDetailArea.resize');

  @override
  Widget build(BuildContext context) => Container(
    height: open ? height : closedHeight,
    decoration: const BoxDecoration(
      color: PhiColors.bg1,
      border: Border(top: BorderSide(color: PhiColors.line2)),
    ),
    child: Stack(
      children: [
        Padding(
          padding: const EdgeInsets.all(PhiSpacing.s0 + 1),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: 18,
                child: Row(
                  children: [
                    PhiMiniButton(
                      key: toggleKey,
                      label: open ? '▾' : '▴',
                      tooltip: open
                          ? 'Hide the detail area'
                          : 'Show the detail area',
                      onPressed: onToggle,
                    ),
                    const SizedBox(width: PhiSpacing.s1),
                    Expanded(child: header),
                  ],
                ),
              ),
              if (open) ...[
                const SizedBox(height: PhiSpacing.s1),
                Expanded(child: child),
              ],
            ],
          ),
        ),
        if (open)
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            height: 5,
            child: MouseRegion(
              cursor: SystemMouseCursors.resizeUpDown,
              child: GestureDetector(
                key: resizeKey,
                behavior: HitTestBehavior.opaque,
                supportedDevices: PhiDragDevices.editing,
                onVerticalDragUpdate: (details) => onResize(-details.delta.dy),
              ),
            ),
          ),
      ],
    ),
  );
}
