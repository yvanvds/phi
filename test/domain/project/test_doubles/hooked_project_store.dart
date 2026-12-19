import 'package:phi/domain/project/entity_address.dart';
import 'package:phi/domain/project/store/project_snapshot.dart';
import 'package:phi/domain/project/store/project_store.dart';

/// A [ProjectStore] over another one that first runs [onSave] on every [save]
/// and waits for it: a test acts there at the moment a save is under way, or
/// throws to make it fail.
class HookedProjectStore implements ProjectStore {
  HookedProjectStore(this._inner, {required this.onSave});

  final ProjectStore _inner;
  final Future<void> Function() onSave;

  @override
  Future<bool> exists() => _inner.exists();

  @override
  Future<void> save(
    ProjectSnapshot snapshot, {
    Set<EntityAddress>? dirty,
  }) async {
    await onSave();
    await _inner.save(snapshot, dirty: dirty);
  }

  @override
  Future<ProjectSnapshot> load() => _inner.load();

  @override
  Future<void> copyReservedFolders(String sourceDirectory) =>
      _inner.copyReservedFolders(sourceDirectory);
}
