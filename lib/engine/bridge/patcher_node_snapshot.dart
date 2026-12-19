import '../../domain/patcher/patch_port_kind.dart';

/// Topology of a freshly-created patcher object as the gateway reports it.
///
/// `inputKinds.length == inputs`, `outputKinds.length == outputs`. Used by
/// [PatcherController] to build the [PatchPort] lists for a [PatchNode].
class PatcherNodeSnapshot {
  const PatcherNodeSnapshot({
    required this.inputs,
    required this.outputs,
    required this.inputKinds,
    required this.outputKinds,
  });

  final int inputs;
  final int outputs;

  /// [PatchPortKind.audio] for an inlet that takes a signal, else
  /// [PatchPortKind.control]. Never [PatchPortKind.link]: the inlet a link goes
  /// into is an audio one, and the catalogue says it takes links too.
  final List<PatchPortKind> inputKinds;

  final List<PatchPortKind> outputKinds;
}
