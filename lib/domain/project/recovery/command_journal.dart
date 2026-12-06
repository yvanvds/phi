import 'dart:convert';

import '../project_command.dart';
import '../store/journal_store.dart';

/// The command-level view of the append-only journal (design
/// `docs/design/project-registry.md` §7) — it turns [ProjectCommand]s into the
/// JSON lines a [JournalStore] persists, and back.
///
/// Every applied command is [record]ed as one fsynced line; a successful save
/// [truncate]s the whole journal. The `recovering` sentinel is threaded through
/// here too so the crash-loop guard (§7) reads and writes it through one object.
/// The write side (this class) is what the project-lifecycle layer will call on
/// each command and each save; the read/replay side is [CrashRecovery].
///
/// **One operation at a time, in call order (issue #616).** The project
/// controller records commands fire-and-forget, so a [record] can still be
/// writing when a save calls [truncate]. Every call therefore waits for the
/// ones before it: a truncate never deletes the journal while an append holds it
/// open (Windows refuses that delete), and a command recorded before the save
/// can never land after the truncate as a stale entry. A failed operation fails
/// its own future and does not block the ones queued after it.
class CommandJournal {
  /// Builds a journal over the persistence [store].
  CommandJournal(this._store);

  final JournalStore _store;

  /// The last queued operation; each new one runs after it settles.
  Future<void> _tail = Future<void>.value();

  /// Runs [operation] once every earlier call has settled.
  Future<T> _queue<T>(Future<T> Function() operation) {
    final result = _tail.then((_) => operation());
    _tail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  /// Appends [command] to the journal as one JSON line, flushed to disk before
  /// completing (§7). Records the command's *forward* form — the same
  /// `toJson` a menu or the undo stack would serialise. The line is encoded
  /// now, so a later change to the command cannot alter what is written.
  Future<void> record(ProjectCommand command) {
    final line = jsonEncode(command.toJson());
    return _queue(() => _store.append(line));
  }

  /// The journaled command maps in application order — the input to replay.
  Future<List<Map<String, Object?>>> entries() => _queue(
    () async => [
      for (final line in await _store.readLines())
        jsonDecode(line) as Map<String, Object?>,
    ],
  );

  /// Whether the journal holds any unsaved commands (a crash left work behind).
  Future<bool> hasEntries() => _queue(_store.hasJournal);

  /// Clears the journal after a successful save (§7), once every earlier
  /// [record] has finished writing.
  Future<void> truncate() => _queue(_store.truncate);

  /// Marks a recovery as underway (writes the sentinel, §7).
  Future<void> markRecovering() => _queue(_store.markRecovering);

  /// Whether a prior recovery is still marked in progress — the crash-loop
  /// signal (§7).
  Future<bool> isRecovering() => _queue(_store.isRecovering);

  /// Clears the recovery sentinel — a recovery finished cleanly (§7).
  Future<void> clearRecovering() => _queue(_store.clearRecovering);

  /// Completes once every operation queued so far has settled — how a caller
  /// that stops using this journal lets its pending writes finish first.
  Future<void> idle() => _tail;
}
