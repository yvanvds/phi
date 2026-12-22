import 'package:flutter/widgets.dart';

import '../../../design/widgets/dialog/confirm_dialog.dart';
import '../../../domain/project/entity_address.dart';
import '../../../domain/tracks/devices/track_device.dart';
import '../../../domain/tracks/edit/patch_effects.dart';
import '../../../engine/state/tracks/tracks_controller.dart';

/// Asks before a patch leaves the place where it is an effect: it can be one in
/// only one place.
abstract final class PatchMovePrompt {
  /// Whether [device] may be added to [track]. It only asks when [device] plays a
  /// patch that is an effect somewhere else.
  static Future<bool> confirm(
    BuildContext context,
    TracksController controller,
    TrackDevice device,
    EntityAddress track,
  ) async {
    final patch = PatchEffects.patchOf(device);
    final place = patch == null ? null : controller.placeOfPatchEffect(patch);
    if (place == null || place == track) return true;
    final from = place.segments.join('.');
    return ConfirmDialog.show(
      context,
      title: 'move patch',
      message:
          '${patch!.segments.join('.')} is an effect on $from. Using it on '
          '${track.segments.join('.')} removes it from $from.',
      confirmLabel: 'move',
    );
  }
}
