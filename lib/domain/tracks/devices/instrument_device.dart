import '../../project/entity_address.dart';
import '../../synth/synth_definition.dart';
import 'device_names.dart';
import 'device_section.dart';
import 'instrument_kind.dart';
import 'track_device.dart';

/// The instrument of a track: a built-in synth ([synth] is set) or external
/// MIDI ([channel] is set). Exactly one of the two is non-null.
class InstrumentDevice extends TrackDevice {
  const InstrumentDevice._({
    required super.name,
    required super.active,
    required this.synth,
    required this.channel,
  });

  /// A built-in synth playing [synth]. The name defaults to the kind's.
  factory InstrumentDevice.synth(
    SynthDefinition synth, {
    String? name,
    bool active = true,
  }) => InstrumentDevice._(
    name: name ?? InstrumentKind.ofSynth(synth.kind).name,
    active: active,
    synth: synth,
    channel: null,
  );

  /// Hardware on MIDI [channel]. Throws a [RangeError] outside 1–16.
  factory InstrumentDevice.external({
    required int channel,
    String? name,
    bool active = true,
  }) => InstrumentDevice._(
    name: name ?? InstrumentKind.external.name,
    active: active,
    synth: null,
    channel: RangeError.checkValueInInterval(channel, 1, 16, 'channel'),
  );

  /// Reads an instrument. Throws a [FormatException] on an unknown kind or a
  /// missing or impossible channel.
  factory InstrumentDevice.fromJson(Map<String, Object?> json) {
    final kind = InstrumentKind.parse(json['kind']);
    final name = json['name'] as String? ?? '';
    final active = json['active'] as bool? ?? true;
    final params =
        (json['params'] as Map?)?.cast<String, Object?>() ??
        const <String, Object?>{};
    if (kind != InstrumentKind.external) {
      return InstrumentDevice.synth(
        SynthDefinition.fromJson({...params, 'kind': kind.synthKind!.name}),
        name: name,
        active: active,
      );
    }
    final channel = (params['channel'] as num?)?.toInt();
    if (channel == null || channel < 1 || channel > 16) {
      throw FormatException(
        'An external instrument needs a channel 1-16, not "$channel".',
      );
    }
    return InstrumentDevice.external(
      channel: channel,
      name: name,
      active: active,
    );
  }

  /// The synth recipe, or `null` for an external instrument.
  final SynthDefinition? synth;

  /// The MIDI channel (1–16), or `null` for a built-in synth.
  final int? channel;

  InstrumentKind get kind => synth == null
      ? InstrumentKind.external
      : InstrumentKind.ofSynth(synth!.kind);

  /// Whether this is hardware on the MIDI output.
  bool get isExternal => synth == null;

  /// This device playing [synth] instead: the parameter edit.
  InstrumentDevice withSynth(SynthDefinition synth) =>
      InstrumentDevice.synth(synth, name: name, active: active);

  /// This device on MIDI [channel] instead.
  InstrumentDevice withChannel(int channel) =>
      InstrumentDevice.external(channel: channel, name: name, active: active);

  @override
  DeviceSection get section => DeviceSection.instrument;

  @override
  String get kindName => kind.name;

  @override
  String get defaultName => DeviceNames.fromKind(kind.name);

  @override
  InstrumentDevice copyWith({String? name, bool? active}) => InstrumentDevice._(
    name: name ?? this.name,
    active: active ?? this.active,
    synth: synth,
    channel: channel,
  );

  @override
  InstrumentDevice withNamesApartFrom(Iterable<String> taken) =>
      super.withNamesApartFrom(taken) as InstrumentDevice;

  @override
  InstrumentDevice withReferenceUpdated(EntityAddress from, EntityAddress to) =>
      this;

  @override
  Map<String, Object?> toJson() => {
    'name': name,
    'kind': kind.name,
    'active': active,
    'params': synth == null
        ? {'channel': channel}
        : (synth!.toJson()..remove('kind')),
  };

  @override
  bool operator ==(Object other) =>
      other is InstrumentDevice &&
      other.name == name &&
      other.active == active &&
      other.synth == synth &&
      other.channel == channel;

  @override
  int get hashCode => Object.hash(name, active, synth, channel);

  @override
  String toString() => 'InstrumentDevice(${toJson()})';
}
