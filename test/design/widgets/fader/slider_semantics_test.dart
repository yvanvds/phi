import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phi/design/widgets/fader/slider_semantics.dart';

void main() {
  /// Reads out whole numbers, and steps by 1.
  Widget host(double value, List<double> steps) => Directionality(
    textDirection: TextDirection.ltr,
    child: SliderSemantics(
      label: 'cutoff',
      value: value,
      stepped: (direction) => value + direction,
      format: (value) => '${value.round()} Hz',
      onStep: steps.add,
      child: const SizedBox(width: 20, height: 100),
    ),
  );

  final slider = find.semantics.byLabel('cutoff');

  testWidgets('changes the semantics only to say something else', (
    tester,
  ) async {
    SemanticsProperties properties() => tester
        .renderObject<RenderSemanticsAnnotations>(
          find.descendant(
            of: find.byType(SliderSemantics),
            matching: find.byType(Semantics),
          ),
        )
        .properties;

    await tester.pumpWidget(host(100, []));
    final first = properties();
    await tester.pumpWidget(host(100.2, []));
    expect(properties(), same(first));
    await tester.pumpWidget(host(101, []));
    expect(properties(), isNot(same(first)));
    expect(slider.evaluate().single.value, '101 Hz');
  });

  testWidgets('steps from the last value, also when it reads out the same', (
    tester,
  ) async {
    final before = <double>[];
    final after = <double>[];
    await tester.pumpWidget(host(100, before));
    await tester.pumpWidget(host(100.25, after));
    tester.semantics.increase(slider);
    expect(before, isEmpty);
    expect(after, [101.25]);
  });
}
