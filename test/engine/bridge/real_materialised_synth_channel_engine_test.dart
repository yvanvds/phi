import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:phi/domain/synth/fm_synth.dart';
import 'package:phi/domain/synth/sample_recipe.dart';
import 'package:phi/domain/synth/sampler_synth.dart';
import 'package:phi/domain/synth/sine_synth.dart';
import 'package:phi/domain/synth/synth_definition.dart';
import 'package:phi/domain/synth/va_synth.dart';
import 'package:phi/engine/bridge/real_materialised_synth.dart';
import 'package:yse/yse.dart';

/// [RealMaterialisedSynth] registers every pool on its voice's allocated MIDI
/// channel (issue #569), against the real engine.
///
/// A clip transport hands every event to every synth it is connected to
/// (`ClipTransport.connectSynth`), so two voices of the same kind only stay
/// apart if each pool filters on its own channel. Each test builds two synths
/// of one kind on channels 1 and 2, each rendering into its own mix bus, sends
/// one note on channel 1 to **both** — what the transport does — and checks
/// that only the channel-1 bus sounds.
///
/// Headless, on an offline session.
void main() {
  late Directory temp;
  late Channel busOne;
  late Channel busTwo;
  final synths = <RealMaterialisedSynth>[];

  setUpAll(() {
    System.instance
      ..requestedSampleRate = 48000
      ..initOffline();
  });

  tearDownAll(() => System.instance.close());

  setUp(() {
    temp = Directory.systemTemp.createTempSync('phi_569_');
    busOne = Channel.create('voice-1', parent: Channel.master);
    busTwo = Channel.create('voice-2', parent: Channel.master);
  });

  tearDown(() {
    for (final s in synths) {
      s.dispose();
    }
    synths.clear();
    busOne.dispose();
    busTwo.dispose();
    temp.deleteSync(recursive: true);
  });

  Channel? resolve(int id) => switch (id) {
    1 => busOne,
    2 => busTwo,
    _ => null,
  };

  RealMaterialisedSynth materialise(SynthDefinition def, int channel) {
    final s = RealMaterialisedSynth(def, channel: channel, busResolver: resolve)
      ..bindToBus(channel);
    synths.add(s);
    return s;
  }

  /// Renders [blocks] engine blocks and returns the loudest post-fader peak
  /// each bus showed along the way.
  ({double one, double two}) render(int blocks) {
    var one = 0.0;
    var two = 0.0;
    for (var i = 0; i < blocks; i++) {
      System.instance
        ..renderOffline(1)
        ..update();
      one = math.max(one, busOne.peakLinearPost());
      two = math.max(two, busTwo.peakLinearPost());
    }
    return (one: one, two: two);
  }

  int voiceCount(SynthDefinition def) => switch (def) {
    SineSynth(:final voiceCount) => voiceCount,
    VaSynth(:final voiceCount) => voiceCount,
    FmSynth(:final voiceCount) => voiceCount,
    SamplerSynth(:final voiceCount) => voiceCount,
    _ => throw ArgumentError.value(def, 'def'),
  };

  /// Pumps the session until every synth in [all] has cloned [count] voices.
  ///
  /// The engine clones a synth's voices on its setup pool, off this thread,
  /// only once the synth is attached to a sound — and a note that reaches the
  /// audio thread before the clone lands is dropped (issue #588). How long
  /// that takes is wall-clock time on a loaded machine, not a number of
  /// rendered blocks, so wait on [Synth.voiceCount] against a deadline.
  void waitForVoices(List<RealMaterialisedSynth> all, int count) {
    final clock = Stopwatch()..start();
    while (all.any((s) => s.synth.voiceCount < count) &&
        clock.elapsed < const Duration(seconds: 10)) {
      render(4);
      sleep(const Duration(milliseconds: 5));
    }
    for (final s in all) {
      expect(s.synth.voiceCount, count, reason: 'voices should clone');
    }
  }

  /// Builds two synths from [def] on channels 1 and 2, broadcasts a channel-1
  /// note to both, and expects only the channel-1 voice to sound.
  void expectOnlyChannelOneSounds(SynthDefinition def) {
    final first = materialise(def, 1);
    final second = materialise(def, 2);
    // The engine clones the pools' voices off this thread once the sounds
    // start; a note sent before that is dropped.
    waitForVoices([first, second], voiceCount(def));

    for (final s in [first, second]) {
      s.synth.noteOn(60, channel: 1, velocity: 1);
    }
    final peaks = render(40);

    expect(
      peaks.one,
      greaterThan(0.01),
      reason: 'the channel-1 voice plays its own note',
    );
    expect(
      peaks.two,
      lessThan(1e-4),
      reason: 'the channel-2 voice ignores a channel-1 note',
    );
  }

  test('sine voices answer only their own channel', () {
    expectOnlyChannelOneSounds(const SineSynth(voiceCount: 2));
  });

  test('VA voices answer only their own channel', () {
    expectOnlyChannelOneSounds(const VaSynth(voiceCount: 2));
  });

  test('FM voices answer only their own channel', () {
    expectOnlyChannelOneSounds(const FmSynth(voiceCount: 2));
  });

  test('sampler voices answer only their own channel', () {
    final wav = p.join(temp.path, 'tone.wav');
    File(wav).writeAsBytesSync(_sineWav(seconds: 1, sampleRate: 48000));
    expectOnlyChannelOneSounds(
      SamplerSynth(recipe: SampleRecipe(file: wav), voiceCount: 2),
    );
  });

  test('a channel-2 note reaches only the channel-2 VA voice', () {
    final first = materialise(const VaSynth(voiceCount: 2), 1);
    final second = materialise(const VaSynth(voiceCount: 2), 2);
    waitForVoices([first, second], 2);

    for (final s in [first, second]) {
      s.synth.noteOn(64, channel: 2, velocity: 1);
    }
    final peaks = render(40);

    expect(peaks.two, greaterThan(0.01));
    expect(peaks.one, lessThan(1e-4));
  });
}

/// A mono 16-bit PCM WAV of a 440 Hz sine at half scale.
Uint8List _sineWav({required double seconds, required int sampleRate}) {
  final frames = (seconds * sampleRate).round();
  final data = ByteData(44 + frames * 2);
  void ascii(int offset, String s) {
    for (var i = 0; i < s.length; i++) {
      data.setUint8(offset + i, s.codeUnitAt(i));
    }
  }

  ascii(0, 'RIFF');
  data.setUint32(4, 36 + frames * 2, Endian.little);
  ascii(8, 'WAVE');
  ascii(12, 'fmt ');
  data
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little) // PCM
    ..setUint16(22, 1, Endian.little) // mono
    ..setUint32(24, sampleRate, Endian.little)
    ..setUint32(28, sampleRate * 2, Endian.little)
    ..setUint16(32, 2, Endian.little)
    ..setUint16(34, 16, Endian.little);
  ascii(36, 'data');
  data.setUint32(40, frames * 2, Endian.little);
  for (var i = 0; i < frames; i++) {
    final v = math.sin(2 * math.pi * 440 * i / sampleRate) * 0.5 * 32767;
    data.setInt16(44 + i * 2, v.round(), Endian.little);
  }
  return data.buffer.asUint8List();
}
