import 'fake_journal_store.dart';

/// A [FakeJournalStore] that behaves like the journal on Windows (issue #616):
/// an [append] holds the file open for [appendTime] before its line lands, and
/// a [truncate] while any append holds it throws — as Windows refuses to delete
/// a file another handle has open (errno 32).
class WindowsLikeJournalStore extends FakeJournalStore {
  WindowsLikeJournalStore({this.appendTime = const Duration(milliseconds: 5)});

  /// How long each append keeps the journal open.
  final Duration appendTime;

  /// Appends still holding the journal open.
  int openAppends = 0;

  /// Set to fail the next [append] once (it still releases the file).
  bool failNextAppend = false;

  @override
  Future<void> append(String line) async {
    openAppends++;
    try {
      await Future<void>.delayed(appendTime);
      if (failNextAppend) {
        failNextAppend = false;
        throw StateError('append failed');
      }
      await super.append(line);
    } finally {
      openAppends--;
    }
  }

  @override
  Future<void> truncate() async {
    if (openAppends > 0) {
      throw StateError('journal in use: $openAppends append(s) hold it open');
    }
    await super.truncate();
  }
}
