import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phi/design/widgets/fader/phi_level_bar.dart';

void main() {
  Future<void> pumpBar(
    WidgetTester tester, {
    required ValueChanged<double> onChanged,
    VoidCallback? onChangeEnd,
  }) => tester.pumpWidget(
    MaterialApp(
      home: Center(
        child: SizedBox(
          width: 80,
          child: PhiLevelBar(
            label: 'bass send to verb',
            level: 0.5,
            onChanged: onChanged,
            onChangeEnd: onChangeEnd ?? () {},
          ),
        ),
      ),
    ),
  );

  testWidgets('a drag adds up its steps, also between two frames', (
    tester,
  ) async {
    final levels = <double>[];
    var ended = 0;
    await pumpBar(tester, onChanged: levels.add, onChangeEnd: () => ended++);
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(PhiLevelBar)),
    );
    await gesture.moveBy(const Offset(0, -30));
    levels.clear();
    await gesture.moveBy(const Offset(0, -12));
    await gesture.moveBy(const Offset(0, -12));
    expect(levels[1] - levels[0], closeTo(12 / PhiLevelBar.travel, 1e-9));
    expect(ended, 0);
    await gesture.up();
    expect(ended, 1);
  });

  testWidgets('stays between silence and full', (tester) async {
    final levels = <double>[];
    await pumpBar(tester, onChanged: levels.add);
    await tester.drag(find.byType(PhiLevelBar), const Offset(0, 400));
    await tester.drag(find.byType(PhiLevelBar), const Offset(0, -400));
    expect(levels, contains(0));
    expect(levels.last, 1);
  });

  testWidgets('a screen reader sets it in steps, not with a drag (#749)', (
    tester,
  ) async {
    final events = <String>[];
    await pumpBar(
      tester,
      onChanged: (level) => events.add('$level'),
      onChangeEnd: () => events.add('end'),
    );
    expect(
      tester.getSemantics(find.byType(PhiLevelBar)),
      isSemantics(
        label: 'bass send to verb',
        value: '50 %',
        hasScrollUpAction: false,
        hasScrollDownAction: false,
      ),
    );
    tester.semantics.increase(find.semantics.byLabel('bass send to verb'));
    expect(events, ['0.55', 'end']);
  });
}
