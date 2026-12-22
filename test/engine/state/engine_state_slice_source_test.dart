import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/project/entity_address.dart';
import 'package:phi/domain/project/project_registry.dart';
import 'package:phi/domain/runtime/runtime_variable_registry.dart';
import 'package:phi/domain/state_machine/slices/clip_slice_entry.dart';
import 'package:phi/domain/state_machine/slices/mix_slice_entry.dart';
import 'package:phi/domain/state_machine/slices/slot_slice_entry.dart';
import 'package:phi/domain/state_machine/slices/tempo_slice_entry.dart';
import 'package:phi/domain/time_domains/time_domain.dart';
import 'package:phi/domain/tracks/return_track.dart';
import 'package:phi/domain/tracks/track.dart';
import 'package:phi/domain/tracks/track_group.dart';
import 'package:phi/domain/tracks/track_slot.dart';
import 'package:phi/engine/state/engine_state_slice_source.dart';
import 'package:phi/engine/state/mix_tree_node.dart';
import 'package:phi/engine/state/mixer_channel.dart';
import 'package:phi/engine/state/tracks/track_strip.dart';

/// The production capture-from-live source (issue #242): each category reads
/// its owning controller's current state — playing clips through the MIDI
/// manager's entries, buses off the materialised mix tree, values off the
/// runtime-variable registry, tempos off the bound registry's `domain.`
/// entities.
void main() {
  EntityAddress addr(String dotted) => EntityAddress.parse(dotted);

  late List<ClipSliceEntry> playing;
  late List<TrackStrip> strips;
  late Map<EntityAddress, TrackSlot> playingSlots;
  late List<MixTreeNode> tree;
  late RuntimeVariableRegistry variables;
  late ProjectRegistry registry;
  late EngineStateSliceSource source;

  setUp(() {
    playing = [];
    strips = [];
    playingSlots = {};
    tree = [];
    variables = RuntimeVariableRegistry();
    registry = ProjectRegistry();
    source = EngineStateSliceSource(
      playingClips: () => playing,
      trackStrips: () => strips,
      playingSlot: (track) => playingSlots[track],
      mixNodes: () => tree,
      variables: () => variables,
      registry: () => registry,
    );
  });

  tearDown(() {
    variables.dispose();
    registry.dispose();
  });

  test('clips read the playing entries at call time', () {
    expect(source.captureClips(), isEmpty);
    playing = [ClipSliceEntry(clip: addr('clip.drums'), loop: false)];
    expect(source.captureClips(), playing);
  });

  test('mix walks strips and group buses with their live volume/mute', () {
    final pads = MixerChannel.user(id: 1, name: 'pads', voice: 2)
      ..applyVolume(0.4)
      ..applyMuted(true);
    final lead = MixerChannel.user(id: 2, name: 'lead', voice: 3)
      ..applyVolume(0.9);
    final bus = MixerChannel.user(id: 3, name: 'synths', voice: 1)
      ..applyVolume(0.7);
    tree = [
      MixTreeNode(
        channel: bus,
        address: addr('mix.synths'),
        isGroup: true,
        children: [
          MixTreeNode(
            channel: pads,
            address: addr('mix.synths.pads'),
            isGroup: false,
          ),
        ],
      ),
      MixTreeNode(channel: lead, address: addr('mix.lead'), isGroup: false),
    ];

    expect(source.captureMix(), [
      MixSliceEntry(bus: addr('mix.synths'), volume: 0.7),
      MixSliceEntry(bus: addr('mix.synths.pads'), volume: 0.4, muted: true),
      MixSliceEntry(bus: addr('mix.lead'), volume: 0.9),
    ]);
  });

  group('tracks', () {
    final drums = addr('track.drums');
    final kick = addr('track.drums.kick');
    final bass = addr('track.bass');
    final verb = addr('track.verb');

    final slots = [TrackSlot(id: 's1', clip: addr('clip.a'))];

    setUp(() {
      strips = [
        TrackStrip(drums, TrackGroup(volume: 0.9)),
        TrackStrip(kick, Track(slots: slots, muted: true)),
        TrackStrip(bass, Track(slots: slots)),
        TrackStrip(addr('track.bus'), Track(slots: const [null])),
        TrackStrip(verb, ReturnTrack(volume: 0.3)),
      ];
    });

    test('slots list every track that has clips, stopped ones too', () {
      playingSlots = {kick: slots.single};
      expect(source.captureSlots(), [
        SlotSliceEntry(track: kick, slotId: 's1'),
        SlotSliceEntry.stopped(bass),
      ]);
    });

    test('slots leave out a track that plays a clip in no slot', () {
      playingSlots = {kick: TrackSlot(id: 'code1', clip: addr('clip.a'))};
      expect(source.captureSlots(), [SlotSliceEntry.stopped(bass)]);
    });

    test('mix lists every strip as it sounds now', () {
      strips[2]
        ..applyVolume(0.5)
        ..applyMuted(true);
      expect(source.captureMix(), [
        MixSliceEntry(bus: drums, volume: 0.9),
        MixSliceEntry(bus: kick, volume: 1, muted: true),
        MixSliceEntry(bus: bass, volume: 0.5, muted: true),
        MixSliceEntry(bus: addr('track.bus'), volume: 1),
        MixSliceEntry(bus: verb, volume: 0.3),
      ]);
    });
  });

  test('variables snapshot the registry current values', () {
    expect(source.captureVariables(), isEmpty);
    variables.define(name: 'section', values: ['a', 'b'], current: 'b');
    variables.define(name: 'mode', values: ['lead']);
    expect(source.captureVariables(), {'section': 'b', 'mode': 'lead'});

    // Capture reads the value at call time, not at wiring time.
    variables.setValue('section', 'a');
    expect(source.captureVariables()['section'], 'a');
  });

  test('tempos read the top-level domain. entities with typed payloads', () {
    registry.createEntity(
      addr('domain.drum'),
      payload: const TimeDomain(name: 'drum', tempo: 124),
    );
    registry.createEntity(
      addr('domain.pad'),
      payload: const TimeDomain(name: 'pad', tempo: 96),
    );
    // A payload the codec has not typed is skipped — the same tolerance the
    // engine's session-domain materialisation applies.
    registry.createEntity(
      addr('domain.raw'),
      payload: const {'name': 'raw', 'tempo': 80},
    );

    expect(source.captureTempos(), [
      TempoSliceEntry(domain: addr('domain.drum'), bpm: 124),
      TempoSliceEntry(domain: addr('domain.pad'), bpm: 96),
    ]);
  });
}
