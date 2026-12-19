import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../design/tokens/phi_colors.dart';
import '../../design/tokens/phi_radii.dart';
import '../../design/tokens/phi_spacing.dart';

/// The look and layout of every column: [header] at the top, [strip] and
/// [footer] at the bottom, and [body] in the room between, where it scrolls when
/// it is too tall.
///
/// All strips get the same height, so the faders line up. In a low pane they all
/// shrink.
class ColumnFrame extends StatelessWidget {
  const ColumnFrame({
    required this.header,
    required this.strip,
    this.body,
    this.footer,
    super.key,
  });

  final Widget header;
  final Widget? body;
  final Widget strip;
  final Widget? footer;

  static const double width = 112;
  static const double _headerHeight = 22;
  static const double _stripHeight = 230;
  static const double _minBodyHeight = 48;
  static const double _footerHeight = 22;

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
      builder: (context, constraints) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(height: _headerHeight, child: header),
          Expanded(
            child: Align(
              alignment: Alignment.bottomCenter,
              child: SingleChildScrollView(child: body),
            ),
          ),
          SizedBox(
            height: math.min(
              _stripHeight,
              constraints.maxHeight -
                  _headerHeight -
                  _minBodyHeight -
                  _footerHeight,
            ),
            child: Align(alignment: Alignment.bottomCenter, child: strip),
          ),
          SizedBox(height: _footerHeight, child: footer),
        ],
      ),
    ),
  );
}
