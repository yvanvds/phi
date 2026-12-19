import '../../fx/fx_definition.dart';
import '../../fx/fx_kind.dart';
import '../../project/entity_address.dart';
import 'device_names.dart';
import 'device_section.dart';
import 'track_device.dart';

/// An audio effect on a track, group or return: one insert in the chain before
/// the fader. [fx] holds its kind, parameters and, for a patch, its `patch.`.
class EffectDevice extends TrackDevice {
  /// Wraps [fx]. The name defaults to the kind's.
  EffectDevice(this.fx, {String? name, super.active})
    : super(name: name ?? _defaultName(fx.kind));

  /// Reads an effect. Throws a [FormatException] on an unknown kind or a
  /// malformed patch address.
  factory EffectDevice.fromJson(Map<String, Object?> json) {
    final patch = json['patch'] as String?;
    // FxDefinition reads a malformed address as no patch at all.
    if (patch != null) EntityAddress.parse(patch);
    return EffectDevice(
      FxDefinition.fromJson(json),
      name: json['name'] as String? ?? '',
      active: json['active'] as bool? ?? true,
    );
  }

  final FxDefinition fx;

  FxKind get kind => fx.kind;

  /// This device with [fx] as its new settings: the parameter edit.
  EffectDevice withFx(FxDefinition fx) =>
      EffectDevice(fx, name: name, active: active);

  /// Short names for live code (`filter.cutoff`), else the kind's own.
  static String _defaultName(FxKind kind) => switch (kind) {
    FxKind.lowpass || FxKind.highpass || FxKind.bandpass => 'filter',
    FxKind.basicDelay || FxKind.lowpassDelay || FxKind.highpassDelay => 'delay',
    FxKind.patcherInsert => 'patch',
    _ => DeviceNames.fromKind(kind.name),
  };

  @override
  DeviceSection get section => DeviceSection.effects;

  @override
  String get kindName => kind.name;

  @override
  String get defaultName => _defaultName(kind);

  @override
  EffectDevice copyWith({String? name, bool? active}) =>
      EffectDevice(fx, name: name ?? this.name, active: active ?? this.active);

  @override
  EffectDevice withNamesApartFrom(Iterable<String> taken) =>
      super.withNamesApartFrom(taken) as EffectDevice;

  @override
  Set<EntityAddress> get references => fx.references;

  @override
  EffectDevice withReferenceUpdated(EntityAddress from, EntityAddress to) =>
      withFx(fx.withReferenceUpdated(from, to));

  @override
  Map<String, Object?> toJson() => {
    'name': name,
    'active': active,
    ...fx.toJson(),
  };

  @override
  bool operator ==(Object other) =>
      other is EffectDevice &&
      other.name == name &&
      other.active == active &&
      other.fx == fx;

  @override
  int get hashCode => Object.hash(name, active, fx);

  @override
  String toString() => 'EffectDevice(${toJson()})';
}
