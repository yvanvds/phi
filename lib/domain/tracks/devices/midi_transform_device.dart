import '../../midi/custom_transform_registry.dart';
import '../../midi/midi_transform.dart';
import '../../midi/store/midi_transform_codec.dart';
import '../../midi/transforms/custom_transform.dart';
import '../../midi/transforms/unbound_custom_transform.dart';
import '../../project/json_equality.dart';
import 'device_names.dart';
import 'midi_device.dart';
import 'midi_device_kind.dart';

/// A MIDI effect wrapping one [MidiTransform].
///
/// The device's [name] and [active] win: the [transform] held here always has
/// them as its `label` and `active`.
class MidiTransformDevice extends MidiDevice {
  /// Wraps [transform], taking its `active` unless one is given. The name
  /// defaults to the kind's. Throws an [ArgumentError] for a transform tracks do
  /// not offer (route, split, domain subscription, a stub).
  factory MidiTransformDevice(
    MidiTransform transform, {
    String? name,
    bool? active,
  }) {
    final kind = kindOf(transform);
    if (kind == null) {
      throw ArgumentError.value(
        transform,
        'transform',
        'not a MIDI effect a track can hold',
      );
    }
    final deviceName = name ?? _defaultName(kind, transform);
    final deviceActive = active ?? transform.active;
    return MidiTransformDevice._(
      name: deviceName,
      active: deviceActive,
      kind: kind,
      transform: transform.copyWith(active: deviceActive, label: deviceName),
    );
  }

  MidiTransformDevice._({
    required super.name,
    required super.active,
    required this.kind,
    required this.transform,
  });

  /// Reads a device. A live-coded transform comes back unbound; see [resolve].
  factory MidiTransformDevice.fromJson(Map<String, Object?> json) {
    final kind = MidiDeviceKind.parse(json['kind']);
    return MidiTransformDevice(
      _codec.decode({
        ...?(json['params'] as Map?)?.cast<String, Object?>(),
        'type': kind.transformType,
      }),
      name: json['name'] as String? ?? '',
      active: json['active'] as bool? ?? true,
    );
  }

  static const MidiTransformCodec _codec = MidiTransformCodec();

  @override
  final MidiDeviceKind kind;

  /// The transform and its parameters.
  final MidiTransform transform;

  @override
  bool get worksOnSingleNotes => transform.worksOnSingleNotes;

  /// The kind [transform] would be on a track, or `null` if tracks do not offer
  /// it.
  static MidiDeviceKind? kindOf(MidiTransform transform) =>
      MidiDeviceKind.ofTransformType(_codec.encode(transform)['type']);

  /// The transform to run: the live definition from [customTransforms] for a
  /// live-coded one saved by name, else [transform] itself.
  MidiTransform resolve(CustomTransformRegistry? customTransforms) =>
      switch (transform) {
        final UnboundCustomTransform unbound => unbound.bind(customTransforms),
        final bound => bound,
      };

  /// This device with [transform] as its new behaviour: the parameter edit.
  MidiTransformDevice withTransform(MidiTransform transform) =>
      MidiTransformDevice(transform, name: name, active: active);

  static String _defaultName(MidiDeviceKind kind, MidiTransform transform) =>
      DeviceNames.unique(switch (transform) {
        final CustomTransform custom => custom.definition.name,
        final UnboundCustomTransform unbound => unbound.definitionName,
        _ => DeviceNames.fromKind(kind.name),
      }, const []);

  @override
  String get defaultName => _defaultName(kind, transform);

  @override
  MidiTransformDevice copyWith({String? name, bool? active}) =>
      MidiTransformDevice(
        transform,
        name: name ?? this.name,
        active: active ?? this.active,
      );

  @override
  Map<String, Object?> toJson() => {
    'name': name,
    'kind': kind.name,
    'active': active,
    'params': _codec.encode(transform)
      ..remove('type')
      ..remove('label')
      ..remove('active'),
  };

  /// Equal when saved the same. `MidiTransform` has no equality of its own.
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MidiTransformDevice &&
          other.name == name &&
          other.kind == kind &&
          JsonEquality.equals(other.toJson(), toJson());

  @override
  int get hashCode => JsonEquality.hash(toJson());

  @override
  String toString() => 'MidiTransformDevice(${toJson()})';
}
