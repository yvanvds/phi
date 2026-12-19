import 'package:flutter/widgets.dart';

import '../../design/widgets/patcher/patch_cable_painter.dart';
import '../../domain/patcher/patch_cable.dart';
import '../../domain/patcher/patch_port_id.dart';

/// Thin wrapper that hands the cable list + port-position map to
/// [PatchCablePainter]. Repaints only when the supplied [version] changes.
class PatcherCableLayer extends StatelessWidget {
  const PatcherCableLayer({
    required this.cables,
    required this.portPositions,
    required this.sourceColors,
    required this.version,
    this.selected,
    super.key,
  });

  final List<PatchCable> cables;
  final Map<PatchPortId, Offset> portPositions;

  /// The colour of what each cable's source port sends.
  final Map<PatchPortId, Color> sourceColors;

  /// The currently-selected cable, drawn highlighted, or null.
  final PatchCable? selected;
  final int version;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: CustomPaint(
        painter: PatchCablePainter(
          cables: cables,
          portPositions: portPositions,
          sourceColors: sourceColors,
          version: version,
          selected: selected,
        ),
        child: const SizedBox.expand(),
      ),
    );
  }
}
