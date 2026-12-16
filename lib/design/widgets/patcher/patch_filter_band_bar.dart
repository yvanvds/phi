import 'package:material_ui/material_ui.dart';

import '../../../domain/patcher/filter_editor/filter_band_mode.dart';
import '../../tokens/phi_colors.dart';
import '../../tokens/phi_spacing.dart';
import '../../tokens/phi_type.dart';
import '../select/phi_select.dart';
import '../select/phi_select_option.dart';

/// The strip under a `~filtergraph` plot (issue #485): which band is edited,
/// with a step to the band before and after it, and a picker for that band's
/// filter type.
///
/// Visual-only: the caller turns [onStep] (-1 or +1) and [onMode] into the
/// object's messages, so the strip stays inert chrome while the canvas is in
/// edit mode (issue #378).
class PatchFilterBandBar extends StatelessWidget {
  const PatchFilterBandBar({
    required this.band,
    required this.bands,
    required this.mode,
    this.onStep,
    this.onMode,
    super.key,
  });

  /// The strip's height.
  static const double height = 24;

  /// Keys of the step buttons, for tests.
  static const Key previousKey = ValueKey('filterBandBar.previous');
  static const Key nextKey = ValueKey('filterBandBar.next');

  /// The edited band, counted from 0.
  final int band;

  /// How many bands are in use.
  final int bands;

  /// The edited band's mode, or null before the first read.
  final FilterBandMode? mode;

  /// Called with -1 or +1 to edit the band before or after.
  final ValueChanged<int>? onStep;

  /// Called with the mode picked for the edited band.
  final ValueChanged<FilterBandMode>? onMode;

  @override
  Widget build(BuildContext context) {
    final style = PhiType.monoS();
    Widget step(Key key, IconData icon, int by) {
      final enabled = onStep != null && band + by >= 0 && band + by < bands;
      return GestureDetector(
        key: key,
        behavior: HitTestBehavior.opaque,
        onTap: enabled ? () => onStep!(by) : null,
        child: SizedBox(
          width: 18,
          height: height,
          child: Icon(
            icon,
            size: 14,
            color: enabled ? PhiColors.fg1 : PhiColors.fg4,
          ),
        ),
      );
    }

    return SizedBox(
      height: height,
      child: Row(
        children: [
          step(previousKey, Icons.chevron_left, -1),
          Text(
            'band ${band + 1}/$bands',
            style: style.copyWith(color: PhiColors.fg1),
          ),
          step(nextKey, Icons.chevron_right, 1),
          const SizedBox(width: PhiSpacing.s1),
          Expanded(
            child: PhiSelect<FilterBandMode>.flat(
              dense: true,
              value: mode,
              options: [
                for (final m in FilterBandMode.values)
                  PhiSelectOption(value: m, label: m.label),
              ],
              onChanged: onMode,
              placeholder: '–',
            ),
          ),
        ],
      ),
    );
  }
}
