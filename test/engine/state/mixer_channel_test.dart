import 'package:flutter_test/flutter_test.dart';
import 'package:phi/engine/state/mixer_channel.dart';

void main() {
  late MixerChannel channel;
  late List<String> heard;

  setUp(() {
    heard = [];
    channel = MixerChannel.master();
    channel.addListener(() => heard.add('channel'));
    channel.peak.addListener(() => heard.add('peak'));
    channel.outputPeaks.addListener(() => heard.add('outputs'));
  });
  tearDown(() => channel.dispose());

  test('a level has its own listeners', () {
    channel.applyPeak(0.5);
    expect(channel.peak.value, 0.5);
    expect(heard, ['peak']);

    channel.applyOutputPeaks([0.1, 0.2]);
    expect(channel.outputPeaks.value, [0.1, 0.2]);
    expect(heard, ['peak', 'outputs']);

    channel.applyVolume(0.3);
    expect(heard, ['peak', 'outputs', 'channel']);
  });

  test('jitter is ignored, another number of outputs is not', () {
    channel
      ..applyPeak(0.5)
      ..applyOutputPeaks([0, 0]);
    heard.clear();

    channel
      ..applyPeak(0.5005)
      ..applyOutputPeaks([0.0005, 0]);
    expect(heard, isEmpty);

    channel.applyOutputPeaks([0, 0, 0]);
    expect(heard, ['outputs']);
  });
}
