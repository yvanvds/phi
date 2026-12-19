import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/project/commands/create_entity_command.dart';
import 'package:phi/domain/project/commands/create_group_command.dart';
import 'package:phi/domain/project/commands/move_entity_command.dart';
import 'package:phi/domain/project/commands/reorder_child_command.dart';
import 'package:phi/domain/project/entity_address.dart';
import 'package:phi/domain/project/project_registry.dart';
import 'package:phi/domain/project/recovery/command_journal.dart';
import 'package:phi/domain/project/recovery/crash_recovery.dart';
import 'package:phi/domain/project/recovery/recovery_offer.dart';
import 'package:phi/domain/project/store/project_manifest.dart';
import 'package:phi/domain/project/store/project_snapshot.dart';
import 'package:phi/domain/shell_layout/drop_edge.dart';
import 'package:phi/domain/shell_layout/shell_layout.dart';

import '../test_doubles/fake_journal_store.dart';
import '../test_doubles/fake_project_store.dart';

EntityAddress addr(String dotted) => EntityAddress.parse(dotted);

void main() {
  late FakeProjectStore store;
  late FakeJournalStore journalStore;
  late CommandJournal journal;
  late CrashRecovery recovery;

  setUp(() {
    store = FakeProjectStore();
    journalStore = FakeJournalStore();
    journal = CommandJournal(journalStore);
    recovery = CrashRecovery(store: store, journal: journal);
  });

  // A saved project with `clip.a`, then two further edits journaled but never
  // saved — the state a crash-mid-edit leaves behind.
  Future<void> seedCrashMidEdit() async {
    final saved = ProjectRegistry();
    saved.createEntity(addr('clip.a'));
    await store.save(
      ProjectSnapshot(
        manifest: const ProjectManifest(name: 'set'),
        registry: saved,
      ),
    );
    // These two are applied live and journaled, but the save above predates them.
    await journal.record(CreateEntityCommand(saved, addr('clip.b')));
    await journal.record(CreateGroupCommand(saved, addr('clip.drums')));
  }

  test('detect returns null when the journal is clean', () async {
    final saved = ProjectRegistry()..createEntity(addr('clip.a'));
    await store.save(
      ProjectSnapshot(
        manifest: const ProjectManifest(name: 'set'),
        registry: saved,
      ),
    );
    expect(await recovery.detect(), isNull);
  });

  test('detect reports the unsaved command count', () async {
    await seedCrashMidEdit();
    expect(
      await recovery.detect(),
      const RecoveryOffer(entryCount: 2, crashLoop: false),
    );
  });

  test('detect flags a crash-loop when the sentinel is present', () async {
    await seedCrashMidEdit();
    await journalStore.markRecovering();
    expect(
      await recovery.detect(),
      const RecoveryOffer(entryCount: 2, crashLoop: true),
    );
  });

  test('replayAll rebuilds the exact pre-crash state', () async {
    await seedCrashMidEdit();
    final snapshot = await recovery.recover(RecoveryChoice.replayAll);

    expect(snapshot.registry.entityAt(addr('clip.a')), isNotNull);
    expect(snapshot.registry.entityAt(addr('clip.b')), isNotNull);
    expect(snapshot.registry.groupAt(addr('clip.drums')), isNotNull);
  });

  test('journaled top-level positions land where they were (#703)', () async {
    final live = ProjectRegistry();
    addTearDown(live.dispose);
    for (final name in ['m', 'z.inner', 'a', 'k']) {
      live.createEntity(addr('track.$name'));
    }
    await store.save(
      ProjectSnapshot(
        manifest: const ProjectManifest(name: 'set'),
        registry: live,
      ),
    );
    for (final command in [
      ReorderChildCommand(
        live,
        kind: 'track',
        group: null,
        childName: 'k',
        fromIndex: 3,
        toIndex: 1,
      ),
      CreateEntityCommand(live, addr('track.b'), index: 2),
      MoveEntityCommand(live, addr('track.a'), addr('track.q'), index: 0),
    ]) {
      command.apply();
      await journal.record(command);
    }

    final snapshot = await recovery.recover(RecoveryChoice.replayAll);
    addTearDown(snapshot.registry.dispose);
    List<String> names(ProjectRegistry registry) => [
      for (final node in registry.childrenOfKind('track')) node.name,
    ];
    expect(names(live), ['q', 'm', 'k', 'b', 'z']);
    expect(names(snapshot.registry), names(live));
  });

  test('a saved empty group is there for the journal (#704)', () async {
    final live = ProjectRegistry();
    addTearDown(live.dispose);
    live
      ..createGroup(addr('clip.empty'))
      ..createEntity(addr('clip.b'))
      ..createEntity(addr('clip.a'));
    await store.save(
      ProjectSnapshot(
        manifest: const ProjectManifest(name: 'set'),
        registry: live,
      ),
    );
    for (final command in [
      ReorderChildCommand(
        live,
        kind: 'clip',
        group: null,
        childName: 'a',
        fromIndex: 2,
        toIndex: 1,
      ),
      MoveEntityCommand(live, addr('clip.empty'), addr('clip.drums')),
    ]) {
      command.apply();
      await journal.record(command);
    }

    final snapshot = await recovery.recover(RecoveryChoice.replayAll);
    addTearDown(snapshot.registry.dispose);
    List<String> names(ProjectRegistry registry) => [
      for (final node in registry.childrenOfKind('clip')) node.name,
    ];
    expect(names(live), unorderedEquals(['drums', 'a', 'b']));
    expect(names(snapshot.registry), names(live));
    expect(snapshot.registry.groupAt(addr('clip.drums')), isNotNull);
  });

  test('replayAll marks the recovering sentinel for the duration', () async {
    await seedCrashMidEdit();
    await recovery.recover(RecoveryChoice.replayAll);
    // Still set until the recovered state is saved and resolve() runs.
    expect(await journal.isRecovering(), isTrue);
  });

  test('replayToPrevious walks back over the last edit', () async {
    await seedCrashMidEdit();
    final snapshot = await recovery.recover(RecoveryChoice.replayToPrevious);

    expect(snapshot.registry.entityAt(addr('clip.b')), isNotNull);
    // The last journaled command (create clip.drums) is skipped.
    expect(snapshot.registry.groupAt(addr('clip.drums')), isNull);
  });

  test('skipJournal opens the clean save untouched, no sentinel', () async {
    await seedCrashMidEdit();
    final snapshot = await recovery.recover(RecoveryChoice.skipJournal);

    expect(snapshot.registry.entityAt(addr('clip.a')), isNotNull);
    expect(snapshot.registry.entityAt(addr('clip.b')), isNull);
    expect(await journal.isRecovering(), isFalse);
  });

  test('journal replay leaves the manifest layout untouched', () async {
    // The last clean save carries a two-pane arrangement in its manifest …
    final arranged = ShellLayout.seed().split('p1', 'midi', DropEdge.right);
    final saved = ProjectRegistry()..createEntity(addr('clip.a'));
    await store.save(
      ProjectSnapshot(
        manifest: ProjectManifest(name: 'set', layout: arranged),
        registry: saved,
      ),
    );
    // … while the journal holds only entity edits (layout is journal-free).
    await journal.record(CreateEntityCommand(saved, addr('clip.b')));

    final snapshot = await recovery.recover(RecoveryChoice.replayAll);

    // Replay rebuilt the journaled entity …
    expect(snapshot.registry.entityAt(addr('clip.b')), isNotNull);
    // … but the layout is exactly the last clean save's — replay never touches
    // it (design §3: recovery replay ignores the workspace arrangement).
    expect(snapshot.manifest.layout, arranged);
    expect(snapshot.manifest.layout.paneCount, 2);
  });

  test('resolve truncates the journal and clears the sentinel', () async {
    await seedCrashMidEdit();
    await recovery.recover(RecoveryChoice.replayAll);
    await recovery.resolve();

    expect(await journal.hasEntries(), isFalse);
    expect(await journal.isRecovering(), isFalse);
    // Nothing left to recover on the next launch.
    expect(await recovery.detect(), isNull);
  });
}
