import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phi/design/widgets/fader/fader_semantics.dart';

void main() {
  /// A fader that starts at [value] and follows its steps, which it adds to [steps].
  Widget host(double value, List<double> steps) => Directionality(
    textDirection: TextDirection.ltr,
    child: StatefulBuilder(
      builder: (context, setState) => FaderSemantics(
        label: 'bass volume',
        value: value,
        onStep: (next) => setState(() {
          steps.add(next);
          value = next;
        }),
        child: const SizedBox(width: 20, height: 100),
      ),
    ),
  );

  final fader = find.semantics.byLabel('bass volume');

  testWidgets('says where it is, and where a step leads', (tester) async {
    await tester.pumpWidget(host(0.7, []));
    expect(
      fader.evaluate().single,
      isSemantics(
        isSlider: true,
        value: '70 %',
        increasedValue: '75 %',
        decreasedValue: '65 %',
        hasIncreaseAction: true,
        hasDecreaseAction: true,
      ),
    );
  });

  testWidgets('steps in whole percents, and says the new value', (
    tester,
  ) async {
    final steps = <double>[];
    await tester.pumpWidget(host(0.7333, steps));
    tester.semantics.increase(fader);
    await tester.pump();
    expect(fader.evaluate().single.value, '78 %');
    tester.semantics.decrease(fader);
    await tester.pump();
    expect(fader.evaluate().single.value, '73 %');
    expect(steps, [0.78, 0.73]);
  });

  testWidgets('stops at both ends, where a step is no edit', (tester) async {
    for (final (from, end, step) in [
      (0.97, 1.0, tester.semantics.increase),
      (0.03, 0.0, tester.semantics.decrease),
    ]) {
      final steps = <double>[];
      await tester.pumpWidget(
        KeyedSubtree(key: UniqueKey(), child: host(from, steps)),
      );
      step(fader);
      await tester.pump();
      step(fader);
      await tester.pump();
      expect(steps, [end]);
    }
  });
}
