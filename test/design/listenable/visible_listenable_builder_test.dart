import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phi/design/listenable/visible_listenable_builder.dart';

void main() {
  testWidgets('it rests in a hidden tab and catches up when that is shown', (
    tester,
  ) async {
    final value = ValueNotifier(1);
    addTearDown(value.dispose);
    Future<void> show(int tab) async {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: IndexedStack(
            index: tab,
            children: [
              VisibleListenableBuilder(
                listenable: value,
                builder: (context) => Text('${value.value}'),
              ),
              const SizedBox(),
            ],
          ),
        ),
      );
      // That leaves a frame to be drawn.
      await tester.pump();
    }

    await show(0);
    value.value = 2;
    await tester.pump();
    expect(find.text('2'), findsOneWidget);

    await show(1);
    value.value = 3;
    expect(tester.binding.hasScheduledFrame, isFalse);

    await show(0);
    expect(find.text('3'), findsOneWidget);
    value.value = 4;
    await tester.pump();
    expect(find.text('4'), findsOneWidget);
  });
}
