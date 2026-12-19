@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:phi/domain/project/entity_address.dart';
import 'package:phi/domain/project/project_registry.dart';
import 'package:phi/domain/project/store/group_metadata.dart';
import 'package:phi/domain/project/store/project_manifest.dart';
import 'package:phi/domain/project/store/project_snapshot.dart';
import 'package:phi/domain/project/store/real_project_store.dart';

EntityAddress addr(String dotted) => EntityAddress.parse(dotted);

/// End-to-end coverage of the persistence layer against a *real* `.phi` folder
/// on disk — the strongest exercise available for a data-layer seam with no UI
/// surface. It drives `RealProjectStore`'s `dart:io` path (real directories,
/// real files, real JSON), which the in-memory fake never touches.
void main() {
  late Directory tempDir;
  late Directory projectDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('phi_store_test_');
    projectDir = Directory(p.join(tempDir.path, 'my_set.phi'));
  });

  tearDown(() async {
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  ProjectSnapshot snapshotOf(
    ProjectRegistry registry, {
    Map<EntityAddress, GroupMetadata> groups = const {},
    ProjectManifest manifest = const ProjectManifest(
      name: 'my_set',
      tempo: 124,
      sceneName: 'intro',
    ),
  }) => ProjectSnapshot(
    manifest: manifest,
    registry: registry,
    groupMetadata: groups,
  );

  test('save then load round-trips a project through the filesystem', () async {
    final registry = ProjectRegistry();
    registry.createEntity(addr('clip.drums.intro_fill'), payload: {'beats': 4});
    registry.createEntity(addr('voice.bells'), references: {addr('mix.perc')});
    registry.createEntity(addr('mix.perc'));

    final store = RealProjectStore(projectDir);
    expect(await store.exists(), isFalse);

    await store.save(
      snapshotOf(
        registry,
        groups: {
          addr('clip.drums'): const GroupMetadata(
            order: ['intro_fill'],
            color: 'amber',
          ),
        },
      ),
    );

    // The layout is real files on disk mirroring each address.
    expect(await store.exists(), isTrue);
    expect(
      await File(p.join(projectDir.path, 'project.json')).exists(),
      isTrue,
    );
    expect(
      await File(p.join(projectDir.path, 'clip', 'drums', 'intro_fill.json'))
          .exists(),
      isTrue,
    );
    expect(
      await File(p.join(projectDir.path, 'clip', 'drums', '_group.json'))
          .exists(),
      isTrue,
    );
    expect(await Directory(p.join(projectDir.path, 'assets')).exists(), isTrue);

    // A fresh store over the same folder reconstructs the whole snapshot.
    final loaded = await RealProjectStore(projectDir).load();
    expect(
      loaded.manifest,
      const ProjectManifest(name: 'my_set', tempo: 124, sceneName: 'intro'),
    );
    expect(
      loaded.registry.entityAt(addr('clip.drums.intro_fill'))!.payload,
      const {'beats': 4},
    );
    expect(loaded.registry.referencesOf(addr('voice.bells')), {
      addr('mix.perc'),
    });
    expect(loaded.registry.referrersOf(addr('mix.perc')), {
      addr('voice.bells'),
    });
    expect(
      loaded.groupMetadata[addr('clip.drums')],
      const GroupMetadata(order: ['intro_fill'], color: 'amber'),
    );
  });

  test('top-level children come back in place after a full save and after an '
      'autosave', () async {
    final registry = ProjectRegistry()
      ..createEntity(addr('track.lead'))
      ..createEntity(addr('track.bass'))
      ..createEntity(addr('track.drums'));
    addTearDown(registry.dispose);
    final store = RealProjectStore(projectDir);
    Future<List<String>> reloaded() async {
      final loaded = await RealProjectStore(projectDir).load();
      addTearDown(loaded.registry.dispose);
      return [for (final n in loaded.registry.childrenOfKind('track')) n.name];
    }

    await store.save(snapshotOf(registry));
    expect(await reloaded(), ['lead', 'bass', 'drums']);

    registry.reorderChild(kind: 'track', childName: 'drums', index: 0);
    await store.save(snapshotOf(registry), dirty: {addr('track.drums')});
    expect(await reloaded(), ['drums', 'lead', 'bass']);

    registry.reorderChild(kind: 'track', childName: 'lead', index: 2);
    await store.save(snapshotOf(registry), dirty: {addr('track.lead')});
    expect(await reloaded(), ['drums', 'bass', 'lead']);
  });

  test('an empty group comes back until it is removed', () async {
    final registry = ProjectRegistry()
      ..createGroup(addr('clip.empty'))
      ..createEntity(addr('clip.a'));
    addTearDown(registry.dispose);
    final store = RealProjectStore(projectDir);
    Future<List<String>> reloaded() async {
      final loaded = await RealProjectStore(projectDir).load();
      addTearDown(loaded.registry.dispose);
      return [for (final n in loaded.registry.childrenOfKind('clip')) n.name];
    }

    await store.save(snapshotOf(registry));
    expect(await reloaded(), ['empty', 'a']);

    registry.remove(addr('clip.empty'));
    await store.save(snapshotOf(registry), dirty: {addr('clip.empty')});
    expect(await reloaded(), ['a']);
  });

  test('entity JSON on disk is pretty-printed and address-mirrored', () async {
    final registry = ProjectRegistry();
    registry.createEntity(addr('clip.lead_line'), payload: {'n': 1});
    await RealProjectStore(projectDir).save(snapshotOf(registry));

    final file = File(p.join(projectDir.path, 'clip', 'lead_line.json'));
    final raw = await file.readAsString();
    expect(raw.endsWith('\n'), isTrue);
    expect(raw.contains('\n  '), isTrue); // indented
    final json = jsonDecode(raw) as Map<String, Object?>;
    expect(json['kind'], 'clip');
    expect(json['name'], 'lead_line');
    expect(json['version'], 1);
  });

  test('dirty save deletes a removed entity file on disk', () async {
    final registry = ProjectRegistry();
    registry.createEntity(addr('clip.a'));
    registry.createEntity(addr('clip.b'));
    final store = RealProjectStore(projectDir);
    await store.save(snapshotOf(registry));
    expect(
      await File(p.join(projectDir.path, 'clip', 'a.json')).exists(),
      isTrue,
    );

    registry.remove(addr('clip.a'));
    await store.save(snapshotOf(registry), dirty: {addr('clip.a')});

    expect(
      await File(p.join(projectDir.path, 'clip', 'a.json')).exists(),
      isFalse,
    );
    expect(
      await File(p.join(projectDir.path, 'clip', 'b.json')).exists(),
      isTrue,
    );
  });

  test(
    'a patch\'s own .json in files/ is neither loaded nor pruned (#566)',
    () async {
      final registry = ProjectRegistry();
      registry.createEntity(addr('clip.a'));
      final store = RealProjectStore(projectDir);
      await store.save(snapshotOf(registry));
      // A `.dict.serialize write cues.json` in a project patch, and a list a
      // `.coll` wrote: neither is an entity file, and one is not even a map.
      final written = File(p.join(projectDir.path, 'files', 'cues.json'));
      await written.create(recursive: true);
      await written.writeAsString('[1, 2, 3]');

      final loaded = await store.load();
      expect(loaded.registry.childrenOfKind('files'), isEmpty);
      expect(loaded.registry.entityAt(addr('clip.a')), isNotNull);

      await store.save(snapshotOf(registry)); // a full save prunes stale JSON
      expect(await written.readAsString(), '[1, 2, 3]');
    },
  );

  test('load on a missing folder throws a clear FormatException', () async {
    expect(RealProjectStore(projectDir).load(), throwsFormatException);
  });

  group('copyReservedFolders (#577)', () {
    late Directory copyDir;

    setUp(() => copyDir = Directory(p.join(tempDir.path, 'copy.phi')));

    Future<void> write(Directory root, String relative, String contents) async {
      final file = File(p.joinAll([root.path, ...relative.split('/')]));
      await file.create(recursive: true);
      await file.writeAsString(contents);
    }

    Future<String?> read(Directory root, String relative) async {
      final file = File(p.joinAll([root.path, ...relative.split('/')]));
      return await file.exists() ? file.readAsString() : null;
    }

    test('copies assets/ and files/ with their subfolders, and nothing '
        'else', () async {
      final registry = ProjectRegistry()..createEntity(addr('clip.a'));
      await RealProjectStore(projectDir).save(snapshotOf(registry));
      await write(projectDir, 'assets/kick.wav', 'RIFF');
      await write(projectDir, 'assets/banks/rom1a.syx', 'SYX');
      await write(projectDir, 'files/cues.txt', '2, 62 65 69;');
      await write(projectDir, 'files/sets/a.json', '[1]');
      await write(projectDir, '.recovery/journal.jsonl', 'entry');
      await Directory(p.join(projectDir.path, 'files', 'empty')).create();

      await RealProjectStore(copyDir).copyReservedFolders(projectDir.path);

      expect(await read(copyDir, 'assets/kick.wav'), 'RIFF');
      expect(await read(copyDir, 'assets/banks/rom1a.syx'), 'SYX');
      expect(await read(copyDir, 'files/cues.txt'), '2, 62 65 69;');
      expect(await read(copyDir, 'files/sets/a.json'), '[1]');
      expect(
        await Directory(p.join(copyDir.path, 'files', 'empty')).exists(),
        isTrue,
      );
      // The entity files come from the snapshot; the journal is the source's.
      expect(await read(copyDir, 'project.json'), isNull);
      expect(await read(copyDir, 'clip/a.json'), isNull);
      expect(await read(copyDir, '.recovery/journal.jsonl'), isNull);
      // The source is untouched.
      expect(await read(projectDir, 'assets/kick.wav'), 'RIFF');
      expect(await read(projectDir, 'files/cues.txt'), '2, 62 65 69;');
    });

    test('overwrites a clashing file and keeps the target\'s others', () async {
      await write(projectDir, 'files/cues.txt', 'new');
      await write(copyDir, 'files/cues.txt', 'old');
      await write(copyDir, 'files/mine.txt', 'mine');

      await RealProjectStore(copyDir).copyReservedFolders(projectDir.path);

      expect(await read(copyDir, 'files/cues.txt'), 'new');
      expect(await read(copyDir, 'files/mine.txt'), 'mine');
    });

    test('a source without the folders creates none', () async {
      await RealProjectStore(projectDir).save(snapshotOf(ProjectRegistry()));
      await Directory(p.join(projectDir.path, 'assets')).delete();

      await RealProjectStore(copyDir).copyReservedFolders(projectDir.path);

      expect(await copyDir.exists(), isFalse);
    });

    test('a missing source is a no-op', () async {
      await RealProjectStore(copyDir)
          .copyReservedFolders(p.join(tempDir.path, 'gone.phi'));
      expect(await copyDir.exists(), isFalse);
    });

    test('copying a folder onto itself is a no-op', () async {
      await write(projectDir, 'files/cues.txt', 'cues');
      final store = RealProjectStore(projectDir);

      await store.copyReservedFolders(projectDir.path);
      await store.copyReservedFolders(p.join(projectDir.path, '.'));

      expect(await read(projectDir, 'files/cues.txt'), 'cues');
    });

    test('a target nested in the source\'s files/ is not copied into '
        'itself', () async {
      await write(projectDir, 'files/cues.txt', 'cues');
      final nested = Directory(p.join(projectDir.path, 'files', 'nested.phi'));

      await RealProjectStore(nested).copyReservedFolders(projectDir.path);

      expect(await read(nested, 'files/cues.txt'), 'cues');
      expect(
        await Directory(p.join(nested.path, 'files', 'nested.phi')).exists(),
        isFalse,
      );
    });
  });
}
