import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phi/engine/state/engine_telemetry.dart';
import 'package:phi/shell/bottom_status/cpu_chip.dart';

void main() {
  testWidgets('it shows tenths, and tells whole percents', (tester) async {
    final telemetry = StreamController<EngineTelemetry>.broadcast();
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Center(child: CpuChip(telemetry: telemetry.stream)),
      ),
    );
    var updates = 0;
    void onUpdate() => updates++;
    final owner = tester.binding.renderViews.single.owner!.semanticsOwner!
      ..addListener(onUpdate);

    /// Shows [reading], and returns what a screen reader gets.
    Future<String> after(double reading, String text) async {
      telemetry.add(
        EngineTelemetry(
          cpuLoad: reading,
          audioStalls: 0,
          deviceStallTicks: 0,
          peakStallTicks: 0,
          masterPeak: 0,
          sampleRate: 48000,
          bufferSize: 128,
          latencyMs: 5,
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(find.text(text), findsOneWidget);
      final data = tester.getSemantics(find.byType(CpuChip)).getSemanticsData();
      expect(data.label, 'CPU');
      return data.value;
    }

    expect(await after(0.142, '14.2 %'), '14 %');
    expect(updates, 1);
    expect(await after(0.143, '14.3 %'), '14 %');
    expect(await after(0.139, '13.9 %'), '14 %');
    expect(updates, 1);
    expect(await after(0.151, '15.1 %'), '15 %');
    expect(updates, 2);

    owner.removeListener(onUpdate);
    await telemetry.close();
  });
}
