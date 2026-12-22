import '../../project/commands/update_entity_payload_command.dart';

/// Stores a clip whose notes or length were edited, as the new payload of its
/// `clip.` entity. In the journal it is an ordinary payload update.
class EditClipCommand extends UpdateEntityPayloadCommand {
  EditClipCommand(
    super.registry,
    super.address,
    super.payload, {
    required this.label,
    required this.affectedIndices,
  });

  @override
  final String label;

  /// The notes to select after this is applied: those that were edited.
  final Set<int> affectedIndices;
}
