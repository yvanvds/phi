import 'dart:math' as math;

import '../../engine/test_doubles/fake_yse_gateway.dart';

/// A [FakeYseGateway] with sound on every channel: the meters and the CPU load move
/// with [seconds].
class MovingYseGateway extends FakeYseGateway {
  double seconds = 0;

  double _level(int channel) => 0.5 + 0.4 * math.sin(seconds * 5 + channel);

  @override
  double channelPeak(int channelId) => _level(channelId);

  @override
  double get masterPeak => _level(0);

  @override
  double masterPeakOutput(int output) => _level(output);

  @override
  double get cpuLoad => 0.01 + 0.005 * math.sin(seconds * 3);
}
