import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/project/commands/create_entity_command.dart';
import 'package:phi/domain/project/commands/create_group_command.dart';
import 'package:phi/domain/project/commands/move_entity_command.dart';
import 'package:phi/domain/project/commands/remove_entity_command.dart';
import 'package:phi/domain/project/entity_address.dart';
import 'package:phi/domain/project/project_registry.dart';
import 'package:phi/domain/project/registry_group.dart';
import 'package:phi/domain/project/registry_node.dart';
import 'package:phi/domain/project/undo_scope.dart';
import 'package:phi/domain/tracks/track.dart';
import 'package:phi/domain/tracks/track_group.dart';
import 'package:phi/domain/tracks/track_payload.dart';
import 'package:phi/domain/tracks/track_send.dart';

EntityAddress addr(String dotted) => EntityAddress.parse(dotted);

void main() {
  late ProjectRegistry registry;

  setUp(() => registry = ProjectRegistry());
  tearDown(() => registry.dispose());

  group('CreateEntityCommand', () {
    test('apply creates the entity; revert removes it', () {
      final cmd = CreateEntityCommand(registry, addr('clip.lead'), payload: 7);
      cmd.apply();
      expect(registry.entityAt(addr('clip.lead'))?.payload, 7);
      cmd.revert();
      expect(registry.contains(addr('clip.lead')), isFalse);
    });

    test('entitiesTouched names the created address', () {
      final cmd = CreateEntityCommand(registry, addr('clip.lead'));
      expect(cmd.entitiesTouched, {addr('clip.lead')});
    });

    test('toJson carries type, address and payload', () {
      final cmd = CreateEntityCommand(registry, addr('clip.lead'), payload: 7);
      expect(cmd.toJson(), {
        'type': 'create_entity',
        'address': 'clip.lead',
        'payload': 7,
      });
      expect(cmd.label, 'create clip.lead');
    });

    test('carries declared references into the index; revert clears them', () {
      final cmd = CreateEntityCommand(
        registry,
        addr('voice.bells'),
        references: {addr('mix.perc')},
      );
      cmd.apply();
      expect(registry.referrersOf(addr('mix.perc')), {addr('voice.bells')});
      expect(cmd.toJson(), {
        'type': 'create_entity',
        'address': 'voice.bells',
        'references': ['mix.perc'],
      });
      cmd.revert();
      expect(registry.referrersOf(addr('mix.perc')), isEmpty);
    });
  });

  group('RemoveEntityCommand', () {
    test('revert puts the entity back in its place', () {
      for (final name in ['a', 'b', 'c']) {
        registry.createEntity(addr('clip.$name'));
        registry.createEntity(addr('clip.set.$name'));
      }
      for (final target in ['clip.a', 'clip.set.b']) {
        RemoveEntityCommand(registry, addr(target))
          ..apply()
          ..revert();
      }
      expect(registry.childrenOfKind('clip').map((n) => n.name), [
        'a',
        'set',
        'b',
        'c',
      ]);
      expect(registry.childrenOfGroup(addr('clip.set')).map((n) => n.name), [
        'a',
        'b',
        'c',
      ]);
    });

    test('apply removes the entity; revert restores it with its payload', () {
      registry.createEntity(addr('clip.lead'), payload: 'x');
      final cmd = RemoveEntityCommand(registry, addr('clip.lead'));
      cmd.apply();
      expect(registry.contains(addr('clip.lead')), isFalse);
      cmd.revert();
      expect(registry.entityAt(addr('clip.lead'))?.payload, 'x');
    });

    test('reverting a delete of a missing entity restores nothing', () {
      final cmd = RemoveEntityCommand(registry, addr('clip.ghost'));
      cmd.apply();
      cmd.revert();
      expect(registry.contains(addr('clip.ghost')), isFalse);
    });

    test('revert restores the entity with its references in the index', () {
      registry.createEntity(
        addr('voice.bells'),
        references: {addr('mix.perc')},
      );
      final cmd = RemoveEntityCommand(registry, addr('voice.bells'));
      cmd.apply();
      expect(registry.referrersOf(addr('mix.perc')), isEmpty);
      cmd.revert();
      expect(registry.referrersOf(addr('mix.perc')), {addr('voice.bells')});
    });

    test('toJson carries type and address', () {
      final cmd = RemoveEntityCommand(registry, addr('clip.lead'));
      expect(cmd.toJson(), {'type': 'remove_entity', 'address': 'clip.lead'});
    });
  });

  group('MoveEntityCommand', () {
    test('apply moves/renames; revert puts it back', () {
      registry.createEntity(addr('clip.a'), payload: 1);
      final cmd = MoveEntityCommand(registry, addr('clip.a'), addr('clip.b'));
      cmd.apply();
      expect(registry.contains(addr('clip.a')), isFalse);
      expect(registry.entityAt(addr('clip.b'))?.payload, 1);
      cmd.revert();
      expect(registry.entityAt(addr('clip.a'))?.payload, 1);
      expect(registry.contains(addr('clip.b')), isFalse);
    });

    // Every node address in tree order, so a misplaced one shows.
    List<String> tree() {
      final out = <String>[];
      void visit(RegistryNode node, EntityAddress at) {
        out.add('$at');
        if (node is RegistryGroup) {
          for (final child in node.children) {
            visit(child, at.child(child.name));
          }
        }
      }

      for (final node in registry.childrenOfKind('clip')) {
        visit(node, addr('clip.${node.name}'));
      }
      return out;
    }

    test('revert restores the exact tree after a move between parents', () {
      for (final name in ['a', 'set.a', 'set.b', 'set.c', 'b', 'other.x']) {
        registry.createEntity(addr('clip.$name'));
      }
      final before = tree();
      for (final (from, to) in [
        ('clip.set.b', 'clip.other.b'), // out of the middle of a group
        ('clip.set.b', 'clip.b2'), // to the top level, renamed
        ('clip.a', 'clip.new.deep.a'), // into groups the move creates
        ('clip.set.a', 'clip.set.sub.a'), // into a new group beside it
        ('clip.set', 'clip.new.set'), // a whole group
      ]) {
        final cmd = MoveEntityCommand(registry, addr(from), addr(to))..apply();
        final after = tree();
        expect(after, contains(to));
        cmd.revert();
        expect(tree(), before, reason: 'undo $from → $to');
        cmd.apply();
        expect(tree(), after, reason: 'redo $from → $to');
        cmd.revert();
        expect(tree(), before, reason: 'second undo $from → $to');
      }
    });

    test('revert keeps a created group that something else now uses', () {
      registry.createEntity(addr('clip.a'));
      final cmd = MoveEntityCommand(
        registry,
        addr('clip.a'),
        addr('clip.new.deep.a'),
      )..apply();
      registry.createEntity(addr('clip.new.b'));
      cmd.revert();
      expect(tree(), ['clip.a', 'clip.new', 'clip.new.b']);
    });

    test('revert keeps an empty group the move did not create', () {
      registry.createEntity(addr('clip.a'));
      registry.createGroup(addr('clip.set'));
      MoveEntityCommand(registry, addr('clip.a'), addr('clip.set.a'))
        ..apply()
        ..revert();
      expect(tree(), ['clip.a', 'clip.set']);
    });

    test('entitiesTouched names both endpoints', () {
      final cmd = MoveEntityCommand(registry, addr('clip.a'), addr('clip.b'));
      expect(cmd.entitiesTouched, {addr('clip.a'), addr('clip.b')});
    });

    test('toJson carries from and to', () {
      final cmd = MoveEntityCommand(registry, addr('clip.a'), addr('clip.b'));
      expect(cmd.toJson(), {'type': 'move', 'from': 'clip.a', 'to': 'clip.b'});
    });

    test('rename refactors referents; entitiesTouched names them', () {
      registry.createEntity(addr('mix.perc'));
      registry.createEntity(
        addr('voice.bells'),
        references: {addr('mix.perc')},
      );
      final cmd = MoveEntityCommand(
        registry,
        addr('mix.perc'),
        addr('mix.percussion'),
      );

      cmd.apply();
      expect(registry.referencesOf(addr('voice.bells')), {
        addr('mix.percussion'),
      });
      // The rewritten referent joins the two endpoints for dirty-tracking.
      expect(cmd.entitiesTouched, {
        addr('mix.perc'),
        addr('mix.percussion'),
        addr('voice.bells'),
      });

      cmd.revert();
      expect(registry.referencesOf(addr('voice.bells')), {addr('mix.perc')});
    });
  });

  group('MoveEntityCommand over dangling references (#701)', () {
    Track sendingTo(List<String> targets) =>
        Track(sends: [for (final t in targets) TrackSend(to: addr(t))]);
    List<String> sendsOf(String address) {
      final node = registry.nodeAt(addr(address));
      final payload = node is RegistryGroup
          ? node.payload
          : registry.entityAt(addr(address))!.payload;
      return [for (final s in (payload! as TrackPayload).sends) '${s.to}'];
    }

    void roundTrip(
      String from,
      String to,
      Map<String, Set<String>> references,
    ) {
      Map<String, Set<String>> current() => {
        for (final source in references.keys)
          source: {
            for (final r in registry.referencesOf(addr(source))) r.format(),
          },
      };
      final cmd = MoveEntityCommand(registry, addr(from), addr(to))..apply();
      final after = current();
      for (var i = 0; i < 2; i++) {
        cmd.revert();
        expect(current(), references);
        cmd.apply();
        expect(current(), after);
      }
      cmd.revert();
      for (final source in references.keys) {
        for (final target in references[source]!) {
          expect(registry.referrersOf(addr(target)), contains(addr(source)));
        }
      }
    }

    test('declared references: old, live, and both', () {
      registry
        ..createEntity(addr('clip.a'))
        ..createEntity(addr('voice.old'), references: {addr('clip.b')})
        ..createEntity(addr('voice.live'), references: {addr('clip.a')})
        ..createEntity(
          addr('voice.both'),
          references: {addr('clip.a'), addr('clip.b')},
        )
        ..createGroup(
          addr('mix.bus'),
          references: {addr('clip.a'), addr('clip.b')},
        );
      roundTrip('clip.a', 'clip.b', {
        'voice.old': {'clip.b'},
        'voice.live': {'clip.a'},
        'voice.both': {'clip.a', 'clip.b'},
        'mix.bus': {'clip.a', 'clip.b'},
      });
    });

    test('a typed payload gets every reference back in its place', () {
      registry
        ..createEntity(addr('track.a'))
        ..createEntity(addr('track.old'), payload: sendingTo(['track.b']))
        ..createEntity(
          addr('track.both'),
          payload: sendingTo(['track.b', 'track.a', 'track.b']),
        )
        ..createGroup(
          addr('track.band'),
          payload: TrackGroup(sends: sendingTo(['track.a', 'track.b']).sends),
        );
      final cmd = MoveEntityCommand(registry, addr('track.a'), addr('track.b'))
        ..apply();
      expect(sendsOf('track.both'), ['track.b', 'track.b', 'track.b']);
      cmd.revert();
      expect(sendsOf('track.old'), ['track.b']);
      expect(sendsOf('track.both'), ['track.b', 'track.a', 'track.b']);
      expect(sendsOf('track.band'), ['track.a', 'track.b']);
    });

    test('an edit made since the move survives the undo', () {
      registry
        ..createEntity(addr('track.a'))
        ..createEntity(addr('track.old'), payload: sendingTo(['track.b']))
        ..createEntity(
          addr('track.both'),
          payload: sendingTo(['track.a', 'track.b']),
        );
      final cmd = MoveEntityCommand(registry, addr('track.a'), addr('track.b'))
        ..apply();
      for (final name in ['track.old', 'track.both']) {
        final payload = registry.entityAt(addr(name))!.payload! as Track;
        registry.updateEntityPayload(addr(name), payload.copyWith(muted: true));
      }
      cmd.revert();
      for (final name in ['track.old', 'track.both']) {
        final payload = registry.entityAt(addr(name))!.payload! as Track;
        expect(payload.muted, isTrue);
      }
      expect(sendsOf('track.old'), ['track.b']);
      expect(sendsOf('track.both'), ['track.a', 'track.a']);
    });

    test('a moved group, with referrers outside and inside it', () {
      registry
        ..createEntity(addr('track.set.x'))
        ..createEntity(addr('track.set.y'))
        ..createEntity(
          addr('track.set.inside'),
          payload: sendingTo(['track.new.x', 'track.set.x', 'track.set.y']),
        )
        ..createEntity(
          addr('voice.out'),
          references: {addr('track.new.x'), addr('track.set.y')},
        )
        ..createEntity(addr('voice.group'), references: {addr('track.new')});
      roundTrip('track.set', 'track.new', {
        'track.set.inside': {
          'domain.main', // every track's default domain
          'track.new.x',
          'track.set.x',
          'track.set.y',
        },
        'voice.out': {'track.new.x', 'track.set.y'},
        'voice.group': {'track.new'},
      });
      expect(sendsOf('track.set.inside'), [
        'track.new.x',
        'track.set.x',
        'track.set.y',
      ]);
    });
  });

  group('CreateGroupCommand', () {
    test('apply creates the group; revert removes it', () {
      final cmd = CreateGroupCommand(registry, addr('clip.drums'));
      cmd.apply();
      expect(registry.groupAt(addr('clip.drums')), isNotNull);
      cmd.revert();
      expect(registry.contains(addr('clip.drums')), isFalse);
    });

    test('revert leaves a pre-existing group alone (idempotent create)', () {
      registry.createGroup(addr('clip.drums'));
      final cmd = CreateGroupCommand(registry, addr('clip.drums'));
      cmd.apply();
      cmd.revert();
      // The group this command did not create survives the undo.
      expect(registry.groupAt(addr('clip.drums')), isNotNull);
    });
  });

  group('through an UndoScope', () {
    test('registry mutations are undoable and redoable via the scope', () {
      final scope = UndoScope(id: 'test');
      addTearDown(scope.dispose);

      scope.run(CreateEntityCommand(registry, addr('clip.a'), payload: 1));
      scope.run(MoveEntityCommand(registry, addr('clip.a'), addr('clip.b')));
      expect(registry.entityAt(addr('clip.b'))?.payload, 1);

      scope.undo(); // undo the move
      expect(registry.entityAt(addr('clip.a'))?.payload, 1);
      expect(registry.contains(addr('clip.b')), isFalse);

      scope.undo(); // undo the create
      expect(registry.contains(addr('clip.a')), isFalse);

      scope.redo(); // redo the create
      expect(registry.entityAt(addr('clip.a'))?.payload, 1);
    });

    test('a rename-refactor is one undoable step across referents', () {
      final scope = UndoScope(id: 'test');
      addTearDown(scope.dispose);

      registry.createEntity(addr('mix.perc'));
      registry.createEntity(
        addr('voice.bells'),
        references: {addr('mix.perc')},
      );

      scope.run(
        MoveEntityCommand(registry, addr('mix.perc'), addr('mix.percussion')),
      );
      expect(registry.referencesOf(addr('voice.bells')), {
        addr('mix.percussion'),
      });

      scope.undo(); // one step undoes the whole refactor
      expect(registry.referencesOf(addr('voice.bells')), {addr('mix.perc')});

      scope.redo();
      expect(registry.referencesOf(addr('voice.bells')), {
        addr('mix.percussion'),
      });
    });
  });
}
