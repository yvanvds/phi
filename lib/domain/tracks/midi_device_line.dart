import '../midi/agent_spawn.dart';
import '../midi/custom_transform_registry.dart';
import '../midi/graph/graph_eval_context.dart';
import '../midi/midi_note.dart';
import '../midi/transforms/agent_spawn_transform.dart';
import '../midi/transforms/custom_transform.dart';
import 'devices/midi_device.dart';
import 'devices/midi_rack_device.dart';
import 'devices/midi_transform_device.dart';

/// Runs notes through a track's MIDI effects, in order (design
/// `docs/design/tracks.md` §4). Devices that are switched off are skipped.
///
/// In a MIDI rack every chain whose condition holds gets the same notes, and
/// the outputs are joined in chain order. With no such chain the rack is
/// silent; a rack without chains passes the notes through.
class MidiDeviceLine {
  const MidiDeviceLine(this.devices, {this.customTransforms});

  final List<MidiDevice> devices;

  /// Where live-coded transforms are looked up. One that is not registered
  /// passes the notes through.
  final CustomTransformRegistry? customTransforms;

  /// The whole-clip path. [notes] is not changed, but may be what is returned.
  ///
  /// Each agent-spawn device adds an agent to [spawns] for every note that
  /// passes through it.
  List<MidiNote> run(
    List<MidiNote> notes, [
    GraphEvalContext context = const GraphEvalContext.empty(),
    List<AgentSpawn>? spawns,
  ]) => _run(devices, notes, context, live: false, spawns: spawns);

  /// The live-input path: one played [note] through the devices that work on
  /// single notes. The others are skipped, racks holding one included. A mute
  /// can leave no note, and a rack can make several.
  List<MidiNote> runLive(
    MidiNote note, [
    GraphEvalContext context = const GraphEvalContext.empty(),
  ]) => _run(devices, [note], context, live: true);

  /// What [run] depends on besides [devices] and the notes, as a list to
  /// compare: which rack chains are open under [context], and which version of
  /// each live-coded transform runs.
  List<Object> dependencies(GraphEvalContext context) {
    final found = <Object>[];
    _collect(devices, context, found);
    return found;
  }

  List<MidiNote> _run(
    List<MidiDevice> devices,
    List<MidiNote> input,
    GraphEvalContext context, {
    required bool live,
    List<AgentSpawn>? spawns,
  }) {
    var notes = input;
    for (final device in devices) {
      if (!device.active || (live && !device.worksOnSingleNotes)) continue;
      switch (device) {
        case MidiTransformDevice():
          final transform = device.resolve(customTransforms);
          if (transform is AgentSpawnTransform) {
            spawns?.addAll(transform.spawnsFor(notes));
          }
          notes = transform.apply(notes);
        case MidiRackDevice(:final chains) when chains.isNotEmpty:
          notes = [
            for (final chain in chains)
              if (chain.condition.isSatisfiedBy(context))
                ..._run(
                  chain.devices,
                  notes,
                  context,
                  live: live,
                  spawns: spawns,
                ),
          ];
      }
    }
    return notes;
  }

  void _collect(
    List<MidiDevice> devices,
    GraphEvalContext context,
    List<Object> found,
  ) {
    for (final device in devices) {
      if (!device.active) continue;
      switch (device) {
        case MidiTransformDevice():
          final transform = device.resolve(customTransforms);
          if (transform is CustomTransform) found.add(transform.definition);
          found.add(transform.revision);
        case MidiRackDevice(:final chains):
          for (final chain in chains) {
            final open = chain.condition.isSatisfiedBy(context);
            found.add(open);
            if (open) _collect(chain.devices, context, found);
          }
      }
    }
  }
}
