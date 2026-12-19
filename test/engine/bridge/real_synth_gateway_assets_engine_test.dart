import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:phi/domain/synth/fm_synth.dart';
import 'package:phi/domain/synth/sample_recipe.dart';
import 'package:phi/domain/synth/sampler_synth.dart';
import 'package:phi/domain/synth/synth_definition.dart';
import 'package:phi/engine/bridge/real_materialised_synth.dart';
import 'package:phi/engine/bridge/real_synth_gateway.dart';
import 'package:yse/yse.dart';

import '../test_support/pin_engine_log_file.dart';
import '../test_support/sine_wav.dart';
import '../test_support/wall_clock_wait.dart';

/// [RealSynthGateway] resolves a synth's project-relative asset refs against
/// the open project's folder, not the process's working directory (issue
/// #576), against the real engine.
///
/// Every test runs from a working directory outside the project, the way an
/// installed Phi does. The project holds `assets/tone.wav`, an SFZ over it and
/// a DX7 bank whose every patch is silent, so each loader shows whether it
/// found its file: a sampler that found its instrument clones voices (one that
/// did not stays voiceless), and an FM voice that found the bank plays its
/// silent patch instead of the built-in test patch.
///
/// Headless, on an offline session.
void main() {
  late Directory temp;
  late Directory oldCwd;
  late String project;
  late Channel bus;
  late RealSynthGateway gateway;
  final synths = <RealMaterialisedSynth>[];

  setUpAll(() {
    System.instance
      ..requestedSampleRate = 48000
      ..initOffline();
  });

  tearDownAll(() => System.instance.close());

  setUp(() {
    temp = Directory.systemTemp.createTempSync('phi_576_');
    project = p.join(temp.path, 'gig.phi');
    final assets = Directory(p.join(project, 'assets'))
      ..createSync(recursive: true);
    File(p.join(assets.path, 'tone.wav'))
        .writeAsBytesSync(sineWav(seconds: 1, sampleRate: 48000));
    File(p.join(assets.path, 'keys.sfz'))
        .writeAsStringSync('<region> sample=tone.wav pitch_keycenter=60\n');
    File(p.join(assets.path, 'silent.syx')).writeAsBytesSync(_silentDx7Bank());

    oldCwd = Directory.current;
    pinEngineLogFile();
    Directory.current = Directory(p.join(temp.path, 'elsewhere'))..createSync();

    bus = Channel.create('voice-1', parent: Channel.master);
    gateway = RealSynthGateway(busResolver: (_) => bus);
  });

  tearDown(() {
    for (final s in synths) {
      s.dispose();
    }
    synths.clear();
    bus.dispose();
    Directory.current = oldCwd;
    temp.deleteSync(recursive: true);
  });

  RealMaterialisedSynth materialise(SynthDefinition def) {
    final s = gateway.materialiseSynth(def, channel: 1) as RealMaterialisedSynth
      ..bindToBus(1);
    synths.add(s);
    return s;
  }

  /// Renders [blocks] engine blocks and returns the bus's loudest post-fader
  /// peak along the way.
  double render(int blocks) {
    var peak = 0.0;
    for (var i = 0; i < blocks; i++) {
      System.instance
        ..renderOffline(1)
        ..update();
      peak = math.max(peak, bus.peakLinearPost());
    }
    return peak;
  }

  /// Pumps the session until [s] has cloned [count] voices, or gives up; the
  /// engine clones a pool's voices off this thread once its sound starts.
  int settleVoices(RealMaterialisedSynth s, int count) {
    waitUntil(
      () => s.synth.voiceCount >= count,
      step: () => render(4),
      pause: const Duration(milliseconds: 5),
    );
    return s.synth.voiceCount;
  }

  /// The peak [s] reaches on its bus for one channel-1 note.
  double notePeak(RealMaterialisedSynth s) {
    s.synth.noteOn(60, channel: 1, velocity: 1);
    return render(40);
  }

  group('with the project folder set', () {
    setUp(() => gateway.projectFolder = project);

    test('an SFZ ref loads from <project>/assets', () {
      final s = materialise(
        const SamplerSynth(sfzAsset: 'assets/keys.sfz', voiceCount: 2),
      );
      expect(settleVoices(s, 2), 2, reason: 'the instrument loaded');
      expect(notePeak(s), greaterThan(0.01));
    });

    test('a sample-recipe ref loads from <project>/assets', () {
      final s = materialise(
        const SamplerSynth(
          recipe: SampleRecipe(file: 'assets/tone.wav'),
          voiceCount: 2,
        ),
      );
      expect(settleVoices(s, 2), 2);
      expect(notePeak(s), greaterThan(0.01), reason: 'the sample loaded');
    });

    test('a DX7 bank ref loads from <project>/assets', () {
      final s = materialise(
        const FmSynth(bankAsset: 'assets/silent.syx', voiceCount: 2),
      );
      expect(settleVoices(s, 2), 2);
      expect(
        notePeak(s),
        lessThan(1e-4),
        reason: 'the bank\'s silent patch, not the built-in test patch',
      );
    });

    test('an absolute ref passes through unchanged', () {
      final s = materialise(
        SamplerSynth(sfzAsset: p.join(project, 'assets', 'keys.sfz')),
      );
      expect(settleVoices(s, 8), 8);
    });
  });

  group('with no project folder (a never-saved project)', () {
    test('a relative SFZ ref is looked up from the working directory', () {
      final s = materialise(
        const SamplerSynth(sfzAsset: 'assets/keys.sfz', voiceCount: 2),
      );
      expect(settleVoices(s, 2), 0, reason: 'nothing at ./assets/keys.sfz');
    });

    test('a relative DX7 bank ref falls back to the built-in patch', () {
      final s = materialise(
        const FmSynth(bankAsset: 'assets/silent.syx', voiceCount: 2),
      );
      expect(settleVoices(s, 2), 2);
      expect(notePeak(s), greaterThan(0.01), reason: 'the test patch sounds');
    });
  });

  test('a folder set later reaches the next materialisation', () {
    const def = SamplerSynth(sfzAsset: 'assets/keys.sfz', voiceCount: 2);
    expect(settleVoices(materialise(def), 2), 0);

    gateway.projectFolder = project;
    expect(settleVoices(materialise(def), 2), 2);
  });
}

/// A DX7 32-voice bulk dump (`F0 43 00 09 20 00`, 4096 data bytes, checksum,
/// `F7`) whose every voice is zeroed — all six operators at output level 0, so
/// every patch is silent.
Uint8List _silentDx7Bank() {
  final bytes = Uint8List(4104);
  bytes.setAll(0, const [0xF0, 0x43, 0x00, 0x09, 0x20, 0x00]);
  // 4096 zero data bytes sum to 0, so the checksum byte (two's complement of
  // the sum, 7-bit) is 0 as well.
  bytes[4102] = 0x00;
  bytes[4103] = 0xF7;
  return bytes;
}
