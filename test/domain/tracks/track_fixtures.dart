import 'package:phi/domain/fx/fx_definition.dart';
import 'package:phi/domain/fx/fx_kind.dart';
import 'package:phi/domain/midi/graph/runtime_variable_condition.dart';
import 'package:phi/domain/midi/graph/state_match_condition.dart';
import 'package:phi/domain/midi/spawn_axis.dart';
import 'package:phi/domain/midi/spawn_source.dart';
import 'package:phi/domain/midi/transforms/agent_spawn_transform.dart';
import 'package:phi/domain/midi/transforms/inversion_transform.dart';
import 'package:phi/domain/midi/transforms/transpose_transform.dart';
import 'package:phi/domain/project/entity_address.dart';
import 'package:phi/domain/synth/fm_synth.dart';
import 'package:phi/domain/tracks/devices/effect_device.dart';
import 'package:phi/domain/tracks/devices/instrument_device.dart';
import 'package:phi/domain/tracks/devices/midi_rack_chain.dart';
import 'package:phi/domain/tracks/devices/midi_rack_device.dart';
import 'package:phi/domain/tracks/devices/midi_transform_device.dart';
import 'package:phi/domain/tracks/launch_quantisation.dart';
import 'package:phi/domain/tracks/track.dart';
import 'package:phi/domain/tracks/track_send.dart';
import 'package:phi/domain/tracks/track_slot.dart';

EntityAddress addr(String dotted) => EntityAddress.parse(dotted);

MidiTransformDevice transposeDevice(int semitones, {String? name}) =>
    MidiTransformDevice(
      TransposeTransform(semitones: semitones, label: 'x'),
      name: name,
    );

/// Places an agent for each note, at its pitch.
MidiTransformDevice spawnDevice({String? name}) {
  final axis = SpawnAxis.of(SpawnSource.pitch, outMin: 0, outMax: 127);
  return MidiTransformDevice(
    AgentSpawnTransform(x: axis, y: axis, z: axis, label: 'x'),
    name: name,
  );
}

/// A rack in a rack: the outer chain waits for `state.bridge`, the inner one for
/// a variable.
MidiRackDevice nestedRack() => MidiRackDevice(
  chains: [
    MidiRackChain(devices: [transposeDevice(12, name: 'up')]),
    MidiRackChain(
      condition: StateMatchCondition(addr('state.bridge')),
      devices: [
        MidiRackDevice(
          name: 'inner',
          active: false,
          chains: [
            MidiRackChain(
              condition: const RuntimeVariableCondition(
                name: 'section',
                expected: 'b',
              ),
              devices: [
                MidiTransformDevice(
                  const InversionTransform(axis: 60, label: 'x'),
                ),
              ],
            ),
            MidiRackChain(),
          ],
        ),
      ],
    ),
  ],
);

/// A track that uses every field, and one of each kind of reference.
Track fullTrack() => Track(
  color: 'note-amber',
  domain: addr('domain.drum'),
  volume: 0.8,
  muted: true,
  soloed: true,
  sends: [TrackSend(to: addr('track.verb'), level: 0.4, preFader: true)],
  midi: [transposeDevice(3), nestedRack()],
  instrument: InstrumentDevice.synth(
    const FmSynth(bankAsset: 'assets/bells.syx', patchIndex: 4),
    name: 'keys',
  ),
  effects: [
    EffectDevice(
      const FxDefinition(kind: FxKind.lowpassDelay, params: {'impact': 0.5}),
      active: false,
    ),
    EffectDevice(
      FxDefinition(kind: FxKind.patcherInsert, patch: addr('patch.grain')),
    ),
  ],
  slots: [
    null,
    TrackSlot(
      id: 's4',
      clip: addr('clip.intro'),
      transpose: 7,
      offset: 1.5,
      loop: false,
      launch: LaunchQuantisation.beat,
    ),
    null,
    TrackSlot(id: 's2', clip: addr('clip.intro')),
    null,
  ],
);
