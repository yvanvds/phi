import 'dart:math' as math;
import 'dart:typed_data';

import 'package:phi/domain/patcher/display/patch_grid_meter_reading.dart';
import 'package:phi/domain/patcher/display/patch_meter_reading.dart';
import 'package:phi/domain/patcher/display/patch_scope_trace.dart';
import 'package:phi/domain/patcher/display/patch_spectrum_frame.dart';

import '../../engine/test_doubles/fake_patcher_gateway.dart';

/// A [FakePatcherGateway] with a signal on every meter and graph: they move with
/// [seconds].
class MovingPatcherGateway extends FakePatcherGateway {
  double seconds = 0;

  double _level(int n) => 0.5 + 0.4 * math.sin(seconds * 5 + n);

  Float32List _levels(int count) =>
      Float32List.fromList([for (var i = 0; i < count; i++) _level(i)]);

  int get _frame => (seconds * 1000).floor();

  @override
  PatchMeterReading? readMeter(int instanceId, int handleId) =>
      PatchMeterReading(level: _level(handleId), heldPeak: 1, clip: false);

  @override
  PatchGridMeterReading? readGridMeter(int instanceId, int handleId) =>
      PatchGridMeterReading(levels: _levels(1), muted: const [false]);

  @override
  PatchScopeTrace? readScope(int instanceId, int handleId) => PatchScopeTrace(
    xy: false,
    traceNumber: _frame,
    first: _levels(16),
    second: _levels(16),
  );

  @override
  PatchSpectrumFrame? readSpectrum(int instanceId, int handleId) =>
      PatchSpectrumFrame(
        phase: false,
        fftSize: 32,
        frameNumber: _frame,
        sampleRate: 48000,
        bins: _levels(17),
      );
}
