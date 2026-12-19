import '../project/entity_address.dart';
import '../project/registry_kinds.dart';
import '../synth/sine_synth.dart';
import 'devices/instrument_device.dart';
import 'track.dart';
import 'track_slot.dart';

/// The address of the track a new project starts with.
final EntityAddress leadTrackAddress = EntityAddress(
  kind: RegistryKinds.track,
  segments: const ['lead'],
);

/// The seeded track: a sine instrument on `domain.main`, with [clip] in its
/// first slot.
Track leadTrack({required EntityAddress clip}) => Track(
  instrument: InstrumentDevice.synth(const SineSynth()),
  slots: [TrackSlot(id: 's1', clip: clip)],
);
