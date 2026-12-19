import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/fx/fx_definition.dart';
import 'package:phi/domain/fx/fx_kind.dart';
import 'package:phi/domain/project/entity_address.dart';
import 'package:phi/domain/project/project_registry.dart';
import 'package:phi/domain/synth/fm_synth.dart';
import 'package:phi/domain/synth/sine_synth.dart';
import 'package:phi/domain/synth/synth_definition.dart';
import 'package:phi/domain/synth/va_synth.dart';
import 'package:phi/domain/tracks/devices/effect_device.dart';
import 'package:phi/domain/tracks/devices/instrument_device.dart';
import 'package:phi/domain/tracks/return_track.dart';
import 'package:phi/domain/tracks/track.dart';
import 'package:phi/domain/tracks/track_group.dart';
import 'package:phi/domain/tracks/track_send.dart';
import 'package:phi/engine/bridge/real_fx_gateway.dart';
import 'package:phi/engine/bridge/real_materialised_synth.dart';
import 'package:phi/engine/bridge/real_synth_gateway.dart';
import 'package:phi/engine/bridge/real_yse_gateway.dart';
import 'package:phi/engine/state/tracks/live_tracks.dart';
import 'package:phi/engine/state/tracks/synth_track_instrument.dart';
import 'package:yse/yse.dart';

/// [LiveTracks] against the real engine (issue #686): twenty tracks sound, each
/// from its own synth into its own channel.
///
/// Headless, on an offline session. The session is opened here and not through
/// [RealYseGateway], which would open every MIDI input of the machine.
void main() {
  const trackCount = 20;

  EntityAddress at(String dotted) => EntityAddress.parse(dotted);
  EntityAddress track(int i) => at(i.isEven ? 'track.low.t$i' : 'track.t$i');

  late ProjectRegistry registry;
  late LiveTracks tracks;

  setUpAll(() {
    System.instance
      ..requestedSampleRate = 48000
      ..initOffline();
  });

  tearDownAll(() => System.instance.close());

  void sync() => tracks
    ..syncBuses(registry)
    ..syncDevices();

  setUp(() {
    final yse = RealYseGateway();
    tracks = LiveTracks(
      gateway: yse,
      synthGateway: RealSynthGateway(busResolver: yse.busResolver()),
      fxGateway: RealFxGateway(busResolver: yse.busResolver()),
    );
    registry = ProjectRegistry();
    registry
      ..addListener(sync)
      ..createEntity(at('track.verb'), payload: ReturnTrack())
      ..createGroup(at('track.low'), payload: TrackGroup());
  });

  tearDown(() {
    registry.dispose();
    tracks.dispose();
  });

  RealMaterialisedSynth synthOf(EntityAddress address) =>
      (tracks.instruments.at(address)! as SynthTrackInstrument).synth
          as RealMaterialisedSynth;

  /// Renders [blocks] engine blocks and returns the loudest meter reading of
  /// each strip along the way.
  Map<EntityAddress, double> render(int blocks) {
    final addresses = [
      at('track.verb'),
      at('track.low'),
      for (var i = 0; i < trackCount; i++) track(i),
    ];
    final peaks = {for (final address in addresses) address: 0.0};
    for (var i = 0; i < blocks; i++) {
      System.instance
        ..renderOffline(1)
        ..update();
      tracks.updateMeters();
      for (final address in addresses) {
        final peak = tracks.stripAt(address)?.peak.value ?? 0;
        peaks[address] = math.max(peaks[address]!, peak);
      }
    }
    return peaks;
  }

  /// The engine clones a synth's voices off this thread, and drops a note that
  /// comes before they are there (issue #588).
  void waitForVoices() {
    final clock = Stopwatch()..start();
    bool ready() => [
      for (var i = 0; i < trackCount; i++) synthOf(track(i)).synth.voiceCount,
    ].every((count) => count == 2);
    while (!ready() && clock.elapsed < const Duration(seconds: 10)) {
      render(4);
      sleep(const Duration(milliseconds: 5));
    }
    expect(ready(), isTrue, reason: 'voices should clone');
  }

  void createTracks() {
    for (var i = 0; i < trackCount; i++) {
      final SynthDefinition synth = switch (i % 3) {
        0 => const SineSynth(voiceCount: 2),
        1 => const VaSynth(voiceCount: 2),
        _ => const FmSynth(voiceCount: 2),
      };
      registry.createEntity(
        track(i),
        payload: Track(
          instrument: InstrumentDevice.synth(synth),
          effects: [
            EffectDevice(
              const FxDefinition(
                kind: FxKind.lowpass,
                params: {'frequency': 8000},
              ),
            ),
          ],
          sends: [TrackSend(to: at('track.verb'), level: 0.5)],
        ),
      );
    }
    waitForVoices();
  }

  test('twenty tracks with their own instrument all sound', () {
    createTracks();
    for (var i = 0; i < trackCount; i++) {
      tracks.instruments.at(track(i))!.noteOn(60, velocity: 1);
    }
    final peaks = render(60);
    for (final MapEntry(key: address, value: peak) in peaks.entries) {
      expect(peak, greaterThan(0.005), reason: '$address should sound');
    }
  });

  test('a note on one track is heard there, in its group and its return, and '
      'nowhere else', () {
    createTracks();
    // Past the sixteen channels the old voices had.
    tracks.instruments.at(track(18))!.noteOn(60, velocity: 1);
    final peaks = render(60);
    final heard = {track(18), at('track.low'), at('track.verb')};
    for (final MapEntry(key: address, value: peak) in peaks.entries) {
      expect(
        peak,
        heard.contains(address) ? greaterThan(0.005) : lessThan(1e-4),
        reason: '$address',
      );
    }
  });

  test('a held note goes on through a regroup, and stops being heard when its '
      'group is muted', () {
    createTracks();
    tracks.instruments.at(track(1))!.noteOn(60, velocity: 1);
    expect(render(40)[track(1)], greaterThan(0.005));

    registry.move(track(1), at('track.low.moved'));
    render(8);
    expect(
      tracks.stripAt(at('track.low.moved'))!.peak.value,
      greaterThan(0.005),
    );
    expect(tracks.stripAt(at('track.low'))!.peak.value, greaterThan(0.005));

    registry.updateGroupPayload(at('track.low'), TrackGroup(muted: true));
    render(40);
    expect(tracks.stripAt(at('track.low'))!.peak.value, lessThan(1e-4));
  });
}
