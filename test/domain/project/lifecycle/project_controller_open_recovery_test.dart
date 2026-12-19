import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/project/app_settings/app_settings_controller.dart';
import 'package:phi/domain/project/commands/create_entity_command.dart';
import 'package:phi/domain/project/entity_address.dart';
import 'package:phi/domain/project/lifecycle/project_controller.dart';
import 'package:phi/domain/project/project_registry.dart';
import 'package:phi/domain/project/recovery/recovery_offer.dart';
import 'package:phi/domain/project/store/group_metadata.dart';
import 'package:phi/domain/project/store/project_manifest.dart';
import 'package:phi/domain/project/store/project_snapshot.dart';
import 'package:phi/domain/session/session_state.dart';

import '../test_doubles/fake_app_settings_store.dart';
import '../test_doubles/fake_journal_store.dart';
import '../test_doubles/fake_project_store.dart';
import '../test_doubles/hooked_project_store.dart';

/// Opening a project with a recovery while another one is open (issue #676).
/// The engine follows `location` for the files patches write and swaps the
/// patches on the notification, so the two have to come in one turn: the
/// recovered state is saved while the old project is still the open one.
void main() {
  const oldDir = '/projects/old.phi';
  const newDir = '/projects/new.phi';
  final demo = EntityAddress.parse('clip.demo');
  final recovered = EntityAddress.parse('clip.recovered');

  late SessionState session;
  late AppSettingsController settings;
  late ProjectController controller;
  late Map<String, FakeProjectStore> stores;
  late Map<String, FakeJournalStore> journals;

  /// Runs at the start of every save into [newDir].
  late Future<void> Function() onNewSave;

  setUp(() async {
    stores = {oldDir: FakeProjectStore(), newDir: FakeProjectStore()};
    journals = {oldDir: FakeJournalStore(), newDir: FakeJournalStore()};
    onNewSave = () async {};
    session = SessionState();
    settings = AppSettingsController(FakeAppSettingsStore());
    controller = ProjectController(
      session: session,
      settings: settings,
      storeFactory: (d) => HookedProjectStore(
        stores[d]!,
        onSave: () async {
          if (d == newDir) await onNewSave();
        },
      ),
      journalStoreFactory: (d) => journals[d]!,
    );
    addTearDown(() {
      controller.dispose();
      settings.dispose();
      session.dispose();
    });

    // The project to open: a clean save plus one unsaved command.
    final registry = ProjectRegistry()..createEntity(demo);
    await stores[newDir]!.save(
      ProjectSnapshot(
        manifest: const ProjectManifest(name: 'new', tempo: 90),
        registry: registry,
      ),
    );
    registry.dispose();
    await journals[newDir]!.append(
      jsonEncode(const {'type': 'create_entity', 'address': 'clip.recovered'}),
    );

    await controller.saveAs(oldDir);
  });

  Future<void> openNew([RecoveryChoice choice = RecoveryChoice.replayAll]) =>
      controller.open(newDir, prompt: (_) async => choice);

  test('the old project stays open until the recovered state is saved and '
      'its journal cleared', () async {
    final oldRegistry = controller.registry;
    var saves = 0;
    onNewSave = () async {
      saves++;
      expect(controller.location.value, oldDir);
      expect(controller.registry, same(oldRegistry));
      expect(controller.name.value, 'old');
      expect(session.tempo.value, 120);
      expect(journals[newDir]!.lines, isNotEmpty, reason: 'not saved yet');
    };
    controller.location.addListener(() {
      expect(stores[newDir]!.files, contains('clip/recovered.json'));
      expect(journals[newDir]!.lines, isEmpty);
    });

    await openNew();

    expect(saves, 1);
    expect(controller.location.value, newDir);
    expect(controller.registry.entityAt(recovered), isNotNull);
    expect(controller.name.value, 'new');
    expect(session.tempo.value, 90);
    expect(controller.isDirty.value, isFalse);
  });

  test('the folder moves and the listeners hear of the new registry in one '
      'turn', () async {
    final oldRegistry = controller.registry;
    var turnOver = false;
    var notified = false;
    controller.location.addListener(() {
      Future.microtask(() => turnOver = true);
    });
    controller.addListener(() {
      if (notified || identical(controller.registry, oldRegistry)) return;
      notified = true;
      expect(turnOver, isFalse);
    });

    await openNew();

    expect(notified, isTrue);
  });

  test('the save holds what the loaded project had, not the old one', () async {
    final registry = ProjectRegistry()
      ..createEntity(EntityAddress.parse('clip.set.b'))
      ..createEntity(EntityAddress.parse('clip.set.a'));
    final set = EntityAddress.parse('clip.set');
    await stores[newDir]!.save(
      ProjectSnapshot(
        manifest: const ProjectManifest(name: 'new', tempo: 90),
        registry: registry,
        groupMetadata: {
          set: const GroupMetadata(order: ['b', 'a'], color: '#112233'),
        },
      ),
    );
    registry.dispose();

    await openNew();

    final saved = await stores[newDir]!.load();
    addTearDown(saved.registry.dispose);
    expect(saved.manifest.name, 'new');
    expect(saved.manifest.tempo, 90);
    expect(saved.registry.entityAt(recovered), isNotNull);
    expect(saved.groupMetadata[set]?.order, ['b', 'a']);
    expect(saved.groupMetadata[set]?.color, '#112233');
  });

  test('a recovery that cannot be saved leaves the old project open and the '
      'journal in place', () async {
    final oldRegistry = controller.registry;
    onNewSave = () async => throw StateError('disk full');

    await expectLater(openNew(), throwsStateError);

    expect(controller.location.value, oldDir);
    expect(controller.registry, same(oldRegistry));
    expect(journals[newDir]!.lines, hasLength(1));

    // Autosave is back on for the project that stayed open.
    session.setTempo(133);
    expect(await controller.autosaveNow(), isTrue);
    expect((await stores[oldDir]!.load()).manifest.tempo, 133);
  });

  test('an autosave due while the open project is recovered from its own '
      'folder does not clear the journal', () async {
    await controller.saveAs(newDir);
    controller.recordCommand(
      CreateEntityCommand(controller.registry, recovered)..apply(),
    );
    bool? autosaved;
    onNewSave = () async {
      onNewSave = () async {};
      autosaved = await controller.autosaveNow();
      expect(journals[newDir]!.lines, hasLength(1));
    };

    await openNew(RecoveryChoice.skipJournal);

    expect(autosaved, isFalse);
    expect(controller.registry.entityAt(recovered), isNull);
    final saved = await stores[newDir]!.load();
    addTearDown(saved.registry.dispose);
    expect(saved.registry.entityAt(recovered), isNull);
    expect(journals[newDir]!.lines, isEmpty);
  });
}
