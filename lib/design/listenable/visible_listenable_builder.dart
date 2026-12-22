import 'package:flutter/widgets.dart';

/// A [ListenableBuilder] that rests while it is in a hidden tab, and catches up
/// when the tab is shown. Hidden tabs stay mounted, so without this what moves in
/// them would still draw frames.
class VisibleListenableBuilder extends StatelessWidget {
  const VisibleListenableBuilder({
    required this.listenable,
    required this.builder,
    super.key,
  });

  final Listenable listenable;
  final WidgetBuilder builder;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([if (Visibility.of(context)) listenable]),
    builder: (context, _) => builder(context),
  );
}
