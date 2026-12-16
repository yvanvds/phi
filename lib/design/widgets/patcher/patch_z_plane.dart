import 'package:flutter/widgets.dart';

import '../../../domain/patcher/filter_editor/z_plane_root.dart';
import '../../../domain/patcher/filter_editor/z_plane_root_kind.dart';
import '../../../domain/patcher/filter_editor/z_plane_state.dart';
import '../../../domain/patcher/filter_editor/z_plane_view.dart';
import '../../tokens/phi_colors.dart';
import '../../tokens/phi_voices.dart';
import 'patch_display_frame.dart';

/// The z plane of a `~zplane` (issue #485): the unit circle and the axes, a
/// zero drawn as a ring and a pole as a cross, each where its section puts it,
/// laid out by [ZPlaneView] out to [extent]. A conjugate pair shows as two
/// markers mirrored across the real axis.
///
/// The [selected] root (held by a drag) is drawn bolder. With poles kept
/// inside the circle ([ZPlaneState.constrainPoles]) the circle is drawn
/// brighter. Before the object is first read ([state] null) only the circle
/// and the axes are drawn.
///
/// Visual-only: dragging belongs to the caller.
class PatchZPlane extends StatelessWidget {
  const PatchZPlane({
    required this.state,
    required this.extent,
    required this.voice,
    this.selected,
    super.key,
  });

  /// The roots to draw, or null before the first read.
  final ZPlaneState? state;

  /// How far the plane reaches from the origin ([ZPlaneView.extent]).
  final double extent;

  /// Voice index in `[1, 6]`; the markers take its colour.
  final int voice;

  /// The root a drag holds, if any.
  final ZPlaneRoot? selected;

  /// A marker's half size, in pixels.
  static const double marker = 4.5;

  @override
  Widget build(BuildContext context) => PatchDisplayFrame(
    painter: _ZPlanePainter(
      state: state,
      extent: extent,
      selected: selected,
      color: PhiVoices.color(voice),
    ),
  );
}

class _ZPlanePainter extends CustomPainter {
  const _ZPlanePainter({
    required this.state,
    required this.extent,
    required this.selected,
    required this.color,
  });

  final ZPlaneState? state;
  final double extent;
  final ZPlaneRoot? selected;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final view = ZPlaneView(
      width: size.width,
      height: size.height,
      extent: extent,
    );
    final centre = Offset(view.centreX, view.centreY);
    final axis = Paint()
      ..color = PhiColors.line1
      ..strokeWidth = 1;
    canvas
      ..drawLine(Offset(0, centre.dy), Offset(size.width, centre.dy), axis)
      ..drawLine(Offset(centre.dx, 0), Offset(centre.dx, size.height), axis)
      ..drawCircle(
        centre,
        view.scale,
        Paint()
          ..color = this.state?.constrainPoles ?? false
              ? PhiColors.fg2
              : PhiColors.line2
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1,
      );

    final state = this.state;
    if (state == null) return;
    for (final root in state.roots) {
      final (x, y) = view.toPixel(root.real, root.imaginary);
      if (!x.isFinite || !y.isFinite) continue;
      final at = Offset(x, y);
      final held =
          selected != null &&
          selected!.kind == root.kind &&
          selected!.index == root.index;
      final paint = Paint()
        ..color = held ? PhiColors.fg0 : color
        ..style = PaintingStyle.stroke
        ..strokeWidth = held ? 2 : 1.5;
      const m = PatchZPlane.marker;
      switch (root.kind) {
        case ZPlaneRootKind.zero:
          canvas.drawCircle(at, m, paint);
        case ZPlaneRootKind.pole:
          canvas
            ..drawLine(
              at + const Offset(-m, -m),
              at + const Offset(m, m),
              paint,
            )
            ..drawLine(
              at + const Offset(-m, m),
              at + const Offset(m, -m),
              paint,
            );
      }
      if (held) {
        canvas.drawCircle(
          at,
          m + 3,
          Paint()
            ..color = color.withValues(alpha: 0.6)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_ZPlanePainter old) =>
      old.state != state ||
      old.extent != extent ||
      old.selected != selected ||
      old.color != color;
}
