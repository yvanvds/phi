import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phi/design/widgets/fader/stepper_semantics.dart';

void main() {
  testWidgets('passes on every step, also one that should change nothing', (
    tester,
  ) async {
    final steps = <int>[];
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: StepperSemantics(
          label: 'count',
          value: '5',
          increased: '5',
          decreased: '4',
          onStep: steps.add,
          child: const SizedBox(width: 20, height: 20),
        ),
      ),
    );
    final stepper = find.semantics.byLabel('count');
    tester.semantics.increase(stepper);
    tester.semantics.decrease(stepper);
    expect(steps, [1, -1]);
  });
}
