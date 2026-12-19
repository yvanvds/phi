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
}
