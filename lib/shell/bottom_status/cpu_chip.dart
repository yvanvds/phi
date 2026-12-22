import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../engine/state/engine_telemetry.dart';
import 'status_chip.dart';

/// The `CPU` chip: how much of the audio callback's time is used.
///
/// The reading moves all the time, so it is built again on its own. A screen reader
/// gets it in whole percents: a step of a tenth does not update the semantics tree
/// (issue #748).
class CpuChip extends StatefulWidget {
  const CpuChip({required this.telemetry, super.key});

  final Stream<EngineTelemetry> telemetry;

  /// What the chip shows for [load], where `1` is all of the time.
  static String format(double load) => '${(load * 100).toStringAsFixed(1)} %';

  @override
  State<CpuChip> createState() => _CpuChipState();
}

class _CpuChipState extends State<CpuChip> {
  static const String _label = 'CPU';

  final ValueNotifier<String> _shown = ValueNotifier(CpuChip.format(0));
  final ValueNotifier<int> _percent = ValueNotifier(0);
  late StreamSubscription<EngineTelemetry> _readings;

  @override
  void initState() {
    super.initState();
    _readings = widget.telemetry.listen(_onReading);
  }

  @override
  void didUpdateWidget(CpuChip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.telemetry == oldWidget.telemetry) return;
    _readings.cancel();
    _readings = widget.telemetry.listen(_onReading);
  }

  void _onReading(EngineTelemetry telemetry) {
    _shown.value = CpuChip.format(telemetry.cpuLoad);
    _percent.value = (telemetry.cpuLoad * 100).round();
  }

  @override
  void dispose() {
    _readings.cancel();
    _shown.dispose();
    _percent.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: _percent,
    builder: (context, percent, child) => Semantics(
      container: true,
      excludeSemantics: true,
      label: _label,
      value: '$percent %',
      child: child,
    ),
    child: ValueListenableBuilder(
      valueListenable: _shown,
      builder: (context, shown, _) => StatusChip(label: _label, value: shown),
    ),
  );
}
