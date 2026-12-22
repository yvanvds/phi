import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/fx/fx_definition.dart';
import 'package:phi/domain/fx/fx_kind.dart';
import 'package:phi/domain/patcher/patch_payload.dart';
import 'package:phi/domain/patcher/patch_tree.dart';
import 'package:phi/domain/project/entity_address.dart';
import 'package:phi/domain/synth/va_synth.dart';
import 'package:phi/domain/tracks/devices/device_names.dart';
import 'package:phi/domain/tracks/devices/effect_device.dart';
import 'package:phi/domain/tracks/devices/instrument_device.dart';
import 'package:phi/domain/tracks/edit/move_track_command.dart';
import 'package:phi/domain/tracks/edit/track_commands.dart';
import 'package:phi/domain/tracks/return_track.dart';
import 'package:phi/domain/tracks/track.dart';
import 'package:phi/domain/tracks/track_group.dart';
import 'package:phi/domain/tracks/track_send.dart';
import 'package:phi/domain/tracks/track_tree.dart';

import '../track_fixtures.dart';
import 'edit_session.dart';

/// [TrackCommands] on `bass`, `drums` (`kick`, `hat`), `verb`, `keys`, `echo`,
/// in that order. `bass` and `kick` send to `verb`, and `echo` does too.
/// [EditSession] checks the undo, the redo and the journal of every edit.
void main() {
  late EditSession edit;
  late TrackCommands commands;

  setUp(() {
    TrackSend verb() => TrackSend(to: addr('track.verb'), level: 0.5);
    edit = EditSession(
      (registry) => registry
        ..createEntity(addr('track.bass'), payload: Track(sends: [verb()]))
        ..createGroup(
          addr('track.drums'),
          payload: TrackGroup(
            effects: [EffectDevice(const FxDefinition(kind: FxKind.lowpass))],
          ),
        )
        ..createEntity(
          addr('track.drums.kick'),
          payload: Track(sends: [verb()]),
        )
        ..createEntity(addr('track.drums.hat'), payload: Track())
        ..createEntity(addr('track.verb'), payload: ReturnTrack())
        ..createEntity(addr('track.keys'), payload: fullTrack())
        ..createEntity(
          addr('track.echo'),
          payload: ReturnTrack(sends: [verb()]),
        ),
    );
    commands = TrackCommands(edit.registry);
  });

  tearDown(() => edit.dispose());

  List<String> tracks() => [
    for (final (address, _) in TrackTree(edit.registry).all)
      address.segments.join('.'),
  ];
  T at<T>(String address) =>
      TrackTree(edit.registry).payloadAt(addr(address))! as T;

  group('add', () {
    test('a track, group and return go last, with a number', () {
      edit
        ..run(commands.addTrack())
        ..run(commands.addTrack())
        ..run(commands.addGroup())
        ..run(commands.addReturn());

      expect(tracks().skip(7), ['track_1', 'track_2', 'group_1', 'return_1']);
      expect(at<Track>('track.track_1').domain, addr('domain.main'));
      expect(at<Track>('track.track_1').instrument, isNull);
      expect(at<TrackGroup>('track.group_1'), isNotNull);
      expect(at<ReturnTrack>('track.return_1'), isNotNull);
      expect(
        at<Track>('track.track_1').color,
        isNot(at<Track>('track.track_2').color),
      );
    });
  });

  test('a track can be made in a group, with an instrument', () {
    final va = InstrumentDevice.synth(const VaSynth());
    edit
      ..run(commands.rename(addr('track.drums.hat'), 'track_1'))
      ..run(commands.addTrack(group: addr('track.drums'), instrument: va));
    expect(tracks().sublist(1, 5), [
      'drums',
      'drums.kick',
      'drums.track_1',
      'drums.track_2',
    ]);
    expect(at<Track>('track.drums.track_2').instrument, va);
  });

  test('a patch plays on a track there is, or on one made for it', () {
    final patch = addr('patch.drone');
    edit.dispose();
    edit = EditSession(
      (registry) => registry
        ..createEntity(patch, payload: PatchPayload.empty)
        ..createEntity(addr('track.bass'), payload: Track()),
    );
    commands = TrackCommands(edit.registry);
    EntityAddress? placement() =>
        PatchTree(edit.registry).all.single.$2.placement;

    edit.run(commands.placePatch(patch, addr('track.bass')));
    expect(placement(), addr('track.bass'));
    expect(commands.placePatch(patch, addr('track.bass')), isNull);

    edit.run(commands.addTrackForPatch(commands.addTrack(), patch));
    expect(tracks(), ['bass', 'track_1']);
    expect(placement(), addr('track.track_1'));

    expect(
      () => commands.placePatch(patch, addr('track.gone')),
      throwsArgumentError,
    );
    expect(
      () => commands.placePatch(addr('patch.gone'), addr('track.bass')),
      throwsArgumentError,
    );
  });

  group('patches that play on a track', () {
    late EditSession edit;

    tearDown(() => edit.dispose());

    /// A project with `drums` (`kick`), `bass`, and a patch on each placement.
    TrackCommands build(Map<String, String> placements) {
      edit = EditSession((registry) {
        registry
          ..createGroup(addr('track.drums'), payload: TrackGroup())
          ..createEntity(addr('track.drums.kick'), payload: Track())
          ..createEntity(addr('track.bass'), payload: Track());
        placements.forEach(
          (patch, placement) => registry.createEntity(
            addr(patch),
            payload: PatchPayload(placement: addr(placement)),
          ),
        );
      });
      return TrackCommands(edit.registry);
    }

    Map<String, EntityAddress?> placements() => {
      for (final (patch, payload) in PatchTree(edit.registry).all)
        '$patch': payload.placement,
    };

    test('follow a rename and a move, also of the group around it', () {
      final commands = build({
        'patch.on_group': 'track.drums',
        'patch.folder.on_kick': 'track.drums.kick',
        'patch.on_bass': 'track.bass',
        'patch.on_mix': 'mix.bass',
      });
      edit
        ..run(commands.rename(addr('track.drums'), 'beat'))
        ..run(commands.move(addr('track.bass'), group: addr('track.beat')));

      expect(placements(), {
        'patch.on_group': addr('track.beat'),
        'patch.folder.on_kick': addr('track.beat.kick'),
        'patch.on_bass': addr('track.beat.bass'),
        'patch.on_mix': addr('mix.bass'),
      });
    });

    test('an undo leaves one alone that named a deleted track', () {
      final commands = build({
        'patch.follows': 'track.bass',
        'patch.left_over': 'track.sub',
      });
      // EditSession compares the project after the undo with the one before.
      edit.run(commands.rename(addr('track.bass'), 'sub'));
      expect(placements().values.toSet(), {addr('track.sub')});
    });
  });

  group('rename', () {
    test('makes a valid name, keeps the place and updates the sends', () {
      edit.run(commands.rename(addr('track.verb'), 'Big Hall'));

      expect(tracks()[4], 'big_hall');
      expect(
        at<Track>('track.drums.kick').sends.single.to,
        addr('track.big_hall'),
      );
    });

    test('a taken name gets a number, also one of a device on the group', () {
      edit
        ..run(commands.rename(addr('track.keys'), 'bass'))
        ..run(commands.rename(addr('track.drums.kick'), 'filter'));

      expect(tracks(), contains('bass_2'));
      expect(tracks(), contains('drums.filter_2'));
    });

    test('a name live code uses gets a number, also in a group', () {
      edit
        ..run(commands.rename(addr('track.bass'), 'Stop'))
        ..run(commands.rename(addr('track.keys'), 'stop'))
        ..run(commands.rename(addr('track.verb'), 'fade'))
        ..run(commands.rename(addr('track.drums.kick'), 'volume'))
        ..run(commands.rename(addr('track.drums'), 'play'));

      expect(tracks(), [
        'stop_2',
        'play_2',
        'play_2.volume_2',
        'play_2.hat',
        'fade_2',
        'stop_3',
        'echo',
      ]);
      expect(commands.rename(addr('track.stop_2'), 'stop'), isNull);
    });

    test('every reserved name gets a number', () {
      for (final name in DeviceNames.reserved) {
        for (final track in ['track.bass', 'track.drums.kick']) {
          final command = commands.rename(addr(track), name);
          expect((command! as MoveTrackCommand).to.name, '${name}_2');
        }
      }
    });

    test('a blank or unchanged name does nothing', () {
      expect(commands.rename(addr('track.bass'), '  '), isNull);
      expect(commands.rename(addr('track.bass'), 'Bass'), isNull);
    });

    test('a numbered track keeps its name when the plain one is taken', () {
      edit.run(commands.rename(addr('track.keys'), 'bass'));
      expect(commands.rename(addr('track.bass_2'), 'bass'), isNull);
    });
  });

  group('duplicate', () {
    test('a track: right after it, with ghosts, without its patch effect', () {
      edit.run(commands.duplicate(addr('track.keys')));

      expect(tracks().sublist(5, 7), ['keys', 'keys_copy']);
      final copy = at<Track>('track.keys_copy');
      expect(copy.slots, fullTrack().slots);
      expect(copy.midi, fullTrack().midi);
      expect(copy.effects.map((e) => e.kind), [FxKind.lowpassDelay]);
    });

    test('a group: with everything in it', () {
      edit.run(commands.duplicate(addr('track.drums')));

      expect(tracks().sublist(1, 7), [
        'drums',
        'drums.kick',
        'drums.hat',
        'drums_copy',
        'drums_copy.kick',
        'drums_copy.hat',
      ]);
      expect(at<TrackGroup>('track.drums_copy').deviceNames, {'filter'});
      expect(
        at<Track>('track.drums_copy.kick').sends,
        at<Track>('track.drums.kick').sends,
      );
    });
  });

  group('delete', () {
    test('a return: the sends to it go too', () {
      edit.run(commands.delete(addr('track.verb')));

      expect(tracks(), isNot(contains('verb')));
      expect(at<Track>('track.bass').sends, isEmpty);
      expect(at<Track>('track.drums.kick').sends, isEmpty);
      expect(at<ReturnTrack>('track.echo').sends, isEmpty);
    });

    test('a group: everything in it goes too', () {
      edit.run(commands.delete(addr('track.drums')));
      expect(tracks(), ['bass', 'verb', 'keys', 'echo']);
    });
  });

  group('move', () {
    test('into a group, in front of a track or last', () {
      edit
        ..run(
          commands.move(
            addr('track.bass'),
            group: addr('track.drums'),
            before: addr('track.drums.hat'),
          ),
        )
        ..run(commands.move(addr('track.keys'), group: addr('track.drums')));

      expect(tracks(), [
        'drums',
        'drums.kick',
        'drums.bass',
        'drums.hat',
        'drums.keys',
        'verb',
        'echo',
      ]);
    });

    test('out of a group', () {
      edit.run(
        commands.move(addr('track.drums.hat'), before: addr('track.bass')),
      );
      expect(tracks().take(4), ['hat', 'bass', 'drums', 'drums.kick']);
    });

    test('within a group and at the top level', () {
      edit
        ..run(
          commands.move(
            addr('track.drums.hat'),
            group: addr('track.drums'),
            before: addr('track.drums.kick'),
          ),
        )
        ..run(commands.move(addr('track.bass')));

      expect(tracks(), [
        'drums',
        'drums.hat',
        'drums.kick',
        'verb',
        'keys',
        'echo',
        'bass',
      ]);
    });

    test('into a group with a device of that name: it gets a number', () {
      edit
        ..run(commands.rename(addr('track.bass'), 'filter'))
        ..run(commands.move(addr('track.filter'), group: addr('track.drums')));
      expect(tracks(), contains('drums.filter_2'));
    });

    test('to where it already is does nothing, returns in between or not', () {
      expect(
        commands.move(addr('track.drums'), before: addr('track.keys')),
        isNull,
      );
      expect(commands.move(addr('track.keys')), isNull);
      expect(
        commands.move(addr('track.bass'), before: addr('track.bass')),
        isNull,
      );
      expect(commands.move(addr('track.echo')), isNull);
    });

    test('is refused where it cannot go', () {
      final drums = addr('track.drums');
      expect(commands.move(drums, group: drums), isNull);
      expect(commands.move(addr('track.verb'), group: drums), isNull);
      expect(
        commands.move(addr('track.verb'), before: addr('track.bass')),
        isNull,
      );
      expect(
        commands.move(addr('track.bass'), before: addr('track.echo')),
        isNull,
      );
    });

    test('a return among the returns', () {
      edit.run(commands.move(addr('track.echo'), before: addr('track.verb')));
      expect(tracks().sublist(4), ['echo', 'verb', 'keys']);
    });
  });

  group('strip', () {
    test('colour, fader, mute, solo and domain', () {
      final bass = addr('track.bass');
      edit
        ..run(commands.setColor(bass, 'voice4'))
        ..run(commands.setVolume(bass, 0.3))
        ..run(commands.setMuted(bass, muted: true))
        ..run(commands.setSoloed(bass, soloed: true))
        ..run(commands.setDomain(bass, addr('domain.drum')))
        ..run(commands.setVolume(addr('track.drums'), 0.2));

      final track = at<Track>('track.bass');
      expect(track.color, 'voice4');
      expect(track.volume, 0.3);
      expect(track.muted, isTrue);
      expect(track.soloed, isTrue);
      expect(track.domain, addr('domain.drum'));
      expect(at<TrackGroup>('track.drums').volume, 0.2);
      expect(commands.setVolume(bass, 0.3), isNull);
    });

    test('a return has no solo, and only a track a domain', () {
      expect(commands.setSoloed(addr('track.verb'), soloed: true), isNull);
      expect(
        commands.setDomain(addr('track.drums'), addr('domain.drum')),
        isNull,
      );
    });
  });

  group('sends', () {
    test('add, change and remove', () {
      final bass = addr('track.bass');
      edit
        ..run(commands.addSend(bass, addr('track.echo')))
        ..run(commands.changeSend(bass, 1, level: 0.25, preFader: true))
        ..run(commands.removeSend(bass, 0));

      expect(at<Track>('track.bass').sends, [
        TrackSend(to: addr('track.echo'), level: 0.25, preFader: true),
      ]);
    });

    test('only offers returns that are free and do not send back', () {
      List<String> targets(String from, {int? slot}) => [
        for (final to in commands.sendTargets(addr(from), slot: slot)) to.name,
      ];
      expect(targets('track.bass'), ['echo']);
      expect(targets('track.bass', slot: 0), ['verb', 'echo']);
      expect(targets('track.drums'), ['verb', 'echo']);
      expect(targets('track.verb'), isEmpty);
      expect(targets('track.echo', slot: 0), ['verb']);
    });

    test('refuses a target that is no return', () {
      expect(
        () => commands.addSend(addr('track.bass'), addr('track.keys')),
        throwsArgumentError,
      );
    });
  });

  test('an address without a track is an error', () {
    expect(() => commands.delete(addr('track.gone')), throwsArgumentError);
    expect(() => commands.rename(addr('track.gone'), 'x'), throwsArgumentError);
  });
}
