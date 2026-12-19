import 'package:material_ui/material_ui.dart';

import '../../../design/tokens/phi_colors.dart';
import '../../../design/tokens/phi_spacing.dart';
import '../../../design/tokens/phi_type.dart';
import '../../../design/widgets/button/phi_mini_button.dart';
import '../../../domain/project/entity_address.dart';
import '../../../domain/tracks/devices/effect_device.dart';
import '../../../engine/state/tracks/tracks_controller.dart';
import '../../racks/editors/editor_section.dart';
import '../../racks/editors/editor_slider_row.dart';

/// The body of a patch used as an audio effect on [track]: which patch it is, a
/// button that opens it in the Patcher, and the wet/dry amount.
///
/// It says so when the patch does not run here: it was deleted, or an undo
/// brought the device back while the patch is an effect somewhere else.
class PatchEffectParameters extends StatelessWidget {
  const PatchEffectParameters({
    required this.controller,
    required this.track,
    required this.device,
    required this.onChanged,
    this.onOpen,
    super.key,
  });

  final TracksController controller;
  final EntityAddress track;
  final EffectDevice device;
  final ValueChanged<EffectDevice> onChanged;

  /// Opens the patch in the Patcher. `null` disables the button.
  final ValueChanged<EntityAddress>? onOpen;

  static const Key openKey = Key('PatchEffectParameters.open');

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final patch = device.fx.patch;
      final exists = controller.hasPatch(patch);
      final place = exists ? controller.placeOfPatchEffect(patch!) : null;
      final problem = !exists
          ? 'this patch is not in the project any more'
          : place != null && place != track
          ? 'this patch is an effect on ${place.segments.join('.')} now'
          : null;
      final onOpen = this.onOpen;
      return ListView(
        children: [
          EditorSection(
            title: 'patch',
            children: [
              Text(
                patch?.segments.join('.') ?? 'no patch',
                style: PhiType.monoS().copyWith(color: PhiColors.fg0),
              ),
              if (problem != null)
                Text(
                  problem,
                  style: PhiType.monoS().copyWith(color: PhiColors.warm),
                ),
              const SizedBox(height: PhiSpacing.s1),
              Align(
                alignment: Alignment.centerLeft,
                child: PhiMiniButton(
                  key: openKey,
                  label: 'open in Patcher',
                  width: 130,
                  height: 22,
                  onPressed: exists && onOpen != null
                      ? () => onOpen(patch!)
                      : null,
                ),
              ),
            ],
          ),
          EditorSection(
            title: 'mix',
            children: [
              EditorSliderRow(
                label: 'impact',
                value: device.fx.params['impact'] ?? 1,
                min: 0,
                max: 1,
                onCommit: (impact) => onChanged(
                  device.withFx(device.fx.withParam('impact', impact)),
                ),
              ),
            ],
          ),
        ],
      );
    },
  );
}
