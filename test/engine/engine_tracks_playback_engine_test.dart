import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/midi/midi_clip.dart';
import 'package:phi/domain/midi/midi_note.dart';
import 'package:phi/domain/midi/store/clip_document.dart';
import 'package:phi/domain/project/entity_address.dart';
import 'package:phi/domain/project/project_registry.dart';
import 'package:phi/domain/synth/sine_synth.dart';
import 'package:phi/domain/time_domains/time_domain.dart';
import 'package:phi/domain/tracks/devices/instrument_device.dart';
import 'package:phi/domain/tracks/edit/slot_location.dart';
import 'package:phi/domain/tracks/track.dart';
import 'package:phi/domain/tracks/track_slot.dart';
import 'package:phi/engine/bridge/real_materialised_synth.dart';
import 'package:phi/engine/bridge/real_midi_gateway.dart';
import 'package:phi/engine/bridge/real_patcher_gateway.dart';
import 'package:phi/engine/bridge/real_synth_gateway.dart';
import 'package:phi/engine/engine.dart';
import 'package:phi/engine/state/tracks/synth_track_instrument.dart';
import 'package:phi/engine/state/tracks/track_players.dart';
import 'package:yse/yse.dart' as yse_api;

import 'test_doubles/offline_yse_gateway.dart';
import 'test_support/wall_clock_wait.dart';

/// Tracks that launch clips on the real engine (issue #687): what sounds, and
/// when.
///
/// Headless, on an offline session. No track plays on the MIDI output, so no
/// port is opened.
void main() {
  const audible = 0.01;
  const silent = 1e-4;

  /// 16 ms, a frame of the app.
  const blocksPerFrame = 6;

  EntityAddress at(String dotted) => EntityAddress.parse(dotted);
  final main = at('domain.main');
  final side = at('domain.side');
  final bass = at('track.bass');
  final lead = at('track.lead');

  late OfflineYseGateway yse;
  late PhiEngine engine;
  late ProjectRegistry registry;
  late TrackPlayers players;

  /// Blocks rendered so far.
  var now = 0;

  /// The loudness of each track in each block.
  late Map<EntityAddress, List<double>> peaks;

  void render(int blocks) => yse.render(
    blocks,
    onBlock: () {
      now++;
      engine.tracks.updateMeters();
      for (final MapEntry(key: track, value: list) in peaks.entries) {
        list.add(engine.tracks.stripAt(track)!.peak.value);
      }
      if (now % blocksPerFrame == 0) engine.tracks.onFrame();
    },
  );

  /// A clip of one bar with notes of [length] beats on [starts].
  Map<String, Object?> clip(List<double> starts, double length) => ClipDocument(
    source: MidiClip(
      notes: [
        for (final start in starts)
          MidiNote(pitch: 60, start: start, duration: length, velocity: 1),
      ],
      bars: 1,
    ),
  ).toJson();

  Track track({EntityAddress? domain}) => Track(
    domain: domain ?? main,
    instrument: InstrumentDevice.synth(const SineSynth(voiceCount: 4)),
    slots: [
      for (final name in ['beats', 'held', 'other'])
        TrackSlot(id: name, clip: at('clip.$name')),
    ],
  );

  setUp(() {
    now = 0;
    peaks = {bass: [], lead: []};
    yse = OfflineYseGateway()..requestedSampleRate = 48000;
    engine = PhiEngine(
      yse,
      midiGateway: RealMidiGateway(),
      patcherGateway: RealPatcherGateway(busResolver: yse.busResolver()),
      synthGateway: RealSynthGateway(busResolver: yse.busResolver()),
      telemetryInterval: const Duration(hours: 1),
    )..start();
    registry = ProjectRegistry()
      ..createEntity(main, payload: const TimeDomain(name: 'main', tempo: 120))
      ..createEntity(side, payload: const TimeDomain(name: 'side', tempo: 90))
      ..createEntity(at('clip.beats'), payload: clip([0, 1, 2, 3], 0.25))
      ..createEntity(at('clip.held'), payload: clip([0], 4))
      ..createEntity(at('clip.other'), payload: clip([0], 4))
      ..createEntity(bass, payload: track())
      ..createEntity(lead, payload: track());
    engine.bindProject(registry);
    players = engine.tracks.players;

    // Voices clone off this thread, in wall-clock time (issue #588).
    bool ready() => [bass, lead].every((track) {
      final instrument = engine.tracks.instruments.at(track)!;
      final synth = (instrument as SynthTrackInstrument).synth;
      return (synth as RealMaterialisedSynth).synth.voiceCount == 4;
    });
    waitUntil(
      ready,
      step: () => render(1),
      pause: const Duration(milliseconds: 5),
    );
    expect(ready(), isTrue, reason: 'voices should clone');
  });

  tearDown(() async {
    await engine.dispose();
    registry.dispose();
  });

  void launch(EntityAddress track, String slot) =>
      expect(players.launch([SlotLocation(track, slot)]), isEmpty);

  /// The blocks since [from] in which [track] went from silent to audible.
  List<int> onsets(EntityAddress track, {int from = 0}) {
    final result = <int>[];
    var quiet = true;
    for (var i = 0; i < peaks[track]!.length; i++) {
      final peak = peaks[track]![i];
      if (quiet && peak > audible) {
        if (i >= from) result.add(i);
        quiet = false;
      } else if (peak < silent) {
        quiet = true;
      }
    }
    return result;
  }

  double quietest(EntityAddress track, int from, int to) =>
      peaks[track]!.sublist(from, to).reduce(math.min);

  /// One beat at 120 BPM: half a second of 128-frame blocks.
  const beat = 187.5;

  test('tracks launched at different moments are on one beat grid', () {
    launch(bass, 'beats');
    render((beat * 5.3).round());
    launch(lead, 'beats');
    render((beat * 6).round());

    final first = onsets(bass);
    final second = onsets(lead);
    expect(first, hasLength(greaterThanOrEqualTo(11)));
    for (final (i, onset) in first.indexed) {
      expect(onset, closeTo(first.first + i * beat, 2));
    }
    // The next bar of the bass is its third.
    expect(second.first, closeTo(first[8], 1));
    for (final (i, onset) in second.indexed) {
      expect(onset, closeTo(first[8 + i], 1));
    }
  });

  test('a tempo change bends every track in the domain together', () {
    launch(bass, 'beats');
    launch(lead, 'beats');
    render((beat * 2.5).round());
    final changed = now;
    registry.updateEntityPayload(
      main,
      const TimeDomain(name: 'main', tempo: 60),
    );
    render((beat * 8).round());

    final after = onsets(bass, from: changed);
    expect(after, hasLength(greaterThanOrEqualTo(3)));
    for (var i = 1; i < after.length; i++) {
      expect(after[i] - after[i - 1], closeTo(2 * beat, 2));
    }
    expect(onsets(lead), onsets(bass));
  });

  test('a clip that gets longer while it is recorded into plays on in place', () {
    launch(bass, 'held');
    render((beat * 9).round());
    final first = onsets(bass).first;
    final recorder = engine.tracks.recorder;
    engine.tracks.record(
      SlotLocation(bass, 'held'),
      grow: true,
      write: (_, notes, {required grow}) => registry.updateEntityPayload(
        at('clip.held'),
        ClipDocument(
          source: MidiClip(
            notes: const [
              MidiNote(pitch: 60, start: 0, duration: 4, velocity: 1),
            ],
            bars: 1,
          ).withNotes(notes, grow: grow),
        ).toJson(),
      ),
    );
    recorder.noteOn(67, 1);
    render((beat * 4).round());
    recorder.noteOff(67);
    recorder.stop();
    final grown = now;
    // The clip is two bars now, and the second plays: what it began again falls
    // silent, until the first comes round.
    render((beat * 6).round());
    expect(players.at(bass)!.lastDeck!.loopBeats, 8);
    expect(
      peaks[bass]!.sublist(grown + 90, grown + 400),
      everyElement(lessThan(silent)),
    );
    expect(onsets(bass, from: grown + 90).first, closeTo(first + beat * 16, 2));
  });

  test('switching between clips that share a pitch does not cut the note', () {
    launch(bass, 'held');
    render(beat.round());
    final start = onsets(bass).single;
    for (final slot in ['other', 'held']) {
      launch(bass, slot);
      render((beat * 4).round());
      expect(players.at(bass)!.playing!.id, slot);
    }
    render((beat * 2).round());
    // Two switches, on the bars after the first.
    expect(quietest(bass, start + 40, now), greaterThan(audible));
  });

  test('moving to another domain does not cut a shared note either', () {
    launch(lead, 'beats');
    launch(bass, 'held');
    render((beat * 2).round());
    registry.updateEntityPayload(bass, track(domain: side));
    render(blocksPerFrame * 4);
    expect(players.at(bass)!.queued, isNull, reason: 'side is silent');
    final moved = now;
    render((beat * 3).round());
    expect(quietest(bass, moved + 40, now), greaterThan(audible));
  });

  test('live code plays a clip in no slot, and moves the volume of the channel '
      'itself', () async {
    /// The loudest block of the last beat.
    double loudness() =>
        peaks[bass]!.sublist(now - beat.round()).reduce(math.max);

    registry.updateEntityPayload(bass, track().copyWith(slots: []));
    expect(players.playClip(bass, at('clip.beats')), isTrue);
    render((beat * 2).round());
    expect(onsets(bass), hasLength(2));
    final before = loudness();

    yse_api.Bus.publish(
      'channel.track.bass.volume',
      const yse_api.BusFloat(0.25),
    );
    // Phi does not come into it: the engine hears this before any Dart runs.
    render((beat * 2).round());
    expect(loudness() / before, closeTo(0.25, 0.05));

    // Phi's fader follows, and keeps the level.
    await pumpEventQueue();
    expect(engine.tracks.stripAt(bass)!.volume, closeTo(0.25, 1e-6));
    render((beat * 2).round());
    expect(loudness() / before, closeTo(0.25, 0.05));

    // Muted, the channel is out of reach.
    registry.updateEntityPayload(bass, track().copyWith(muted: true));
    yse_api.Bus.publish('channel.track.bass.volume', const yse_api.BusFloat(1));
    render((beat * 2).round());
    expect(peaks[bass]!.last, lessThan(silent));
  });

  test('stopping all is silent soon after, mid-note', () {
    launch(bass, 'held');
    render(beat.round());
    players.stopAll();
    render((beat * 2).round());
    expect(peaks[bass]!.last, lessThan(silent));
  });
}
