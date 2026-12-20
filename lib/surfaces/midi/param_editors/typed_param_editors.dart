import 'package:flutter/widgets.dart';

import '../../../domain/midi/midi_transform.dart';
import '../../../domain/midi/transforms/agent_spawn_transform.dart';
import '../../../domain/midi/transforms/conditional_muting_transform.dart';
import '../../../domain/midi/transforms/scale_conformance_transform.dart';
import '../../../domain/midi/transforms/spectral_mapping_transform.dart';
import '../../../domain/midi/transforms/splitting_transform.dart';
import '../../../domain/midi/transforms/velocity_to_parameter_transform.dart';
import '../../../domain/midi/transforms/voice_routing_transform.dart';
import 'agent_spawn_editor.dart';
import 'note_predicate_editor.dart';
import 'scale_tuning_editor.dart';
import 'spectral_map_editor.dart';
import 'split_voices_editor.dart';
import 'velocity_curve_editor.dart';
import 'voice_routing_editor.dart';

/// The dedicated editor of a [transform] whose behaviour lives in a table,
/// rule-list, or curve (issue #95), or `null` when it has none: the generic
/// scalar editor covers the rest.
///
/// [ScaleConformanceTransform] is here although its tonic is a scalar: its scale
/// needs a picker, and the editor shows both. The editor calls [onChanged] on
/// every valid edit.
Widget? buildTypedParamEditor(
  MidiTransform transform,
  ValueChanged<MidiTransform> onChanged,
) => switch (transform) {
  final SpectralMappingTransform map => SpectralMapEditor(
    transform: map,
    onChanged: onChanged,
  ),
  final VoiceRoutingTransform routing => VoiceRoutingEditor(
    transform: routing,
    onChanged: onChanged,
  ),
  final SplittingTransform split => SplitVoicesEditor(
    transform: split,
    onChanged: onChanged,
  ),
  final AgentSpawnTransform spawn => AgentSpawnEditor(
    transform: spawn,
    onChanged: onChanged,
  ),
  final ScaleConformanceTransform scale => ScaleTuningEditor(
    transform: scale,
    onChanged: onChanged,
  ),
  final VelocityToParameterTransform velocity => VelocityCurveEditor(
    transform: velocity,
    onChanged: onChanged,
  ),
  final ConditionalMutingTransform mute => NotePredicateEditor(
    transform: mute,
    onChanged: onChanged,
  ),
  _ => null,
};
