import 'package:material_ui/material_ui.dart';

import '../../design/tokens/phi_colors.dart';
import '../../design/tokens/phi_spacing.dart';
import '../../design/tokens/phi_type.dart';
import '../../design/widgets/button/phi_mini_button.dart';
import 'min_size_viewport.dart';

/// The collapsible area at the left of the columns, for the browser.
class TracksBrowserArea extends StatelessWidget {
  const TracksBrowserArea({
    required this.open,
    required this.width,
    required this.onToggle,
    required this.child,
    super.key,
  });

  final bool open;

  /// The width while [open].
  final double width;

  final VoidCallback onToggle;

  /// The content, built only while [open].
  final Widget child;

  static const double openWidth = 220;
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
    child: open ? _opened() : _closed(),
  );

  Widget _toggle() => PhiMiniButton(
    key: toggleKey,
    label: open ? '‹' : '›',
    tooltip: open ? 'Hide the browser' : 'Show the browser',
    onPressed: onToggle,
  );

  Widget _title() => Text(
    'BROWSER',
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: PhiType.caption(),
  );

  Widget _opened() => MinSizeViewport(
    minSize: const Size(160, 120),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            _toggle(),
            const SizedBox(width: PhiSpacing.s1),
            Expanded(child: _title()),
          ],
        ),
        const SizedBox(height: PhiSpacing.s1),
        Expanded(child: child),
      ],
    ),
  );

  Widget _closed() => Column(
    children: [
      _toggle(),
      Expanded(
        child: Align(
          alignment: Alignment.topCenter,
          child: Padding(
            padding: const EdgeInsets.only(top: PhiSpacing.s2),
            child: RotatedBox(quarterTurns: 1, child: _title()),
          ),
        ),
      ),
    ],
  );
}
