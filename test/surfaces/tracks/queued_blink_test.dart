import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phi/surfaces/tracks/slots/queued_blink.dart';

void main() {
  testWidgets('it takes no frames in a hidden tab (#747)', (tester) async {
    Future<void> show(int tab) async {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: IndexedStack(
            index: tab,
            children: const [
              QueuedBlink(active: true, child: SizedBox()),
              SizedBox(),
            ],
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 20));
      await tester.pump(const Duration(milliseconds: 20));
    }

    await show(0);
    expect(tester.binding.hasScheduledFrame, isTrue);
    await show(1);
    expect(tester.binding.hasScheduledFrame, isFalse);
    await show(0);
    expect(tester.binding.hasScheduledFrame, isTrue);
  });
}
