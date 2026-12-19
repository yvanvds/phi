import '../entity_address.dart';
import '../project_command.dart';

/// Several registry commands as **one** undo step and one journal line, for a
/// gesture that changes more than one entity (copying a slot creates a clip and
/// edits a track, `docs/design/tracks.md` §5).
///
/// [apply] runs the [parts] in order, [revert] undoes them in reverse. When a
/// part throws, the ones before it are reverted, so a batch is applied
/// completely or not at all.
class BatchCommand implements ProjectCommand {
  BatchCommand(this.label, Iterable<ProjectCommand> parts)
    : parts = List.unmodifiable(parts);

  @override
  final String label;

  final List<ProjectCommand> parts;

  @override
  Set<EntityAddress> get entitiesTouched => {
    for (final part in parts) ...part.entitiesTouched,
  };

  @override
  void apply() {
    var applied = 0;
    try {
      for (final part in parts) {
        part.apply();
        applied++;
      }
    } catch (_) {
      _revertFirst(applied);
      rethrow;
    }
  }

  @override
  void revert() => _revertFirst(parts.length);

  void _revertFirst(int count) {
    for (final part in parts.take(count).toList().reversed) {
      part.revert();
    }
  }

  @override
  Map<String, Object?> toJson() => {
    'type': 'batch',
    'label': label,
    'parts': [for (final part in parts) part.toJson()],
  };
}
