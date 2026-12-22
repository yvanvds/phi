import 'package:flutter/widgets.dart';

import '../../../design/tokens/phi_motion.dart';

/// Blinks [child] while it is [active]: something waits for its beat. When the
/// system asks for no animations, and in a hidden tab, [child] is dimmed instead.
class QueuedBlink extends StatefulWidget {
  const QueuedBlink({required this.active, required this.child, super.key});

  final bool active;
  final Widget child;

  @override
  State<QueuedBlink> createState() => _QueuedBlinkState();
}

class _QueuedBlinkState extends State<QueuedBlink>
    with SingleTickerProviderStateMixin {
  late final AnimationController _opacity = AnimationController(
    vsync: this,
    duration: PhiMotion.dur3,
    lowerBound: 0.25,
    value: 1,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _follow();
  }

  @override
  void didUpdateWidget(QueuedBlink oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active != oldWidget.active) _follow();
  }

  void _follow() {
    if (widget.active &&
        Visibility.of(context) &&
        !MediaQuery.disableAnimationsOf(context)) {
      _opacity.repeat(reverse: true);
    } else {
      _opacity.value = widget.active ? 0.5 : 1;
    }
  }

  @override
  void dispose() {
    _opacity.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      FadeTransition(opacity: _opacity, child: widget.child);
}
