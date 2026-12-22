import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phi/design/tokens/phi_type.dart';
import 'package:phi/design/widgets/text/steady_text.dart';

void main() {
  final text = ValueNotifier('1.0 %');

  /// The text in the middle of a row, which counts how often it is laid out.
  Future<int Function()> pump(WidgetTester tester) async {
    var layouts = 0;
    text.value = '1.0 %';
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: CustomSingleChildLayout(
            delegate: _CountingDelegate(() => layouts++),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                ValueListenableBuilder(
                  valueListenable: text,
                  builder: (context, text, _) =>
                      SteadyText(text, style: PhiType.readout()),
                ),
                const SizedBox(width: 10),
              ],
            ),
          ),
        ),
      ),
    );
    return () => layouts;
  }

  testWidgets('it is as large as a plain text', (tester) async {
    await pump(tester);
    final size = tester.getSize(find.byType(SteadyText));
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Center(child: Text('1.0 %', style: PhiType.readout())),
      ),
    );
    expect(size, tester.getSize(find.byType(Text)));
  });

  testWidgets('only a text of another size lays out what is around it', (
    tester,
  ) async {
    final layouts = await pump(tester);
    expect(layouts(), 1);

    text.value = '2.5 %';
    await tester.pump();
    expect(find.text('2.5 %'), findsOneWidget);
    expect(layouts(), 1);

    text.value = '12.5 %';
    await tester.pump();
    expect(find.text('12.5 %'), findsOneWidget);
    expect(layouts(), 2);
  });
}

class _CountingDelegate extends SingleChildLayoutDelegate {
  _CountingDelegate(this.onLayout);

  final VoidCallback onLayout;

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    onLayout();
    return Offset.zero;
  }

  @override
  bool shouldRelayout(_CountingDelegate oldDelegate) => false;
}
