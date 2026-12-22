import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../../design/listenable/stepped_listenable.dart';
import 'slot_progress_painter.dart';

/// The line along the bottom of a slot that shows how far its clip is. It is drawn
/// again only when it moves a pixel of the screen, and not in a hidden tab.
class SlotProgress extends StatelessWidget {
  const SlotProgress({
    required this.position,
    required this.totalBeats,
    required this.color,
    super.key,
  });

  /// Where the clip is, in beats.
  final ValueListenable<double> position;

  /// How long the clip is.
  final double totalBeats;

  final Color color;

  double _fraction() => (position.value / totalBeats).clamp(0, 1);

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final pixels =
          constraints.maxWidth * MediaQuery.devicePixelRatioOf(context);
      return CustomPaint(
        painter: SlotProgressPainter(
          fraction: _fraction,
          color: color,
          repaint: Visibility.of(context)
              ? SteppedListenable(
                  position,
                  () => (_fraction() * pixels).round(),
                )
              : null,
        ),
      );
    },
  );
}
