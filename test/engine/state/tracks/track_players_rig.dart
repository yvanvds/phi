import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/midi/midi_clip.dart';
import 'package:phi/domain/midi/midi_note.dart';
import 'package:phi/domain/midi/store/clip_document.dart';
import 'package:phi/domain/project/project_registry.dart';
import 'package:phi/domain/synth/sine_synth.dart';
import 'package:phi/domain/time_domains/time_domain.dart';
import 'package:phi/domain/tracks/devices/instrument_device.dart';
import 'package:phi/domain/tracks/devices/midi_device.dart';
import 'package:phi/domain/tracks/edit/slot_location.dart';
import 'package:phi/domain/tracks/launch_quantisation.dart';
import 'package:phi/domain/tracks/track.dart';
import 'package:phi/domain/tracks/track_slot.dart';
import 'package:phi/engine/engine.dart';
import 'package:phi/engine/state/tracks/synth_track_instrument.dart';
import 'package:phi/engine/state/tracks/track_player.dart';
import 'package:phi/engine/state/tracks/track_players.dart';

import '../../../domain/tracks/track_fixtures.dart';
import '../../test_doubles/fake_midi_gateway.dart';
import '../../test_doubles/fake_midi_transport.dart';
import '../../test_doubles/fake_patch_clock.dart';
import '../../test_doubles/fake_patcher_gateway.dart';
import '../../test_doubles/fake_scene_renderer.dart';
import '../../test_doubles/fake_synth_gateway.dart';
import '../../test_doubles/fake_yse_gateway.dart';

/// [beat], apart from rounding.
Matcher isBeat(double beat) => closeTo(beat, 1e-5);

/// A [PhiEngine] on fakes, with tracks that share clips `clip.a`, `clip.b` and
/// `clip.c`. Each clip is one 4/4 bar with a single note: 60, 62 and 64.
///
/// The clocks only move through [go].
class TrackPlayersRig {
  TrackPlayersRig() {
    engine = PhiEngine(
      yse,
      midiGateway: midi,
      synthGateway: synths,
      patcherGateway: patcher,
      sceneRenderer: scene,
      telemetryInterval: const Duration(days: 1),
    );
    registry
      ..createEntity(
        addr('domain.main'),
        payload: const TimeDomain(name: 'main', tempo: 120),
      )
      ..createEntity(
        addr('domain.waltz'),
        payload: const TimeDomain(name: 'waltz', tempo: 60, beatsPerBar: 3),
      )
      ..createEntity(addr('clip.a'), payload: clip([60]))
      ..createEntity(addr('clip.b'), payload: clip([62]))
      ..createEntity(addr('clip.c'), payload: clip([64]));
    engine
      ..start()
      ..bindProject(registry);
  }

  /// How far ahead the engine must be told, in seconds: the 256 frames of the fake
  /// device, and 5 ms.
  static const double margin = 256 / 48000 + 0.005;

  /// From a launch in a silent domain to its first beat, in seconds.
  static const double silentLead = margin + 0.02;

  final FakeYseGateway yse = FakeYseGateway();
  final FakeMidiGateway midi = FakeMidiGateway();
  final FakeSynthGateway synths = FakeSynthGateway();
  final FakePatcherGateway patcher = FakePatcherGateway();
  final FakeSceneRenderer scene = FakeSceneRenderer();
  final ProjectRegistry registry = ProjectRegistry();
  late final PhiEngine engine;

  TrackPlayers get players => engine.tracks.players;

  Future<void> dispose() async {
    await engine.dispose();
    registry.dispose();
    await midi.dispose();
    await yse.dispose();
  }

  /// The payload of a clip with one note per beat.
  static Map<String, Object?> clip(List<double> pitches, {int bars = 1}) =>
      ClipDocument(
        source: MidiClip(
          notes: [
            for (final (beat, pitch) in pitches.indexed)
              MidiNote(
                pitch: pitch,
                start: beat.toDouble(),
                duration: 1,
                velocity: 0.8,
              ),
          ],
          bars: bars,
        ),
      ).toJson();

  static TrackSlot slot(
    String clip, {
    LaunchQuantisation launch = LaunchQuantisation.bar,
    double offset = 0,
    int transpose = 0,
    bool loop = true,
  }) => TrackSlot(
    id: clip,
    clip: addr('clip.$clip'),
    launch: launch,
    offset: offset,
    transpose: transpose,
    loop: loop,
  );

  /// A track with a slot for each clip, called `a`, `b` and `c`.
  static Track track({
    String domain = 'main',
    List<MidiDevice> midi = const [],
    InstrumentDevice? instrument,
    List<TrackSlot>? slots,
    String color = 'voice1',
  }) => Track(
    color: color,
    domain: addr('domain.$domain'),
    midi: midi,
    instrument: instrument ?? InstrumentDevice.synth(const SineSynth()),
    slots: slots ?? [slot('a'), slot('b'), slot('c')],
  );

  void add(String name, Track track) =>
      registry.createEntity(addr('track.$name'), payload: track);

  void change(String name, Track track) =>
      registry.updateEntityPayload(addr('track.$name'), track);

  FakePatchClock clock([String domain = 'main']) =>
      patcher.clockNamed('domain.$domain')!;

  /// Moves the clock of [domain] to [beat], and lets a frame tick and a meter
  /// reading go by. It is a hair past it, so that rounding cannot make it just
  /// before what happens there.
  void go(double beat, {String domain = 'main'}) {
    clock(domain).beatPosition = beat + 1e-6;
    engine.tracks
      ..onFrame()
      ..updateMeters();
  }

  void launch(String track, String slot, {LaunchQuantisation? quantisation}) =>
      expect(
        players.launch([
          SlotLocation(addr('track.$track'), slot),
        ], quantisation: quantisation),
        isEmpty,
      );

  TrackPlayer player(String track) => players.at(addr('track.$track'))!;

  /// The transports that are connected to the synth of [track].
  Iterable<FakeMidiTransport> transportsOf(String track) {
    final instrument = engine.tracks.instruments.at(addr('track.$track'));
    final synth = (instrument! as SynthTrackInstrument).synth;
    return midi.transports.where((t) => t.connectedSynths.contains(synth));
  }

  /// The one transport of [track] that plays.
  FakeMidiTransport deck(String track) =>
      transportsOf(track).singleWhere((transport) => transport.isPlaying);

  /// The pitches in what [track] plays now.
  List<int> heard(String track) => [
    for (final transport in transportsOf(track))
      if (transport.isPlaying)
        for (final event in transport.events) event.pitch,
  ];

  /// The beats on which [track] is told to start something.
  List<double> starts(String track) => [
    for (final transport in transportsOf(track)) ?transport.pendingPlayAt,
  ];
}
