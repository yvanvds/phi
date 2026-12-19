import 'package:material_ui/material_ui.dart';

import '../../design/tokens/phi_colors.dart';
import '../../design/tokens/phi_spacing.dart';
import '../../design/tokens/phi_voices.dart';
import '../../domain/tracks/track_payload.dart';

/// The colours a track can have, as a row in its menu. Picking one closes the
/// menu.
class TrackColorSwatches extends StatelessWidget {
  const TrackColorSwatches({
    required this.selected,
    required this.onPicked,
    super.key,
  });

  /// A colour token.
  final String selected;

  final ValueChanged<String> onPicked;

  static Key keyFor(String color) => Key('TrackColorSwatches.$color');

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      for (final color in TrackPayload.colors)
        MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            key: keyFor(color),
            behavior: HitTestBehavior.opaque,
            onTap: () {
              Navigator.of(context).pop();
              onPicked(color);
            },
            child: Container(
              width: 14,
              height: 14,
              margin: const EdgeInsets.only(right: PhiSpacing.s1),
              decoration: BoxDecoration(
                color: PhiVoices.colorForToken(color),
                shape: BoxShape.circle,
                border: Border.all(
                  color: color == selected ? PhiColors.fg0 : PhiColors.line1,
                  width: 2,
                ),
              ),
            ),
          ),
        ),
    ],
  );
}
