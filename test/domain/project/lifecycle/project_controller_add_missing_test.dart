import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/project/app_settings/app_settings_controller.dart';
import 'package:phi/domain/project/commands/create_entity_command.dart';
import 'package:phi/domain/project/commands/update_entity_payload_command.dart';
import 'package:phi/domain/project/entity_address.dart';
import 'package:phi/domain/project/lifecycle/project_controller.dart';
import 'package:phi/domain/project/project_command.dart';
import 'package:phi/domain/project/project_registry.dart';
import 'package:phi/domain/project/recovery/recovery_offer.dart';
import 'package:phi/domain/project/registry_seed.dart';
import 'package:phi/domain/project/store/project_manifest.dart';
import 'package:phi/domain/project/store/project_snapshot.dart';
import 'package:phi/domain/project/store/registry_codecs.dart';
import 'package:phi/domain/session/session_state.dart';
import 'package:phi/domain/time_domains/time_domain.dart';

import '../test_doubles/fake_app_settings_store.dart';
import '../test_doubles/fake_journal_store.dart';
import '../test_doubles/fake_project_store.dart';

/// Opening a project from before every project had `domain.main` (issue #745).
void main() {
  const dir = '/projects/old.phi';
  const mainFile = 'domain/main.json';
  final main = EntityAddress.parse('domain.main');
  final drum = EntityAddress.parse('domain.drum');
  final clip = EntityAddress.parse('clip.a');

  late FakeProjectStore store;
  late FakeJournalStore journal;
  late SessionState session;
  late ProjectController controller;

  /// A new launch of the app on the same folder.
  ProjectController launch() {
    final settings = AppSettingsController(FakeAppSettingsStore());
    final controller = ProjectController(
      session: session,
      settings: settings,
      storeFactory: (_) => store,
      journalStoreFactory: (_) => journal,
      addMissing: addMissingEntities,
      autosaveIntervalOverride: const Duration(hours: 1),
    );
    addTearDown(() {
      controller.dispose();
      settings.dispose();
    });
    return controller;
  }

  Future<void> put(Map<EntityAddress, TimeDomain> domains) async {
    final registry = ProjectRegistry();
    for (final MapEntry(key: address, value: domain) in domains.entries) {
      registry.createEntity(address, payload: domain);
    }
    await store.save(
      ProjectSnapshot(
        manifest: const ProjectManifest(name: 'old'),
        registry: registry,
      ),
    );
    registry.dispose();
  }

  Object? domainIn(ProjectController controller) =>
      controller.registry.entityAt(main)?.payload;

  void run(ProjectCommand command) =>
      controller.recordCommand(command..apply());

  /// Opens the project after a crash.
  Future<ProjectController> recover([
    RecoveryChoice choice = RecoveryChoice.replayAll,
  ]) async {
    final next = launch();
    var asked = false;
    await next.open(
      dir,
      prompt: (_) async {
        asked = true;
        return choice;
      },
    );
    expect(asked, isTrue);
    return next;
  }

  setUp(() async {
    store = FakeProjectStore(codecs: defaultEntityCodecs());
    journal = FakeJournalStore();
    session = SessionState();
    addTearDown(session.dispose);
    controller = launch();
    await put({drum: const TimeDomain(name: 'drum', tempo: 124)});
  });

  const seeded = TimeDomain(name: 'main', tempo: 120, beatsPerBar: 4);

  test('adds it, and leaves the project clean', () async {
    await controller.open(dir);

    expect(domainIn(controller), seeded);
    expect(controller.registry.contains(drum), isTrue);
    expect(controller.isDirty.value, isFalse);
    expect(journal.lines, isEmpty);
    expect(store.files, isNot(contains(mainFile)));
  });

  test('it is there after a save and a reopen', () async {
    await controller.open(dir);
    await controller.save();

    expect(store.files, contains(mainFile));
    final next = launch();
    await next.open(dir);
    expect(domainIn(next), seeded);
  });

  test('an autosave of something else writes it too', () async {
    await controller.open(dir);
    session.setTempo(99);

    expect(await controller.autosaveNow(), isTrue);
    expect(store.files, contains(mainFile));
  });

  test('a project that has one keeps its tempo and metre', () async {
    const own = TimeDomain(name: 'main', tempo: 87, beatsPerBar: 7);
    await put({main: own});

    await controller.open(dir);

    expect(domainIn(controller), own);
  });

  test('a new project after an old one takes nothing along', () async {
    await controller.open(dir);
    controller.newProject();
    expect(controller.registry.kinds, isEmpty);
    await controller.saveAs('/projects/new.phi');
    run(CreateEntityCommand(controller.registry, clip));
    await pumpEventQueue();
    expect(journal.lines, hasLength(1));
  });

  group('after a crash', () {
    for (final choice in RecoveryChoice.values) {
      test('${choice.name} on an older journal adds and saves it', () async {
        await journal.append(
          jsonEncode(const {'type': 'create_entity', 'address': 'clip.a'}),
        );

        final next = await recover(choice);

        expect(domainIn(next), seeded);
        expect(
          next.registry.contains(clip),
          choice == RecoveryChoice.replayAll,
        );
        expect(store.files, contains(mainFile));
        expect(next.isDirty.value, isFalse);
      });
    }

    test('an older journal that makes its own keeps that one', () async {
      const own = TimeDomain(name: 'main', tempo: 70, beatsPerBar: 3);
      await journal.append(
        jsonEncode({
          'type': 'create_entity',
          'address': 'domain.main',
          'payload': own.toJson(),
        }),
      );

      final next = await recover();

      expect(next.registry.contains(main), isTrue);
      expect(store.files[mainFile], contains('"beatsPerBar": 3'));
    });

    test('a change to the added domain is replayed', () async {
      await controller.open(dir);
      const changed = TimeDomain(name: 'main', tempo: 90, beatsPerBar: 5);
      run(UpdateEntityPayloadCommand(controller.registry, main, changed));
      run(CreateEntityCommand(controller.registry, clip));
      await pumpEventQueue();
      expect(journal.lines, hasLength(3), reason: 'the addition goes in once');

      final next = await recover();

      expect(next.registry.contains(clip), isTrue);
      expect(store.files[mainFile], contains('"beatsPerBar": 5'));
    });

    test('after a save the journal no longer creates it', () async {
      await controller.open(dir);
      await controller.save();
      run(CreateEntityCommand(controller.registry, clip));
      await pumpEventQueue();
      expect(journal.lines, hasLength(1));

      final next = await recover();

      expect(domainIn(next), seeded);
      expect(next.registry.contains(clip), isTrue);
    });
  });
}
