import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phi/surfaces/racks/editors/editor_slider_row.dart';

/// What a screen reader gets of an [EditorSliderRow] (issue #752).
void main() {
  /// Shows a row that follows its commits, and returns the list they end up in.
  Future<List<double>> pumpRow(
    WidgetTester tester, {
    required double value,
    double min = 0,
    double max = 100,
    bool asInt = false,
    String? unit,
    double? step,
    String Function(double)? format,
  }) async {
    final commits = <double>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => EditorSliderRow(
              key: ValueKey(commits),
              label: 'cutoff',
              value: value,
              min: min,
              max: max,
              asInt: asInt,
              unit: unit,
              step: step,
              format: format,
              onCommit: (next) => setState(() {
                commits.add(next);
                value = next;
              }),
            ),
          ),
        ),
      ),
    );
    return commits;
  }

  final slider = find.semantics.byLabel('cutoff');
  SemanticsNode node() => slider.evaluate().single;

  testWidgets('says its name and its value with the unit, once', (
    tester,
  ) async {
    await pumpRow(tester, value: 70, unit: 'Hz');
    expect(
      node(),
      isSemantics(
        isSlider: true,
        label: 'cutoff',
        value: '70 Hz',
        increasedValue: '75 Hz',
        decreasedValue: '65 Hz',
        hasIncreaseAction: true,
        hasDecreaseAction: true,
        hasTapAction: false,
        hasScrollLeftAction: false,
        hasScrollRightAction: false,
      ),
    );
    expect(node().childrenCount, 0);
    expect(find.text('70'), findsOneWidget);
  });

  testWidgets('says the value in its own format', (tester) async {
    await pumpRow(tester, value: 70, format: (value) => '1:${value.toInt()}');
    expect(node().value, '1:70');
    expect(node().increasedValue, '1:75');
  });

  testWidgets('one step is one commit', (tester) async {
    final commits = await pumpRow(tester, value: 70);
    tester.semantics.increase(slider);
    await tester.pump();
    expect(node().value, '75');
    tester.semantics.decrease(slider);
    await tester.pump();
    tester.semantics.decrease(slider);
    await tester.pump();
    expect(commits, [75, 70, 65]);
  });

  testWidgets('steps by what fits the range', (tester) async {
    for (final (min, max, from, asInt, step, to)
        in <(num, num, num, bool, double?, num)>[
          // 5 %, as precise as the readout.
          (0, 1, 0.7333, false, null, 0.78),
          (0, 4, 0.1, false, null, 0.3),
          (-4, 4, -0.4, false, null, 0),
          // Whole numbers from 1 up, so every algorithm can be reached.
          (0, 31, 4, true, null, 5),
          (0, 7, 4, true, null, 5),
          (20, 20000, 1000, true, null, 1999),
          // Its own step.
          (-24, 24, -0.5, false, 1, 0.5),
        ]) {
      final commits = await pumpRow(
        tester,
        value: from.toDouble(),
        min: min.toDouble(),
        max: max.toDouble(),
        asInt: asInt,
        step: step,
      );
      tester.semantics.increase(slider);
      expect(commits, [to], reason: 'from $from in $min..$max');
      await tester.pump();
    }
  });

  testWidgets('stops at both ends, where a step is no commit', (tester) async {
    for (final (from, end, step) in [
      (98.0, 100.0, tester.semantics.increase),
      (22.0, 20.0, tester.semantics.decrease),
    ]) {
      final commits = await pumpRow(tester, value: from, min: 20);
      step(slider);
      await tester.pump();
      step(slider);
      await tester.pump();
      expect(commits, [end]);
    }
  });
}
