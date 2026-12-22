import '../project/entity_address.dart';
import '../project/project_registry.dart';
import '../project/undo_scope.dart';
import 'edit/clip_edit_command.dart';
import 'edit/edit_clip_command.dart';
import 'midi_clip.dart';
import 'note_editor.dart';
import 'store/clip_document.dart';

/// Edits a `clip.` entity in the project. Whatever else shows or plays that clip
/// follows, since every edit is a registry command in the [UndoScope] it is given.
///
/// Its [clip] is a copy. Call [refresh] when the project changes, to take over
/// what others did to the entity.
class RegistryClipEditor extends NoteEditor {
  /// The clip must be at [address] in the registry.
  RegistryClipEditor(
    this._registry,
    this.address,
    this._scope, {
    super.gridDivision,
    super.autoExtend,
    super.clipboard,
  }) : clip = _read(_registry, address)! {
    _payload = _registry.entityAt(address)?.payload;
    _scope.addListener(_onScopeChanged);
  }

  final ProjectRegistry _registry;
  final UndoScope _scope;

  @override
  final EntityAddress address;

  @override
  final MidiClip clip;

  /// The stored payload that [clip] is a copy of.
  Object? _payload;

  static MidiClip? _read(ProjectRegistry registry, EntityAddress address) =>
      ClipDocument.sourceOf(registry.entityAt(address)?.payload);

  /// Whether there is a clip at [address] in [registry] to edit.
  static bool canEdit(ProjectRegistry registry, EntityAddress address) =>
      _read(registry, address) != null;

  bool isIn(ProjectRegistry registry) => identical(registry, _registry);

  /// Takes over the clip as it is in the project now.
  void refresh() {
    final payload = _registry.entityAt(address)?.payload;
    if (identical(payload, _payload)) return;
    final stored = ClipDocument.sourceOf(payload);
    if (stored == null) return;
    _payload = payload;
    // After an edit made here, the copy is already up to date.
    if (stored.hasSameContentAs(clip)) return;
    clip.replaceWith(stored);
    notesChanged(const {});
  }

  @override
  void run(ClipEditCommand command) {
    final payload = _registry.entityAt(address)?.payload;
    if (payload == null) return;
    command.apply();
    _scope.run(
      EditClipCommand(
        _registry,
        address,
        ClipDocument.withSource(payload, clip),
        label: command.label,
        affectedIndices: command.affectedIndices,
      ),
    );
    _payload = _registry.entityAt(address)?.payload;
  }

  /// Selects what a command touched, also on a redo. After an undo nothing is
  /// selected.
  void _onScopeChanged() {
    final command = _scope.lastCommand;
    if (command is! EditClipCommand || command.address != address) return;
    notesChanged(
      _scope.lastEvent == UndoEvent.applied
          ? command.affectedIndices
          : const {},
    );
  }

  /// Stops following undo and redo. Unlike after [dispose], a field that still
  /// holds a value can commit it: it does so when it loses the focus, which can be
  /// just after another clip was selected.
  void close() => _scope.removeListener(_onScopeChanged);

  @override
  void dispose() {
    close();
    super.dispose();
  }
}
