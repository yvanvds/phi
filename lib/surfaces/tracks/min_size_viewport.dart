import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// Fills the space it gets with [child]. When that is less than [minSize],
/// [child] keeps the minimum and the rest is reached by scrolling.
class MinSizeViewport extends StatelessWidget {
  const MinSizeViewport({
    required this.minSize,
    required this.child,
    super.key,
  });

  final Size minSize;
  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => SingleChildScrollView(
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: SizedBox(
          width: math.max(constraints.maxWidth, minSize.width),
          height: math.max(constraints.maxHeight, minSize.height),
          child: child,
        ),
      ),
    ),
  );
}
