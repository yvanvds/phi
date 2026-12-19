import '../../fx/fx_definition.dart';
import '../../fx/fx_kind.dart';
import '../../midi/builtin_transform_catalog.dart';
import '../../midi/custom_transform_definition.dart';
import '../../midi/custom_transform_registry.dart';
import '../../midi/midi_transform_kind.dart';
import '../../midi/transforms/custom_transform.dart';
import '../../midi/transforms/unbound_custom_transform.dart';
import '../../synth/synth_definition.dart';
import 'device_choice.dart';
import 'device_names.dart';
import 'device_section.dart';
import 'effect_device.dart';
import 'instrument_device.dart';
import 'instrument_kind.dart';
import 'midi_rack_chain.dart';
import 'midi_rack_device.dart';
import 'midi_transform_device.dart';
import 'track_device.dart';

/// The devices a user can add to a track, per section, and what their kinds are
/// called (design `docs/design/tracks.md` §4).
abstract final class DeviceCatalog {
  /// What [section] offers, with the live-coded transforms in [customTransforms]
  /// among the MIDI effects.
  ///
  /// A patch is not among the effects: it needs a `patch.` to play.
  static List<DeviceChoice> forSection(
    DeviceSection section, {
    CustomTransformRegistry? customTransforms,
  }) => switch (section) {
    DeviceSection.midi => _midi(customTransforms),
    DeviceSection.instrument => [
      for (final kind in InstrumentKind.values)
        DeviceChoice(
          label: _instrumentLabel(kind),
          create: () => _instrument(kind),
        ),
    ],
    DeviceSection.effects => [
      for (final kind in FxKind.values)
        if (kind != FxKind.patcherInsert)
          DeviceChoice(
            label: _words(kind.name),
            create: () => EffectDevice(FxDefinition(kind: kind)),
          ),
    ],
  };

  /// What the kind of [device] is called. A live-coded transform goes by the
  /// name it was registered under.
  static String labelOf(TrackDevice device) => switch (device) {
    final InstrumentDevice instrument => _instrumentLabel(instrument.kind),
    EffectDevice(kind: FxKind.patcherInsert) => 'patch',
    final MidiTransformDevice midi => switch (midi.transform) {
      final CustomTransform custom => custom.definition.name,
      final UnboundCustomTransform unbound => unbound.definitionName,
      _ => _words(device.kindName),
    },
    _ => _words(device.kindName),
  };

  static List<DeviceChoice> _midi(
    CustomTransformRegistry? customTransforms,
  ) => [
    for (final family in MidiTransformKind.values) ...[
      for (final builtin in BuiltinTransformCatalog.forKind(family))
        // Route and split are not for tracks.
        if (MidiTransformDevice.kindOf(builtin.build()) case final kind?)
          DeviceChoice(
            label: _words(kind.name),
            group: family.tag,
            create: () => MidiTransformDevice(builtin.build()),
          ),
    ],
    DeviceChoice(
      label: 'rack',
      group: 'rack',
      create: () => MidiRackDevice(chains: [MidiRackChain()]),
    ),
    for (final definition
        in customTransforms?.definitions ?? const <CustomTransformDefinition>[])
      DeviceChoice(
        label: definition.name,
        group: 'live code',
        create: () => MidiTransformDevice(definition.instantiate()),
      ),
  ];

  static InstrumentDevice _instrument(InstrumentKind kind) =>
      switch (kind.synthKind) {
        null => InstrumentDevice.external(channel: 1),
        final synth => InstrumentDevice.synth(SynthDefinition.ofKind(synth)),
      };

  static String _instrumentLabel(InstrumentKind kind) => switch (kind) {
    InstrumentKind.va => 'VA',
    InstrumentKind.fm => 'FM',
    InstrumentKind.external => 'external MIDI',
    _ => kind.name,
  };

  /// `lowpassDelay` as `lowpass delay`.
  static String _words(String kindName) =>
      DeviceNames.fromKind(kindName).replaceAll('_', ' ');
}
