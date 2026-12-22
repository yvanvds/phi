import 'package:flutter/widgets.dart';

/// A line of [text] that changes often, such as a reading. It has a box of its own
/// size, so another text of the same size does not lay out what is around it. In a
/// monospaced font that is every text with as many characters.
class SteadyText extends StatelessWidget {
  const SteadyText(this.text, {required this.style, super.key});

  final String text;
  final TextStyle style;

  /// The size of [text] on one line, as a [Text] here would have it.
  static Size sizeOf(BuildContext context, String text, TextStyle style) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: DefaultTextStyle.of(context).style.merge(style),
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final size = painter.size;
    painter.dispose();
    return size;
  }

  @override
  Widget build(BuildContext context) => SizedBox.fromSize(
    size: sizeOf(context, text, style),
    child: Text(text, maxLines: 1, softWrap: false, style: style),
  );
}
