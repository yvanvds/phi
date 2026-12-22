import 'package:flutter/widgets.dart';

import '../../design/tokens/phi_colors.dart';
import '../../design/tokens/phi_spacing.dart';
import '../../design/tokens/phi_type.dart';
import '../../design/widgets/button/phi_mini_button.dart';
import '../../engine/state/tracks/tracks_controller.dart';
import '../../engine/state/tracks/tracks_detail.dart';

/// The top of the detail area: the tabs *CLIP* and *DEVICES*, and the name of what
/// they show.
///
/// Build it again when the controller notifies.
class DetailHeader extends StatelessWidget {
  const DetailHeader({
    required this.controller,
    required this.onPicked,
    super.key,
  });

  final TracksController controller;
  final ValueChanged<TracksDetail> onPicked;

  /// On the tab of [detail].
  static Key keyFor(TracksDetail detail) => Key('DetailHeader.${detail.name}');

  static const Key nameKey = Key('DetailHeader.name');

  /// The selected track, and in the clip tab its clip.
  String get _name {
    final cell = controller.selectedCell;
    return [
      ?controller.selected?.name,
      if (controller.detail == TracksDetail.clip && cell != null)
        ?controller.slotIn(cell)?.clip.name,
    ].join(' · ');
  }

  @override
  Widget build(BuildContext context) => Row(
    children: [
      for (final (detail, label, width) in const [
        (TracksDetail.clip, 'CLIP', 40.0),
        (TracksDetail.devices, 'DEVICES', 60.0),
      ])
        PhiMiniButton(
          key: keyFor(detail),
          label: label,
          width: width,
          active: controller.detail == detail,
          activeColor: PhiColors.fg1,
          onPressed: () => onPicked(detail),
        ),
      const SizedBox(width: PhiSpacing.s2),
      Expanded(
        child: Text(
          _name,
          key: nameKey,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: PhiType.caption(),
        ),
      ),
    ],
  );
}
