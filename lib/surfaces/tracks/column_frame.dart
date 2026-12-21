import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../design/tokens/phi_colors.dart';
import '../../design/tokens/phi_radii.dart';
import '../../design/tokens/phi_spacing.dart';
import 'slots/track_status_row.dart';

/// The look and layout of every column, from top to bottom: [header], [slots],
/// [status], [sends], [strip] and [footer]. The sends scroll when there are too
/// many.
///
/// A part has the same height in every column, also where it is empty, so slots
/// and faders line up. In a low pane the slots and strips shrink.
class ColumnFrame extends StatelessWidget {
  const ColumnFrame({
    required this.header,
    required this.strip,
    this.slots,
    this.status,
    this.sends,
    this.footer,
    super.key,
  });

  final Widget header;
  final Widget? slots;
  final Widget? status;
  final Widget? sends;
  final Widget strip;
  final Widget? footer;

  static const double width = 128;
  static const double _headerHeight = 22;
  static const double _footerHeight = 22;

  /// The heights of the strip and the sends, and the part they get of the room
  /// next to the fixed heights.
  static const double _maxStripHeight = 230;
  static const double _stripShare = 0.45;
  static const double _minSendsHeight = 44;
  static const double _maxSendsHeight = 88;
  static const double _sendsShare = 0.15;

  @override
  Widget build(BuildContext context) => Container(
    width: width,
    margin: const EdgeInsets.only(right: PhiSpacing.s1),
    padding: const EdgeInsets.all(PhiSpacing.s0),
    decoration: BoxDecoration(
      color: PhiColors.bg1,
      border: Border.all(color: PhiColors.line1),
      borderRadius: PhiRadii.all1,
    ),
    child: LayoutBuilder(
      builder: (context, constraints) {
        final room =
            constraints.maxHeight -
            _headerHeight -
            TrackStatusRow.height -
            _footerHeight;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(height: _headerHeight, child: header),
            Expanded(child: slots ?? const SizedBox.shrink()),
            SizedBox(height: TrackStatusRow.height, child: status),
            SizedBox(
              height: (room * _sendsShare).clamp(
                _minSendsHeight,
                _maxSendsHeight,
              ),
              child: Align(
                alignment: Alignment.bottomCenter,
                child: SingleChildScrollView(child: sends),
              ),
            ),
            SizedBox(
              height: math.min(_maxStripHeight, room * _stripShare),
              child: Align(alignment: Alignment.bottomCenter, child: strip),
            ),
            SizedBox(height: _footerHeight, child: footer),
          ],
        );
      },
    ),
  );
}
