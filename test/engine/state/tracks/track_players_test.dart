import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/tracks/bar_grid.dart';
import 'package:phi/domain/tracks/edit/slot_location.dart';
import 'package:phi/domain/tracks/launch_quantisation.dart';

import '../../../domain/tracks/track_fixtures.dart';
import '../../test_support/wall_clock_wait.dart';
import 'track_players_rig.dart';

/// Launching and stopping clips on the beats of their time domain (issue #687,
/// design `docs/design/tracks.md` §6).
void main() {
  late TrackPlayersRig rig;

  /// The first beat after a launch at [beat] in the silent `domain.main`.
  double startAfter(double beat) => beat + 2 * TrackPlayersRig.silentLead;

  setUp(() {
    rig = TrackPlayersRig()
      ..add('bass', TrackPlayersRig.track())
      ..add('lead', TrackPlayersRig.track());
  });
  tearDown(() => rig.dispose());

  /// Starts `bass` on beat 10 of `domain.main`, so the bars are at 10, 14, 18…
  void playBassFromTen() {
    rig.clock().beatPosition = 10 - 2 * TrackPlayersRig.silentLead;
    rig
      ..launch('bass', 'a')
      ..go(10);
    expect(rig.heard('bass'), [60]);
  }

  group('in a silent domain', () {
    test('a launch is immediate and starts bar 1', () {
      rig
        ..go(7.3)
        ..launch('bass', 'a');
      expect(rig.starts('bass').single, isBeat(startAfter(7.3)));
      expect(rig.player('bass').queued?.id, 'a');
      expect(rig.player('bass').playing, isNull);
      expect(rig.players.isPlaying.value, isTrue);

      rig.go(startAfter(8.3));
      expect(rig.heard('bass'), [60]);
      expect(rig.player('bass').playing?.id, 'a');
      expect(rig.player('bass').queued, isNull);
      expect(rig.player('bass').position.value, isBeat(1));
      final grid = rig.players.gridOf(addr('domain.main'))!;
      expect(grid.origin, isBeat(startAfter(7.3)));
      expect(grid.beatsPerBar, 4);
    });

    test('launches right after each other start on one beat', () {
      rig.players.launch([
        SlotLocation(addr('track.bass'), 'a'),
        SlotLocation(addr('track.lead'), 'b'),
      ]);
      final together = rig.starts('bass').single;
      expect(rig.starts('lead').single, together);

      rig.players.stopAll();
      rig.launch('bass', 'a');
      final first = rig.starts('bass').single;
      rig.clock().beatPosition += 0.03;
      rig.launch('lead', 'b', quantisation: LaunchQuantisation.none);
      expect(rig.starts('lead').single, first);
    });

    test('the bars start anew after everything stopped', () {
      playBassFromTen();
      rig
        ..go(11)
        ..players.stopAll();
      expect(rig.players.gridOf(addr('domain.main')), isNull);
      rig
        ..launch('lead', 'a')
        ..go(12);
      expect(
        rig.players.gridOf(addr('domain.main'))!.origin,
        isBeat(startAfter(11)),
      );
    });
  });

  group('in a playing domain', () {
    test('a launch waits for the bar, the beat or nothing', () {
      playBassFromTen();
      rig.go(11.5);
      for (final (quantisation, beat) in [
        (LaunchQuantisation.bar, 14.0),
        (LaunchQuantisation.beat, 12.0),
        (LaunchQuantisation.none, 11.5 + 2 * TrackPlayersRig.margin),
      ]) {
        rig.launch('lead', 'a', quantisation: quantisation);
        // It also replaces the one before it.
        expect(rig.starts('lead').single, isBeat(beat));
      }
    });

    test('the slot says what it waits for', () {
      rig.change(
        'lead',
        TrackPlayersRig.track(
          slots: [TrackPlayersRig.slot('a', launch: LaunchQuantisation.beat)],
        ),
      );
      playBassFromTen();
      rig
        ..go(11.5)
        ..launch('lead', 'a');
      expect(rig.starts('lead').single, isBeat(12));
    });

    test('a beat the engine can no longer make is skipped', () {
      playBassFromTen();
      rig
        ..go(13.995)
        ..launch('lead', 'a');
      expect(rig.starts('lead').single, isBeat(18));
    });

    test('the next clip takes over on the bar', () {
      playBassFromTen();
      rig
        ..go(11)
        ..launch('bass', 'b');
      expect(rig.player('bass').playing?.id, 'a');
      expect(rig.player('bass').queued?.id, 'b');
      expect(rig.deck('bass').pendingStopAt, isBeat(14));
      expect(rig.starts('bass').single, isBeat(14));

      rig.go(13.9);
      expect(rig.heard('bass'), [60]);
      rig.go(14);
      expect(rig.heard('bass'), [62]);
      expect(rig.player('bass').playing?.id, 'b');
      expect(rig.player('bass').queued, isNull);
      expect(rig.player('bass').position.value, isBeat(0));
    });

    test('a track switches between two transports', () {
      playBassFromTen();
      for (final (index, slot) in ['b', 'c', 'a', 'b'].indexed) {
        final bar = 14.0 + 4 * index;
        rig
          ..go(bar - 1)
          ..launch('bass', slot)
          ..go(bar);
        expect(rig.player('bass').playing?.id, slot);
      }
      expect(rig.midi.transports, hasLength(2));
    });

    test('the playing slot can be launched again', () {
      playBassFromTen();
      rig
        ..go(15)
        ..launch('bass', 'a', quantisation: LaunchQuantisation.beat)
        ..go(16.5);
      expect(rig.heard('bass'), [60]);
      expect(rig.deck('bass').originBeat, isBeat(16));
      expect(rig.player('bass').position.value, isBeat(0.5));
    });
  });

  group('a queued launch', () {
    setUp(() {
      playBassFromTen();
      rig
        ..go(11)
        ..launch('bass', 'b');
    });

    test('is replaced by the next one', () {
      rig
        ..go(12)
        ..launch('bass', 'c');
      expect(rig.player('bass').queued?.id, 'c');
      rig.go(14);
      expect(rig.heard('bass'), [64]);
    });

    test('moves to an earlier beat with the one that replaces it', () {
      rig
        ..launch('bass', 'c', quantisation: LaunchQuantisation.beat)
        ..go(12);
      expect(rig.heard('bass'), [64]);
      rig.go(14);
      expect(rig.heard('bass'), [64]);
    });

    test('can be cancelled', () {
      rig.players.cancel(addr('track.bass'));
      expect(rig.player('bass').queued, isNull);
      expect(rig.player('bass').isStopping, isFalse);
      rig.go(15);
      expect(rig.heard('bass'), [60]);
      expect(rig.player('bass').playing?.id, 'a');
    });

    test('is dropped by a stop', () {
      rig.players.stop(addr('track.bass'));
      expect(rig.player('bass').queued, isNull);
      expect(rig.player('bass').isStopping, isTrue);
      rig.go(14);
      expect(rig.heard('bass'), isEmpty);
    });
  });

  group('stop', () {
    test('waits for the boundary of the playing slot', () {
      playBassFromTen();
      rig
        ..go(11.5)
        ..players.stop(addr('track.bass'));
      expect(rig.player('bass').isStopping, isTrue);
      rig.go(13.9);
      expect(rig.heard('bass'), [60]);
      rig.go(14);
      expect(rig.heard('bass'), isEmpty);
      expect(rig.player('bass').playing, isNull);
      expect(rig.player('bass').isStopping, isFalse);
      expect(rig.players.isPlaying.value, isFalse);
    });

    test('can take another boundary, or be cancelled', () {
      playBassFromTen();
      rig
        ..go(11.5)
        ..players.stop(
          addr('track.bass'),
          quantisation: LaunchQuantisation.beat,
        );
      expect(rig.deck('bass').pendingStopAt, isBeat(12));
      rig.players.cancel(addr('track.bass'));
      expect(rig.deck('bass').pendingStopAt, isNull);
      expect(rig.player('bass').isStopping, isFalse);
    });

    test('leaves the other tracks alone', () {
      playBassFromTen();
      rig
        ..launch('lead', 'b')
        ..go(14)
        ..players.stop(addr('track.bass'))
        ..go(18);
      expect(rig.heard('bass'), isEmpty);
      expect(rig.heard('lead'), [62]);
    });

    test('of a launch that is not heard yet drops it', () {
      rig
        ..launch('bass', 'a')
        ..players.stop(addr('track.bass'))
        ..go(1);
      expect(rig.heard('bass'), isEmpty);
      expect(rig.players.isPlaying.value, isFalse);
    });

    test('all, and panic, are immediate', () {
      for (final stop in [rig.players.stopAll, rig.engine.panic]) {
        rig
          ..launch('bass', 'a')
          ..launch('lead', 'b')
          ..go(rig.clock().beatPosition + 1);
        expect(rig.heard('lead'), [62]);
        stop();
        expect([...rig.heard('bass'), ...rig.heard('lead')], isEmpty);
        expect(rig.player('bass').playing, isNull);
        expect(rig.players.isPlaying.value, isFalse);
      }
    });
  });

  group('match, for a state,', () {
    final bass = addr('track.bass');
    final lead = addr('track.lead');

    test(
      'launches and stops on the bar, and leaves the other tracks alone',
      () {
        rig.add('pad', TrackPlayersRig.track());
        playBassFromTen();
        rig
          ..launch('pad', 'c')
          ..go(15);
        expect(rig.players.match({bass: null, lead: 'b'}), isEmpty);
        expect(rig.deck('bass').pendingStopAt, isBeat(18));
        expect(rig.starts('lead').single, isBeat(18));
        expect(rig.player('pad').playing?.id, 'c');
        expect(rig.player('pad').isStopping, isFalse);
      },
    );

    test('keeps the bars when everything that plays has to stop', () {
      rig.change(
        'bass',
        TrackPlayersRig.track(
          slots: [TrackPlayersRig.slot('a', launch: LaunchQuantisation.none)],
        ),
      );
      playBassFromTen();
      rig.go(15);
      rig.players.match({bass: null, lead: 'b'});
      expect(rig.starts('lead').single, isBeat(18));
    });

    test('lets a track that already plays its slot play on', () {
      playBassFromTen();
      rig.go(11);
      final deck = rig.deck('bass');
      rig.players.match({bass: 'a'});
      expect(rig.starts('bass'), isEmpty);

      // Also when it was about to play something else, or to stop.
      rig.launch('bass', 'b');
      rig.players.match({bass: 'a'});
      expect(rig.player('bass').queued, isNull);
      rig.players
        ..stop(bass)
        ..match({bass: 'a'});
      rig.go(15);
      expect(rig.deck('bass'), same(deck));
      expect(rig.player('bass').isStopping, isFalse);
    });

    test('launches it again when the stop can no longer be taken back', () {
      playBassFromTen();
      rig.go(12);
      rig.players.stop(bass);
      rig
        ..go(13.995)
        ..players.match({bass: 'a'});
      expect(rig.starts('bass').single, isBeat(18));
    });

    test('leaves the track of a slot that is gone alone', () {
      playBassFromTen();
      rig.go(11);
      expect(rig.players.match({bass: 'gone', lead: 'b'}), [
        SlotLocation(bass, 'gone'),
      ]);
      expect(rig.player('bass').playing?.id, 'a');
      expect(rig.player('bass').isStopping, isFalse);
      expect(rig.starts('lead').single, isBeat(14));
    });
  });

  test('each domain has its own bars', () {
    rig.add('pad', TrackPlayersRig.track(domain: 'waltz'));
    rig.add('bell', TrackPlayersRig.track(domain: 'waltz'));
    playBassFromTen();
    rig.clock('waltz').beatPosition = 100 - TrackPlayersRig.silentLead;
    rig
      ..launch('pad', 'a')
      ..go(100, domain: 'waltz');
    expect(
      rig.players.gridOf(addr('domain.waltz')),
      isA<BarGrid>()
          .having((g) => g.origin, 'origin', isBeat(100))
          .having((g) => g.beatsPerBar, 'beatsPerBar', 3),
    );

    rig
      ..go(101, domain: 'waltz')
      ..go(11)
      ..launch('bell', 'b')
      ..launch('lead', 'b');
    expect(rig.starts('bell').single, isBeat(103));
    expect(rig.starts('lead').single, isBeat(14));
  });

  group('play', () {
    test('launches what played at the last stop', () {
      rig.add('silent', TrackPlayersRig.track());
      playBassFromTen();
      rig
        ..launch('lead', 'b')
        ..go(15)
        ..players.stopAll()
        ..players.stopAll()
        ..players.play(selected: SlotLocation(addr('track.silent'), 'c'))
        ..go(16);
      expect(rig.heard('bass'), [60]);
      expect(rig.heard('lead'), [62]);
      expect(rig.heard('silent'), isEmpty);
      expect(rig.deck('bass').originBeat, rig.deck('lead').originBeat);
    });

    test('leaves out a launch that still waited at the stop', () {
      playBassFromTen();
      rig
        ..launch('lead', 'b')
        ..players.stopAll()
        ..players.play()
        ..go(12);
      expect(rig.heard('bass'), [60]);
      expect(rig.heard('lead'), isEmpty);
    });

    test('brings back a first launch that was stopped before it was heard', () {
      rig
        ..launch('lead', 'b')
        ..players.stopAll()
        ..players.play()
        ..go(1);
      expect(rig.heard('lead'), [62]);
    });

    test('launches the selected slot when nothing played', () {
      rig.players.play();
      expect(rig.players.isPlaying.value, isFalse);
      rig
        ..players.play(selected: SlotLocation(addr('track.lead'), 'c'))
        ..go(1);
      expect(rig.heard('lead'), [64]);
    });

    test('does nothing while a track plays', () {
      playBassFromTen();
      rig.players.play(selected: SlotLocation(addr('track.lead'), 'c'));
      expect(rig.starts('lead'), isEmpty);
    });

    test('forgets the last stop at the next launch', () {
      playBassFromTen();
      rig
        ..players.stopAll()
        ..launch('lead', 'b')
        ..go(11)
        ..players.stop(
          addr('track.lead'),
          quantisation: LaunchQuantisation.none,
        )
        ..go(12)
        ..players.play()
        ..go(13);
      expect(rig.heard('bass'), isEmpty);
    });
  });

  test('the engine draws the frames while a track plays', () async {
    rig.launch('bass', 'a');
    rig.clock().beatPosition = 1;
    expect(rig.player('bass').playing, isNull);
    await waitUntilAsync(() => rig.player('bass').playing != null);
    expect(rig.player('bass').playing?.id, 'a');

    rig.clock().beatPosition = 2;
    final before = rig.player('bass').position.value;
    await waitUntilAsync(() => rig.player('bass').position.value != before);
    expect(rig.player('bass').position.value, isBeat(before + 1));
  });

  test('the coarse position moves along with the meters', () {
    rig
      ..launch('bass', 'a')
      ..go(1);
    final player = rig.player('bass');
    final start = player.coarsePosition.value;
    expect(start, player.position.value);

    rig.clock().beatPosition += 0.5;
    rig.engine.tracks.onFrame();
    expect(player.position.value, isBeat(start + 0.5));
    expect(player.coarsePosition.value, start);
    rig.engine.tracks.updateMeters();
    expect(player.coarsePosition.value, player.position.value);

    // Another clip does not begin where the last one was.
    rig.launch('bass', 'b', quantisation: LaunchQuantisation.none);
    rig.clock().beatPosition += 0.1;
    rig.engine.tracks.onFrame();
    expect(player.playing?.id, 'b');
    expect(player.coarsePosition.value, player.position.value);
  });

  test('a player says when what it shows changes', () {
    var changes = 0;
    var moves = 0;
    rig.player('bass').addListener(() => changes++);
    rig.player('bass').position.addListener(() => moves++);
    rig.launch('bass', 'a');
    expect(changes, 1);
    rig.go(1);
    expect(changes, 2);
    rig
      ..go(1.5)
      ..go(2);
    expect((changes, moves), (2, 3));
    rig.players.stop(addr('track.bass'));
    expect(changes, 3);
  });

  test('a launch skips what is not there', () {
    rig.change(
      'lead',
      TrackPlayersRig.track(domain: 'gone', slots: [TrackPlayersRig.slot('a')]),
    );
    rig.change(
      'bass',
      TrackPlayersRig.track(
        slots: [TrackPlayersRig.slot('a'), TrackPlayersRig.slot('gone')],
      ),
    );
    final missing = [
      SlotLocation(addr('track.nowhere'), 'a'),
      SlotLocation(addr('track.bass'), 'empty'),
      SlotLocation(addr('track.bass'), 'gone'),
      SlotLocation(addr('track.lead'), 'a'),
    ];
    expect(
      rig.players.launch([...missing, SlotLocation(addr('track.bass'), 'a')]),
      missing,
    );
    expect(rig.player('bass').queued?.id, 'a');
  });
}
