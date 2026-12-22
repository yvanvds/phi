import 'package:material_ui/material_ui.dart';

import '../../design/tokens/phi_colors.dart';
import '../../design/tokens/phi_radii.dart';
import '../../design/tokens/phi_spacing.dart';
import '../../design/tokens/phi_type.dart';
import '../../design/widgets/select/phi_select.dart';
import '../../design/widgets/select/phi_select_option.dart';
import '../../design/widgets/toggle/phi_toggle.dart';
import '../../engine/state/count_in_controller.dart';
import '../../engine/state/metronome_controller.dart';

/// The metronome settings panel (issue #262, design §4): the domain picker
/// (a [PhiSelect] over the project's `domain.` entities), beats-per-bar, the
/// downbeat accent, and the click volume, plus the **count-in** length when a
/// [CountInController] is wired (issue #263, design §5). While the click follows the
/// armed track, its domain and meter are only shown. Rendered inside
/// [MetronomeControl]'s popover; it reads and writes the live controllers.
class MetronomePopover extends StatelessWidget {
  const MetronomePopover({required this.controller, this.countIn, super.key});

  final MetronomeController controller;

  /// The count-in setting, or `null` when no recording flow is wired (a bare
  /// setup); the count-in field is then hidden.
  final CountInController? countIn;

  /// The beats-per-bar options the meter picker offers.
  static const List<int> beatsPerBarOptions = [2, 3, 4, 5, 6, 7];

  /// On the domain and the meter that the click follows.
  static const Key guideKey = Key('MetronomePopover.guide');

  static const Key domainPickerKey = Key('MetronomePopover.domain');
  static const Key beatsPickerKey = Key('MetronomePopover.beats');
  static const Key accentToggleKey = Key('MetronomePopover.accent');
  static const Key volumeSliderKey = Key('MetronomePopover.volume');
  static const Key countInKey = Key('MetronomePopover.countIn');

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 240,
      padding: const EdgeInsets.all(PhiSpacing.s3),
      decoration: BoxDecoration(
        color: PhiColors.bg2,
        borderRadius: PhiRadii.all2,
        border: Border.all(color: PhiColors.line2),
        boxShadow: const [
          BoxShadow(
            color: Color(0x99000000),
            blurRadius: 24,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('METRONOME', style: PhiType.caption()),
          const SizedBox(height: PhiSpacing.s3),
          if (controller.guide case final guide?)
            _Field(
              key: guideKey,
              label: 'domain',
              child: Text(
                '${guide.name} · ${guide.beatsPerBar} / bar\n'
                'follows the armed track',
                style: PhiType.monoS().copyWith(color: PhiColors.fg2),
              ),
            )
          else ...[
            _Field(label: 'domain', child: _domainPicker()),
            const SizedBox(height: PhiSpacing.s2),
            _Field(label: 'beats', child: _beatsPicker()),
          ],
          const SizedBox(height: PhiSpacing.s2),
          _Field(
            label: 'accent',
            child: Align(
              alignment: Alignment.centerLeft,
              child: PhiToggle(
                key: accentToggleKey,
                value: controller.accentDownbeat,
                onChanged: (v) => controller.accentDownbeat = v,
              ),
            ),
          ),
          const SizedBox(height: PhiSpacing.s2),
          _Field(label: 'volume', child: _volumeSlider()),
          if (countIn != null) ...[
            const SizedBox(height: PhiSpacing.s2),
            _Field(label: 'count-in', child: _countInPicker(countIn!)),
          ],
        ],
      ),
    );
  }

  Widget _countInPicker(CountInController countIn) {
    return PhiSelect<int>.flat(
      key: countInKey,
      value: countIn.bars,
      options: [
        for (var bars = 0; bars <= CountInController.maxBars; bars++)
          PhiSelectOption<int>(value: bars, label: _countInLabel(bars)),
      ],
      onChanged: (v) => countIn.bars = v,
    );
  }

  static String _countInLabel(int bars) => switch (bars) {
    0 => 'off',
    1 => '1 bar',
    _ => '$bars bars',
  };

  Widget _domainPicker() {
    return PhiSelect<String?>.flat(
      key: domainPickerKey,
      value: controller.domainName,
      placeholder: 'session tempo',
      options: [
        const PhiSelectOption<String?>(value: null, label: 'session tempo'),
        for (final domain in controller.availableDomains)
          PhiSelectOption<String?>(
            value: domain.name,
            label: '${domain.name} · ${_bpm(domain.tempo)} bpm',
          ),
      ],
      onChanged: (v) => controller.domainName = v,
    );
  }

  Widget _beatsPicker() {
    final value = controller.beatsPerBar;
    return PhiSelect<int>.flat(
      key: beatsPickerKey,
      value: value,
      options: [
        // Keep an unusual meter selectable so the closed control never blanks.
        for (final n in {value, ...beatsPerBarOptions}.toList()..sort())
          PhiSelectOption<int>(value: n, label: '$n / beat'),
      ],
      onChanged: (v) => controller.beatsPerBar = v,
    );
  }

  Widget _volumeSlider() {
    return SizedBox(
      height: 28,
      child: Slider(
        key: volumeSliderKey,
        value: controller.volume,
        activeColor: PhiColors.voice1,
        inactiveColor: PhiColors.line2,
        onChanged: (v) => controller.volume = v,
      ),
    );
  }

  static String _bpm(double tempo) =>
      tempo == tempo.roundToDouble() ? '${tempo.round()}' : tempo.toString();
}

/// One labelled row in the popover: a dim caption on the left, the control on
/// the right.
class _Field extends StatelessWidget {
  const _Field({required this.label, required this.child, super.key});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(
          width: 54,
          child: Text(
            label.toUpperCase(),
            style: PhiType.monoS().copyWith(
              color: PhiColors.fg3,
              fontSize: 9,
              letterSpacing: 0.08 * 9,
            ),
          ),
        ),
        Expanded(child: child),
      ],
    );
  }
}
