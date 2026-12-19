import '../custom_transform_registry.dart';
import '../midi_transform.dart';
import 'custom_transform.dart';
import 'stub_transform.dart';

/// A saved live-coded transform whose definition is not registered (yet).
///
/// A reloaded project knows a [CustomTransform] only by name until the
/// performer runs the script that defines it. Until then this passthrough keeps
/// its place. It remembers the [definitionName], so saving the project again
/// keeps the transform instead of turning it into a nameless stub, and [bind]
/// finds the real one once it exists.
class UnboundCustomTransform extends StubTransform {
  const UnboundCustomTransform({
    required this.definitionName,
    required super.kind,
    required super.label,
    super.active,
  });

  /// The name the transform is registered under in a [CustomTransformRegistry].
  final String definitionName;

  /// The live transform when [registry] knows [definitionName], else this one.
  MidiTransform bind(CustomTransformRegistry? registry) {
    final definition = registry?[definitionName];
    if (definition == null) return this;
    return CustomTransform(
      definition: definition,
      active: active,
      label: label,
    );
  }

  @override
  UnboundCustomTransform copyWith({bool? active, String? label}) =>
      UnboundCustomTransform(
        definitionName: definitionName,
        kind: kind,
        label: label ?? this.label,
        active: active ?? this.active,
      );
}
