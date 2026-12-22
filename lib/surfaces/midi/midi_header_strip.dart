import 'package:material_ui/material_ui.dart';

import '../../design/tokens/phi_colors.dart';
import '../../design/tokens/phi_type.dart';
import '../../design/widgets/button/phi_pill_button.dart';
import '../../design/widgets/capsule/capsule.dart';
import 'snap_grid.dart';
import 'snap_picker.dart';

/// Top header above the piano roll: clip name, note count + meter caption, the
/// snap-grid picker (issue #189), the SMF import/export actions, and the two
/// context capsules ("D dorian", "domain · drum") from the mockup. Capsules are
/// static for the scaffold — wiring them to the live scale/time-domain state is
/// a follow-up.
class MidiHeaderStrip extends StatelessWidget {
  const MidiHeaderStrip({
    required this.clipName,
    required this.noteCount,
    required this.bars,
    this.onImport,
    this.onExport,
    this.errorText,
    this.gridDivision,
    this.onGridChanged,
    super.key,
  });

  final String clipName;
  final int noteCount;
  final int bars;

  /// Import/export handlers. When null the corresponding button is hidden —
  /// e.g. a preview with no file-IO wired.
  final VoidCallback? onImport;
  final VoidCallback? onExport;

  /// Transient error (e.g. a dropped file that wasn't valid SMF). Rendered in
  /// place of the caption in the alert colour when set.
  final String? errorText;

  /// The editor's current snap step in beats (issue #189). Paired with
  /// [onGridChanged]; when either is null the snap picker is hidden.
  final double? gridDivision;

  /// Called when the performer picks a new snap value from the header select.
  final ValueChanged<double>? onGridChanged;

  /// Key on the header's snap-grid picker, so tests can drive it.
  static const Key snapPickerKey = Key('MidiHeaderStrip.snapPicker');

  /// Key on the restored `SNAP` text label (issue #274). Present only when the
  /// header has room for it, so tests can assert the responsive behaviour.
  static const Key snapLabelKey = Key('MidiHeaderStrip.snapLabel');

  /// At or above this pane width the snap picker regains its `SNAP` text label
  /// (issue #274); below it the header degrades to the compact unlabelled
  /// picker — whose closed value (`1/16`, `1/8T`, `off`) already reads as the
  /// snap control — so restoring the label never forces the already-full header
  /// into a horizontal scroll (issue #189 dropped it for exactly that reason).
  /// The value sits just above the header's natural width with the label, so it
  /// appears whenever it fits and folds away as the pane tightens.
  static const double snapLabelBreakpoint = 940;

  @override
  Widget build(BuildContext context) {
    // Docked in a pane narrower than its content (issue #287), the header
    // scrolls horizontally instead of asserting a `RenderFlex overflowed`.
    // `IntrinsicWidth` gives the `Expanded` caption a bounded width to divide
    // (the row's natural width), while `minWidth: maxWidth` keeps the row
    // filling — and the trailing capsules pinned right — whenever the pane is
    // wide enough, so the common maximized layout is unchanged.
    return LayoutBuilder(
      builder: (context, constraints) {
        final showSnapLabel = constraints.maxWidth >= snapLabelBreakpoint;
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: ConstrainedBox(
            constraints: BoxConstraints(minWidth: constraints.maxWidth),
            child: IntrinsicWidth(child: _buildRow(showSnapLabel)),
          ),
        );
      },
    );
  }

  Widget _buildRow(bool showSnapLabel) {
    final caption = errorText == null
        ? Text(
            '$noteCount notes · $bars bars · interpreted, not played',
            style: PhiType.monoS().copyWith(color: PhiColors.fg3),
            overflow: TextOverflow.ellipsis,
            maxLines: 1,
          )
        : Text(
            errorText!,
            style: PhiType.monoS().copyWith(color: PhiColors.hot),
            overflow: TextOverflow.ellipsis,
            maxLines: 1,
          );

    final onGrid = onGridChanged;
    return Row(
      children: [
        Text('midi · $clipName'.toUpperCase(), style: PhiType.caption()),
        const SizedBox(width: 8),
        Expanded(child: caption),
        if (onGrid != null) ...[
          if (showSnapLabel) ...[
            Text(
              'snap'.toUpperCase(),
              key: snapLabelKey,
              style: PhiType.caption(),
            ),
            const SizedBox(width: 6),
          ],
          SnapPicker(
            key: snapPickerKey,
            value: gridDivision ?? SnapGrid.off,
            onChanged: onGrid,
          ),
          const SizedBox(width: 6),
        ],
        if (onImport != null) ...[
          PhiPillButton(label: 'import', onTap: onImport!),
          const SizedBox(width: 6),
        ],
        if (onExport != null) ...[
          PhiPillButton(label: 'export', onTap: onExport!),
          const SizedBox(width: 6),
        ],
        const Capsule(label: 'D dorian'),
        const SizedBox(width: 6),
        const Capsule(label: 'domain · drum', color: PhiColors.cool),
      ],
    );
  }
}
