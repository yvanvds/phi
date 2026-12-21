import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/synth/sine_synth.dart';
import 'package:phi/engine/bridge/midi_transport.dart';
import 'package:phi/engine/bridge/patch_clock.dart';
import 'package:phi/engine/bridge/real_materialised_synth.dart';
import 'package:phi/engine/bridge/real_midi_gateway.dart';
import 'package:phi/engine/bridge/real_patcher_gateway.dart';
import 'package:phi/engine/bridge/transport_note.dart';
import 'package:yse/yse.dart';

import '../test_support/wall_clock_wait.dart';

/// A transport on a published domain clock starts and stops on a beat of that
/// clock (issue #685), against the real engine: launched on a later bar of a
/// running clock, a clip is heard from its first note.
///
/// Headless, on an offline session. The transport's MIDI output is never
/// connected, so no device is opened.
void main() {
  const voices = 4;
  const audible = 0.01;
  const silent = 1e-4;

  late RealPatcherGateway patches;
  late RealMidiGateway midi;
  late PatchClock clock;
  late Channel bus;
  late RealMaterialisedSynth synth;
  final transports = <MidiTransport>[];

  /// Renders one block and returns the bus's peak in it.
  double block() {
    System.instance
      ..renderOffline(1)
      ..update();
    return bus.peakLinearPost();
  }

  /// Renders until the clock reaches [beat]; the loudest peak on the way.
  double renderTo(double beat) {
    var peak = 0.0;
    while (clock.beatPosition < beat) {
      peak = math.max(peak, block());
    }
    return peak;
  }

  /// A transport on the shared clock, playing [notes] on the synth.
  MidiTransport launchable(
    List<TransportNote> notes, {
    required double loopBeats,
  }) {
    final transport = midi.createTransportOn(clock)
      ..connectSynth(synth)
      ..setEvents(notes, loopBeats: loopBeats);
    transports.add(transport);
    return transport;
  }

  TransportNote note(double start, double length, {int pitch = 60}) =>
      TransportNote(
        startBeat: start,
        durationBeats: length,
        channel: 0,
        pitch: pitch,
        velocity: 1,
      );

  setUp(() {
    System.instance
      ..requestedSampleRate = 48000
      ..initOffline();
    patches = RealPatcherGateway();
    midi = RealMidiGateway();
    clock = patches.publishClock('domain.main', tempo: 120)!;
    bus = Channel.create('launch', parent: Channel.master);
    synth = RealMaterialisedSynth(
      const SineSynth(voiceCount: voices),
      channel: 1,
      busResolver: (id) => id == 1 ? bus : null,
    )..bindToBus(1);
    // Voices clone off this thread, in wall-clock time (issue #588).
    final waited = Stopwatch()..start();
    while (synth.synth.voiceCount < voices &&
        waited.elapsed < wallClockDeadline) {
      block();
      sleep(const Duration(milliseconds: 5));
    }
    expect(synth.synth.voiceCount, voices, reason: 'voices should clone');
  });

  tearDown(() {
    for (final transport in transports) {
      transport.dispose();
    }
    transports.clear();
    synth.dispose();
    bus.dispose();
    clock.dispose();
    patches.disposeAll();
    System.instance.close();
  });

  /// The first bar line at least a bar away, on a clock that is running.
  double laterBar() => ((clock.beatPosition / 4).ceil() + 1) * 4.0;

  for (final (name, loopBeats) in [('looping', 4.0), ('not looping', 0.0)]) {
    test('launched on a later bar it plays its first note, $name', () {
      // Well past the clip's own length, so its beats are all in the clock's
      // past.
      renderTo(9);
      final bar = laterBar();
      final clip = launchable([note(0, 0.5)], loopBeats: loopBeats)
        ..playAt(bar);

      expect(renderTo(bar - 0.05), lessThan(silent), reason: 'before the bar');
      expect(clip.isPlaying, isFalse);
      expect(renderTo(bar + 0.25), greaterThan(audible), reason: 'on the bar');
      expect(clip.isPlaying, isTrue);

      // The next pass, a bar on: only a looping clip plays again.
      renderTo(bar + 3);
      expect(renderTo(bar + 3.95), lessThan(silent), reason: 'the note ended');
      expect(
        renderTo(bar + 4.25),
        loopBeats > 0 ? greaterThan(audible) : lessThan(silent),
      );
    });
  }

  test('stopped on a bar it releases its note there', () {
    final bar = laterBar();
    final clip = launchable([note(0, 16)], loopBeats: 16)
      ..playAt(bar)
      ..stopAt(bar + 4);
    renderTo(bar + 3);
    expect(renderTo(bar + 3.95), greaterThan(audible), reason: 'still held');
    renderTo(bar + 6);
    expect(clip.isPlaying, isFalse);
    expect(renderTo(bar + 7), lessThan(silent), reason: 'released');
  });

  test('a cancelled launch stays silent', () {
    final bar = laterBar();
    final clip = launchable([note(0, 1)], loopBeats: 4)
      ..playAt(bar)
      ..cancelPlayAt();
    expect(renderTo(bar + 2), lessThan(silent));
    expect(clip.isPlaying, isFalse);
  });

  test('a cancelled stop plays on', () {
    final bar = laterBar();
    final clip = launchable([note(0, 16)], loopBeats: 16)
      ..playAt(bar)
      ..stopAt(bar + 2)
      ..cancelStopAt();
    renderTo(bar + 4);
    expect(renderTo(bar + 5), greaterThan(audible));
    expect(clip.isPlaying, isTrue);
  });

  test('handing over on a beat keeps a pitch both clips play', () {
    final bar = laterBar();
    launchable([note(0, 4)], loopBeats: 4)
      ..playAt(bar)
      ..stopAt(bar + 4);
    final next = launchable([note(0, 4)], loopBeats: 4)..playAt(bar + 4);
    renderTo(bar + 6);
    // Released after the new note-on, the old note would have ended it by now.
    expect(renderTo(bar + 7), greaterThan(audible));
    expect(next.isPlaying, isTrue);
  });

  test('neither paces nor disposes the clock it shares', () {
    midi.createTransportOn(clock)
      ..setTempo(33)
      ..dispose();
    block();
    expect(clock.currentTempo, 120);
    final from = clock.beatPosition;
    for (var i = 0; i < 375; i++) {
      block(); // One second in all.
    }
    expect(clock.beatPosition - from, closeTo(2, 0.02));
  });

  test('follows a tempo change of the shared clock', () {
    final bar = laterBar();
    launchable([note(0, 0.5)], loopBeats: 0).playAt(bar);
    clock.setTempo(240);
    expect(renderTo(bar - 0.05), lessThan(silent));
    expect(renderTo(bar + 0.25), greaterThan(audible));
  });
}
