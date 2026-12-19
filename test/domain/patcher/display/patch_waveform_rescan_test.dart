import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/patcher/display/patch_waveform_rescan.dart';

/// How often a waveform's columns may be read again during a recording
/// (issue #599).
void main() {
  test('a buffer of seconds is scanned on every poll', () {
    expect(PatchWaveformRescan.interval(0), Duration.zero);
    expect(PatchWaveformRescan.interval(30 * 48000), Duration.zero);
  });

  test('a buffer of minutes waits in proportion to its length', () {
    expect(
      PatchWaveformRescan.interval(10 * 60 * 48000),
      const Duration(milliseconds: 288),
    );
    expect(
      PatchWaveformRescan.interval(20 * 60 * 48000),
      const Duration(milliseconds: 576),
    );
  });
}
