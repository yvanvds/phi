import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/midi/graph/runtime_variable_condition.dart';
import 'package:phi/domain/project/app_settings/audio_settings.dart';
import 'package:phi/domain/project/project_registry.dart';
import 'package:phi/domain/synth/va_synth.dart';
import 'package:phi/domain/time_domains/time_domain.dart';
import 'package:phi/domain/tracks/devices/instrument_device.dart';
import 'package:phi/domain/tracks/devices/midi_rack_chain.dart';
import 'package:phi/domain/tracks/devices/midi_rack_device.dart';
import 'package:phi/domain/tracks/launch_quantisation.dart';

import '../../../domain/tracks/track_fixtures.dart';
import 'track_players_rig.dart';

/// Playing tracks follow what changes in the project (issue #687, design
/// `docs/design/tracks.md` §5–§6).
void main() {
  late TrackPlayersRig rig;

  setUp(() => rig = TrackPlayersRig());
  tearDown(() => rig.dispose());

  /// Starts `bass` on beat 10 of `domain.main`.
  void playBassFromTen({String slot = 'a'}) {
    rig.clock().beatPosition = 10 - 2 * TrackPlayersRig.silentLead;
    rig
      ..launch('bass', slot)
      ..go(10);
    expect(rig.player('bass').playing?.id, slot);
  }

  group('an edit is heard without a new launch:', () {
    /// What `bass` plays after [edit] and the next frame, still from beat 10.
    List<int> after(void Function() edit) {
      playBassFromTen();
      rig.go(11);
      edit();
      rig.go(11.02);
      expect(rig.deck('bass').originBeat, isBeat(10));
      return rig.heard('bass');
    }

    test('the clip', () {
      rig.add('bass', TrackPlayersRig.track());
      expect(
        after(
          () => rig.registry.updateEntityPayload(
            addr('clip.a'),
            TrackPlayersRig.clip([48, 50], bars: 2),
          ),
        ),
        [48, 50],
      );
      expect(rig.deck('bass').loopBeats, 8);
    });

    test('the slot', () {
      rig.add('bass', TrackPlayersRig.track());
      expect(
        after(
          () => rig.change(
            'bass',
            TrackPlayersRig.track(
              slots: [TrackPlayersRig.slot('a', transpose: 7, offset: 1)],
            ),
          ),
        ),
        [67],
      );
      expect(rig.deck('bass').events.single.startBeat, 3);
      expect(rig.player('bass').playing?.transpose, 7);
      expect(rig.player('bass').position.value, isBeat(2.02));
    });

    test('the devices', () {
      rig.add('bass', TrackPlayersRig.track());
      expect(
        after(
          () => rig.change(
            'bass',
            TrackPlayersRig.track(midi: [transposeDevice(12)]),
          ),
        ),
        [72],
      );
    });

    test('a runtime variable', () {
      rig.engine.runtimeVariables.define(name: 'section', values: ['a', 'b']);
      rig.add(
        'bass',
        TrackPlayersRig.track(
          midi: [
            MidiRackDevice(
              chains: [
                MidiRackChain(),
                MidiRackChain(
                  condition: const RuntimeVariableCondition(
                    name: 'section',
                    expected: 'b',
                  ),
                  devices: [transposeDevice(12)],
                ),
              ],
            ),
          ],
        ),
      );
      expect(
        after(() => rig.engine.runtimeVariables.setValue('section', 'b')),
        [60, 72],
      );
    });

    test('the instrument', () {
      rig.add('bass', TrackPlayersRig.track());
      expect(
        after(
          () => rig.change(
            'bass',
            TrackPlayersRig.track(
              instrument: InstrumentDevice.synth(const VaSynth()),
            ),
          ),
        ),
        [60],
      );
      expect(rig.deck('bass').connectedSynths, [rig.synths.last]);
    });
  });

  test('nothing is sent again while nothing changes', () {
    rig.add('bass', TrackPlayersRig.track(midi: [transposeDevice(1)]));
    playBassFromTen();
    for (var beat = 10.0; beat < 20; beat += 0.5) {
      rig.go(beat);
    }
    expect(rig.deck('bass').pushCount, 1);
  });

  test('an external instrument plays on its channel of the MIDI output', () {
    rig.add(
      'bass',
      TrackPlayersRig.track(instrument: InstrumentDevice.external(channel: 5)),
    );
    playBassFromTen();
    final transport = rig.midi.transports.single;
    expect(rig.midi.isOpen, isTrue);
    expect(transport.midiOutConnected, isTrue);
    expect(transport.events.single.channel, 4);

    rig.change('bass', TrackPlayersRig.track());
    expect(transport.midiOutConnected, isFalse);
    expect(rig.heard('bass'), [60]);
    expect(transport.events.single.channel, 0);
  });

  test('an external instrument plays on when the MIDI output changes', () {
    rig.midi.deviceNames = const ['Port A', 'Port B'];
    rig
      ..add(
        'bass',
        TrackPlayersRig.track(
          instrument: InstrumentDevice.external(channel: 5),
        ),
      )
      ..add('lead', TrackPlayersRig.track());
    playBassFromTen();
    rig
      ..launch('lead', 'a')
      ..go(14)
      ..launch('bass', 'b');
    final onOutput = rig.midi.transports.where((t) => t.midiOutConnected);
    expect(onOutput, hasLength(2), reason: 'one plays and one is queued');
    expect(rig.midi.openPort, 0);
    rig.engine.tracks.instruments.at(addr('track.bass'))!.noteOn(40);
    rig.midi.calls.clear();
    for (final transport in rig.midi.transports) {
      transport.calls.clear();
    }

    rig.engine.midi.outputPortName = 'Port B';
    // The fake throws when a port closes under a connected transport.
    expect(rig.midi.calls, [
      'sendNoteOff:4:40',
      'allNotesOff:all',
      'close',
      'open:1',
    ]);
    expect(onOutput, hasLength(2));
    for (final transport in onOutput) {
      expect(transport.calls, ['disconnectMidiOut', 'connectMidiOut']);
      expect(transport.events.single.channel, 4);
    }
    // A track on its own synth is left alone.
    expect(rig.deck('lead').calls, isEmpty);

    rig.go(18);
    expect(rig.player('bass').playing?.id, 'b');
    expect(onOutput.single.events.single.pitch, 62);
  });

  group('another domain', () {
    setUp(() {
      rig
        ..add('bass', TrackPlayersRig.track())
        ..add('pad', TrackPlayersRig.track(domain: 'waltz'));
      rig.clock('waltz').beatPosition = 100 - TrackPlayersRig.silentLead;
      rig
        ..launch('pad', 'a')
        ..go(100, domain: 'waltz');
      playBassFromTen();
      rig
        ..go(11)
        ..go(102, domain: 'waltz')
        ..change('bass', TrackPlayersRig.track(domain: 'waltz'));
    });

    test('makes a playing track launch on its next bar', () {
      expect(rig.starts('bass').single, isBeat(103));
      // One beat at 60 BPM is two at 120, less the margin.
      const stop = 13 - 2 * TrackPlayersRig.margin;
      expect(rig.deck('bass').pendingStopAt, isBeat(stop));
      expect(rig.player('bass').playing?.id, 'a');
      expect(rig.player('bass').queued?.id, 'a');

      rig
        ..go(13)
        ..go(103, domain: 'waltz');
      expect(rig.deck('bass').sharedClock, same(rig.clock('waltz')));
      expect(rig.player('bass').queued, isNull);
      expect(rig.players.gridOf(addr('domain.main')), isNull);
    });

    test('is reached on time when a tempo changes on the way', () {
      rig.clock('waltz').setTempo(120);
      rig.go(11);
      const stop = 12 - 2 * TrackPlayersRig.margin;
      expect(rig.deck('bass').pendingStopAt, isBeat(stop));
    });

    test('and back again leaves it on the bar of the first', () {
      rig.change('bass', TrackPlayersRig.track());
      expect(rig.starts('bass').single, isBeat(14));
      expect(rig.deck('bass').pendingStopAt, isBeat(14));
    });

    test('does not start a track that is stopping', () {
      rig
        ..change('bass', TrackPlayersRig.track())
        ..go(14)
        ..players.stop(addr('track.bass'))
        ..change('bass', TrackPlayersRig.track(domain: 'waltz'));
      expect(rig.starts('bass'), isEmpty);
      expect(rig.player('bass').isStopping, isTrue);
    });
  });

  test('a silent new domain takes over at once', () {
    rig.add('bass', TrackPlayersRig.track());
    playBassFromTen();
    rig.clock('waltz').beatPosition = 50;
    rig.change('bass', TrackPlayersRig.track(domain: 'waltz'));
    expect(rig.starts('bass').single, isBeat(50 + TrackPlayersRig.silentLead));
  });

  test('renaming the domain launches its tracks again, together', () {
    rig
      ..add('bass', TrackPlayersRig.track())
      ..add('lead', TrackPlayersRig.track());
    playBassFromTen();
    rig
      ..launch('lead', 'b')
      ..go(14)
      ..registry.move(addr('domain.main'), addr('domain.slow'))
      ..go(1, domain: 'slow');
    expect(rig.heard('bass'), [60]);
    expect(rig.heard('lead'), [62]);
    expect(rig.deck('bass').originBeat, rig.deck('lead').originBeat);
    expect(rig.deck('bass').sharedClock, same(rig.clock('slow')));
  });

  test('a new metre counts from the same first bar', () {
    rig.add('bass', TrackPlayersRig.track());
    playBassFromTen();
    rig
      ..registry.updateEntityPayload(
        addr('domain.main'),
        const TimeDomain(name: 'main', tempo: 120, beatsPerBar: 5),
      )
      ..go(11)
      ..launch('bass', 'b');
    expect(rig.starts('bass').single, isBeat(15));
  });

  test('a renamed track plays on', () {
    rig.add('bass', TrackPlayersRig.track());
    playBassFromTen();
    final player = rig.player('bass');
    rig.registry.move(addr('track.bass'), addr('track.sub'));
    rig.go(15);
    expect(rig.player('sub'), same(player));
    expect(player.address, addr('track.sub'));
    expect(rig.players.at(addr('track.bass')), isNull);
    expect(rig.heard('sub'), [60]);
    expect(rig.deck('sub').originBeat, isBeat(10));
    expect(rig.deck('sub').pushCount, 1);
  });

  group('what is deleted stops at once:', () {
    setUp(() {
      rig.add('bass', TrackPlayersRig.track());
      playBassFromTen();
      rig.go(11);
    });

    test('the playing slot', () {
      rig.change('bass', TrackPlayersRig.track(slots: []));
      expect(rig.heard('bass'), isEmpty);
      expect(rig.players.isPlaying.value, isFalse);
    });

    test('the clip', () {
      rig.registry.remove(addr('clip.a'));
      rig.go(11.1);
      expect(rig.heard('bass'), isEmpty);
    });

    test('the queued slot, and the playing one plays on', () {
      rig
        ..launch('bass', 'b')
        ..change(
          'bass',
          TrackPlayersRig.track(slots: [TrackPlayersRig.slot('a')]),
        );
      expect(rig.player('bass').queued, isNull);
      rig.go(15);
      expect(rig.heard('bass'), [60]);
    });

    test('the track', () {
      final transport = rig.deck('bass');
      rig.registry.remove(addr('track.bass'));
      expect(transport.isPlaying, isFalse);
      expect(transport.calls.last, 'dispose');
      expect(rig.players.isPlaying.value, isFalse);
    });
  });

  group('a slot that does not loop', () {
    test('ends by itself, after its last note', () {
      rig
        ..registry.updateEntityPayload(
          addr('clip.a'),
          TrackPlayersRig.clip([60, 62, 64, 65, 67]),
        )
        ..add(
          'bass',
          TrackPlayersRig.track(
            slots: [TrackPlayersRig.slot('a', offset: 1, loop: false)],
          ),
        );
      playBassFromTen();
      expect(rig.deck('bass').loopBeats, 0);
      rig.go(13.5);
      expect(rig.player('bass').position.value, isBeat(4.5));
      expect(rig.players.isPlaying.value, isTrue);
      rig.go(14);
      expect(rig.player('bass').playing, isNull);
      expect(rig.heard('bass'), isEmpty);
      expect(rig.players.isPlaying.value, isFalse);
    });

    test('plays its pass to the end when the loop is switched off', () {
      rig.add('bass', TrackPlayersRig.track());
      playBassFromTen();
      rig
        ..go(19)
        ..change(
          'bass',
          TrackPlayersRig.track(
            slots: [TrackPlayersRig.slot('a', loop: false)],
          ),
        );
      expect(rig.deck('bass').loopBeats, 0);
      expect(rig.deck('bass').events.single.startBeat, 8);
      expect(rig.player('bass').position.value, isBeat(1));
      rig.go(21.9);
      expect(rig.player('bass').playing, isNotNull);
      rig.go(22);
      expect(rig.player('bass').playing, isNull);
    });

    test('plays on when the loop is switched on', () {
      rig.add(
        'bass',
        TrackPlayersRig.track(slots: [TrackPlayersRig.slot('a', loop: false)]),
      );
      playBassFromTen();
      rig
        ..go(12)
        ..change(
          'bass',
          TrackPlayersRig.track(slots: [TrackPlayersRig.slot('a')]),
        )
        ..go(15);
      expect(rig.deck('bass').loopBeats, 4);
      expect(rig.player('bass').position.value, isBeat(1));
    });
  });

  group('scene agents', () {
    List<double> agents() => [
      for (final agent in rig.scene.lastAgents)
        agent.position.x.roundToDouble(),
    ];

    setUp(() {
      rig
        ..add(
          'bass',
          TrackPlayersRig.track(midi: [spawnDevice()], color: 'voice3'),
        )
        ..add('lead', TrackPlayersRig.track(midi: [spawnDevice()]));
      playBassFromTen();
      rig.launch('lead', 'b', quantisation: LaunchQuantisation.beat);
    });

    test('live as long as their notes, on every pass', () {
      expect(agents(), [60]);
      expect(rig.scene.lastAgents.single.voiceIndex, 2);
      rig.go(10.5);
      expect(agents(), [60]);
      rig.go(11);
      expect(agents(), [62]);
      rig.go(12);
      expect(agents(), isEmpty);
      rig.go(14);
      expect(agents(), [60]);
      rig.go(15);
      expect(agents(), [62]);
    });

    test('of a stopped track go, and those of the others stay', () {
      rig
        ..registry.updateEntityPayload(
          addr('clip.b'),
          TrackPlayersRig.clip([62, 64, 65, 67]),
        )
        ..go(11)
        ..go(14);
      expect(agents(), [60, 67]);
      rig.players.stop(
        addr('track.bass'),
        quantisation: LaunchQuantisation.none,
      );
      rig.go(14.5);
      expect(agents(), [67]);
      rig.players.stopAll();
      expect(agents(), isEmpty);
    });
  });

  test('an audio session restart launches what played again', () async {
    rig
      ..add('bass', TrackPlayersRig.track())
      ..add('lead', TrackPlayersRig.track());
    playBassFromTen();
    rig
      ..launch('lead', 'b')
      ..go(14)
      ..players.stop(addr('track.lead'));
    final before = rig.midi.transports.toList();

    await rig.engine.switchAudioDevice(const AudioSettings(sampleRate: 96000));
    expect(before.map((t) => t.calls.last), everyElement('dispose'));
    rig.go(1);
    expect(rig.heard('bass'), [60]);
    expect(rig.heard('lead'), isEmpty);
  });

  test('another project starts silent', () {
    rig.add('bass', TrackPlayersRig.track());
    playBassFromTen();
    final transport = rig.deck('bass');
    final other = ProjectRegistry();
    addTearDown(other.dispose);
    rig.engine.bindProject(other);
    expect(transport.isPlaying, isFalse);
    expect(rig.players.isPlaying.value, isFalse);
    expect(rig.players.at(addr('track.bass')), isNull);
  });
}
