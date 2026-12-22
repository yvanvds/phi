import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/midi/graph/state_match_condition.dart';
import 'package:phi/domain/midi/graph/transform_node_id.dart';
import 'package:phi/domain/midi/midi_clip.dart';
import 'package:phi/domain/midi/midi_clip_mode.dart';
import 'package:phi/domain/midi/midi_note.dart';
import 'package:phi/domain/midi/midi_transform_chain.dart';
import 'package:phi/domain/midi/transforms/domain_subscription_transform.dart';
import 'package:phi/domain/midi/transforms/transpose_transform.dart';
import 'package:phi/domain/time_domains/time_domain.dart';
import 'package:phi/domain/voice/voice_addresses.dart';
import 'package:phi/domain/voice/voice_channel_resolver.dart';
import 'package:phi/engine/bridge/transport_note.dart';
import 'package:phi/engine/state/engine_midi_controller.dart';
import 'package:phi/engine/state/state_machine_controller.dart';

import '../test_doubles/fake_midi_gateway.dart';
import '../test_doubles/fake_midi_transport.dart';

/// A 2-bar clip (8 beats) with three notes at known positions, no overlap.
MidiTransformChain _twoBarChain() => MidiTransformChain(
  source: MidiClip(
    bars: 2,
    notes: const [
      MidiNote(pitch: 60, start: 0.0, duration: 1.0, velocity: 1.0),
      MidiNote(pitch: 64, start: 2.0, duration: 0.5, velocity: 0.5),
      MidiNote(pitch: 67, start: 4.0, duration: 2.0, velocity: 0.8),
    ],
  ),
);

/// The transport the controller minted, or a failure if it never played.
FakeMidiTransport transportOf(FakeMidiGateway gateway) {
  final t = gateway.transport;
  expect(t, isNotNull, reason: 'the controller should have minted a transport');
  return t!;
}

/// A compact `(channel, pitch, start, duration, velocity)` view of the pushed
/// events, for order-sensitive assertions.
List<(int, int, double, double, double)> shapeOf(List<TransportNote> events) =>
    [
      for (final e in events)
        (e.channel, e.pitch, e.startBeat, e.durationBeats, e.velocity),
    ];

void main() {
  group('EngineMidiController — push contract (#101)', () {
    test('play pushes the whole clip as a flattened event list + loop', () {
      fakeAsync((async) {
        final gateway = FakeMidiGateway();
        final controller = EngineMidiController(
          chain: _twoBarChain(),
          gateway: gateway,
        );

        controller.play();
        async.elapse(const Duration(milliseconds: 100));

        // The port opened and a transport was minted, then the events pushed.
        expect(gateway.calls, contains('open:0'));
        final transport = transportOf(gateway);
        expect(transport.isPlaying, isTrue);
        expect(transport.loopBeats, 8);
        expect(shapeOf(transport.events), [
          (0, 60, 0.0, 1.0, 1.0),
          (0, 64, 2.0, 0.5, 0.5),
          (0, 67, 4.0, 2.0, 0.8),
        ]);

        controller.stop();
        controller.dispose();
      });
    });

    test('the whole clip is pushed once — the engine owns looping', () {
      fakeAsync((async) {
        final gateway = FakeMidiGateway();
        final controller = EngineMidiController(
          chain: _twoBarChain(),
          gateway: gateway,
        );

        controller.play();
        // Elapse well past the 8-beat loop. A static clip must not re-push —
        // the engine loops the single pushed buffer, Dart doesn't re-dispatch.
        async.elapse(const Duration(milliseconds: 5000));
        controller.stop();

        final transport = transportOf(gateway);
        expect(transport.pushCount, 1);
        expect(transport.loopBeats, 8);
      });
    });

    test('advances the playhead while playing and rewinds on stop', () {
      fakeAsync((async) {
        final gateway = FakeMidiGateway();
        final controller = EngineMidiController(
          chain: _twoBarChain(),
          gateway: gateway,
        );

        expect(controller.playhead.value, 0);
        controller.play();
        async.elapse(const Duration(seconds: 1)); // 2 beats in
        expect(controller.isPlaying, isTrue);
        expect(controller.playhead.value, greaterThan(0));

        controller.stop();
        expect(controller.isPlaying, isFalse);
        expect(controller.playhead.value, 0);

        controller.dispose();
      });
    });

    test('work for the next tick runs in it, or at once without a ticker', () {
      fakeAsync((async) {
        final controller = EngineMidiController(
          chain: _twoBarChain(),
          gateway: FakeMidiGateway(),
        );
        final seen = <double>[];
        void look() => seen.add(controller.playhead.value);

        controller.atNextTick(look);
        expect(seen, [0]);

        controller.play();
        async.elapse(const Duration(milliseconds: 20));
        controller
          ..atNextTick(look)
          ..atNextTick(look);
        expect(seen, hasLength(1));
        async.elapse(const Duration(milliseconds: 16));
        // Once, after the playhead moved. And not again in the tick after it.
        expect(seen, [0, controller.playhead.value]);
        async.elapse(const Duration(milliseconds: 16));
        expect(seen, hasLength(2));

        // What was waiting when the ticker stopped does not hold up what follows.
        controller
          ..atNextTick(look)
          ..stop()
          ..atNextTick(look);
        expect(seen, hasLength(3));
        controller.dispose();
      });
    });

    test('stop stops the transport and sends allNotesOff', () {
      fakeAsync((async) {
        final gateway = FakeMidiGateway();
        final controller = EngineMidiController(
          chain: _twoBarChain(),
          gateway: gateway,
        );

        controller.play();
        async.elapse(const Duration(milliseconds: 400));
        final transport = transportOf(gateway);
        controller.stop();

        expect(transport.isPlaying, isFalse);
        expect(transport.calls, contains('stop'));
        expect(gateway.calls, contains('allNotesOff:all'));

        controller.dispose();
      });
    });

    test('pushes the transformed output, not the raw source', () {
      fakeAsync((async) {
        final gateway = FakeMidiGateway();
        final controller = EngineMidiController(
          chain: MidiTransformChain(
            source: MidiClip(
              bars: 1,
              notes: const [
                MidiNote(pitch: 60, start: 0.0, duration: 1.0, velocity: 1.0),
              ],
            ),
            transforms: const [TransposeTransform(semitones: 7, label: '+7')],
          ),
          gateway: gateway,
        );

        controller.play();
        async.elapse(const Duration(milliseconds: 100));
        controller.stop();

        final transport = transportOf(gateway);
        // Transposed +7: pitch 60 pushes as 67, never the raw 60.
        expect(transport.events.map((e) => e.pitch), [67]);

        controller.dispose();
      });
    });

    test('re-pushes on a clip edit made while playing', () {
      fakeAsync((async) {
        final gateway = FakeMidiGateway();
        final controller = EngineMidiController(
          chain: _twoBarChain(),
          gateway: gateway,
        );

        controller.play();
        async.elapse(const Duration(milliseconds: 100));
        final transport = transportOf(gateway);
        expect(transport.pushCount, 1);
        expect(transport.events.any((e) => e.pitch == 72), isFalse);

        // Author a new note through the *same* editor the surface uses.
        controller.editor.addNote(
          const MidiNote(pitch: 72, start: 5.0, duration: 0.5, velocity: 1.0),
        );
        // One tick later the memoised output changed instance → a re-push.
        async.elapse(const Duration(milliseconds: 20));

        expect(transport.pushCount, 2);
        expect(transport.events.any((e) => e.pitch == 72), isTrue);
        controller.stop();
        controller.dispose();
      });
    });

    test('microtonal mode carries the leftover cents as bend event data', () {
      fakeAsync((async) {
        final gateway = FakeMidiGateway();
        final controller = EngineMidiController(
          chain: MidiTransformChain(
            source: MidiClip(
              bars: 1,
              notes: const [
                // 60.25 = a quarter-of-a-semitone (25 cents) above C4.
                MidiNote(
                  pitch: 60.25,
                  start: 0.0,
                  duration: 1.0,
                  velocity: 1.0,
                ),
              ],
            ),
          ),
          gateway: gateway,
          microtonal: true,
        );

        controller.play();
        async.elapse(const Duration(milliseconds: 100));
        controller.stop();

        final event = transportOf(gateway).events.single;
        // Plays on the rounded semitone (60); 25 cents / 200 (±2-semitone
        // range) = 0.125 of full deflection, carried as normalised bend.
        expect(event.pitch, 60);
        expect(event.pitchBend, closeTo(0.125, 1e-9));

        controller.dispose();
      });
    });

    test('without microtonal mode a fractional pitch rounds, no bend', () {
      fakeAsync((async) {
        final gateway = FakeMidiGateway();
        final controller = EngineMidiController(
          chain: MidiTransformChain(
            source: MidiClip(
              bars: 1,
              notes: const [
                MidiNote(
                  pitch: 60.25,
                  start: 0.0,
                  duration: 1.0,
                  velocity: 1.0,
                ),
              ],
            ),
          ),
          gateway: gateway, // microtonal defaults to false
        );

        controller.play();
        async.elapse(const Duration(milliseconds: 100));
        controller.stop();

        final event = transportOf(gateway).events.single;
        expect(event.pitch, 60);
        expect(event.pitchBend, 0.0);

        controller.dispose();
      });
    });

    test('toggling microtonal while playing re-pushes with the new bend', () {
      fakeAsync((async) {
        final gateway = FakeMidiGateway();
        final controller = EngineMidiController(
          chain: MidiTransformChain(
            source: MidiClip(
              bars: 1,
              notes: const [
                MidiNote(
                  pitch: 60.25,
                  start: 0.0,
                  duration: 1.0,
                  velocity: 1.0,
                ),
              ],
            ),
          ),
          gateway: gateway,
        );

        controller.play();
        async.elapse(const Duration(milliseconds: 40));
        final transport = transportOf(gateway);
        expect(transport.events.single.pitchBend, 0.0);
        final pushesBefore = transport.pushCount;

        controller.microtonal = true;
        expect(transport.pushCount, pushesBefore + 1);
        expect(transport.events.single.pitchBend, closeTo(0.125, 1e-9));

        controller.stop();
        controller.dispose();
      });
    });

    test('bpm setter ignores non-positive values and ramps the clock', () {
      fakeAsync((async) {
        final gateway = FakeMidiGateway();
        final controller = EngineMidiController(
          chain: _twoBarChain(),
          gateway: gateway,
          bpm: 90,
        );
        controller.bpm = 0;
        expect(controller.bpm, 90);
        controller.bpm = -10;
        expect(controller.bpm, 90);
        controller.bpm = 140;
        expect(controller.bpm, 140);

        controller.play();
        async.elapse(const Duration(milliseconds: 20));
        controller.bpm = 100;
        expect(transportOf(gateway).tempo, 100);

        controller.stop();
        controller.dispose();
      });
    });

    test('pushes even when no output device is present', () {
      fakeAsync((async) {
        final gateway = FakeMidiGateway()..deviceNames = const [];
        final controller = EngineMidiController(
          chain: _twoBarChain(),
          gateway: gateway,
        );

        controller.play();
        async.elapse(const Duration(milliseconds: 100));
        controller.stop();

        // No port opened, but the transport still received the clip — a real
        // gateway would simply have no external sink to route to.
        expect(gateway.calls, isNot(contains('open:0')));
        expect(transportOf(gateway).events, isNotEmpty);

        controller.dispose();
      });
    });
  });

  group('EngineMidiController — graph-mode playback (#77)', () {
    // A 1-bar clip (4 beats) with a single note at beat 0.
    MidiTransformChain oneNoteChain() => MidiTransformChain(
      source: MidiClip(
        bars: 1,
        notes: const [
          MidiNote(pitch: 60, start: 0.0, duration: 1.0, velocity: 1.0),
        ],
      ),
    );

    test('graph mode pushes the graph output, not the linear chain', () {
      fakeAsync((async) {
        final gateway = FakeMidiGateway();
        final controller = EngineMidiController(
          chain: oneNoteChain(), // no chain transforms → chain output is 60
          gateway: gateway,
        );

        // Author a +7 node in the graph and switch the clip to graph mode: now
        // playback must follow the graph (67), never the linear chain (60).
        final graph = controller.graphController;
        final node = graph.addNodeAt(
          const TransposeTransform(semitones: 7, label: '+7'),
          const Offset(200, 240),
        );
        graph.connect(TransformNodeId.source, node.id);
        graph.mode = MidiClipMode.graph;

        controller.play();
        async.elapse(const Duration(milliseconds: 100));
        controller.stop();

        expect(transportOf(gateway).events.map((e) => e.pitch), [67]);

        controller.dispose();
      });
    });

    test('a state-guarded branch re-pushes as the state flips', () {
      fakeAsync((async) {
        // Two states so `break` is *not* the auto-seeded live one — `main`
        // goes live as the first `state.` entity, `break` stays dormant.
        final stateMachine = StateMachineController();
        stateMachine.addState(name: 'main', position: Offset.zero);
        final brk = stateMachine.addState(
          name: 'break',
          position: const Offset(200, 0),
        );
        final gateway = FakeMidiGateway();
        final controller = EngineMidiController(
          chain: oneNoteChain(),
          gateway: gateway,
          stateMachine: stateMachine,
        );

        // Baseline spine: source → +0 (unconditional), always terminal → 60.
        // Branch: source → +12 guarded by `break`, a second terminal that only
        // carries notes while `break` is live → adds 72 to the union.
        final graph = controller.graphController;
        final base = graph.addNodeAt(
          const TransposeTransform(semitones: 0, label: 'base'),
          const Offset(200, 200),
        );
        graph.connect(TransformNodeId.source, base.id);
        final branch = graph.addNodeAt(
          const TransposeTransform(semitones: 12, label: 'branch · +12'),
          const Offset(200, 360),
        );
        // Guard on the state's entity address — what the canvas picker
        // authors since issue #240.
        graph.connect(
          TransformNodeId.source,
          branch.id,
          condition: StateMatchCondition(brk),
        );
        graph.mode = MidiClipMode.graph;

        // `main` live, not `break`: the branch is closed → only 60 is pushed.
        controller.play();
        async.elapse(const Duration(milliseconds: 40));
        final transport = transportOf(gateway);
        expect(transport.events.map((e) => e.pitch), [60]);

        // Go live on `break` → the branch opens; the next tick re-evaluates,
        // sees a fresh output instance, and re-pushes 72 alongside 60.
        stateMachine.setLive(brk);
        async.elapse(const Duration(milliseconds: 40));
        controller.stop();

        expect(transport.events.map((e) => e.pitch), containsAll([60, 72]));

        controller.dispose();
        stateMachine.dispose();
      });
    });
  });

  group('EngineMidiController — subscription-as-clock-binding (#102)', () {
    const drum = TimeDomain(name: 'drum', tempo: 124);

    // A 1-bar clip subscribed to the `drum` domain (124 BPM) via an active
    // DomainSubscriptionTransform. Session tempo stays at the 120 default.
    MidiTransformChain subscribedChain() => MidiTransformChain(
      source: MidiClip(
        bars: 1,
        notes: const [
          MidiNote(pitch: 60, start: 0.0, duration: 1.0, velocity: 1.0),
          MidiNote(pitch: 64, start: 2.0, duration: 0.5, velocity: 0.6),
        ],
      ),
      transforms: const [
        DomainSubscriptionTransform(
          domainName: 'drum',
          label: 'domain · drum @ 124',
          domain: drum,
        ),
      ],
    );

    test('an active subscription binds the clock to the domain tempo', () {
      fakeAsync((async) {
        final gateway = FakeMidiGateway();
        final controller = EngineMidiController(
          chain: subscribedChain(),
          gateway: gateway,
          bpm: 120,
        );

        controller.play();
        async.elapse(const Duration(milliseconds: 40));

        // The transport clock runs at the domain's 124, not the session 120.
        expect(transportOf(gateway).tempo, 124);

        controller.stop();
        controller.dispose();
      });
    });

    test('the subscription does not rewrite pushed note times', () {
      fakeAsync((async) {
        final gateway = FakeMidiGateway();
        final controller = EngineMidiController(
          chain: subscribedChain(),
          gateway: gateway,
        );

        controller.play();
        async.elapse(const Duration(milliseconds: 40));

        // Beats pass through unchanged — tempo lives in the clock, not the data.
        expect(shapeOf(transportOf(gateway).events), const [
          (0, 60, 0.0, 1.0, 1.0),
          (0, 64, 2.0, 0.5, 0.6),
        ]);

        controller.stop();
        controller.dispose();
      });
    });

    test('toggling the chip off rebinds the clock to the session tempo', () {
      fakeAsync((async) {
        final gateway = FakeMidiGateway();
        final chain = subscribedChain();
        final controller = EngineMidiController(
          chain: chain,
          gateway: gateway,
          bpm: 120,
        );

        controller.play();
        async.elapse(const Duration(milliseconds: 40));
        final transport = transportOf(gateway);
        expect(transport.tempo, 124);
        final beforeToggle = shapeOf(transport.events);

        // Toggle the subscription off — the next tick re-binds the clock.
        chain.setActiveAt(0, false);
        async.elapse(const Duration(milliseconds: 40));

        // Clock falls back to the session tempo; the note times never moved.
        expect(transport.tempo, 120);
        expect(shapeOf(transport.events), beforeToggle);

        controller.stop();
        controller.dispose();
      });
    });

    test('a session bpm change while subscribed leaves the clock on the '
        'domain tempo', () {
      fakeAsync((async) {
        final gateway = FakeMidiGateway();
        final controller = EngineMidiController(
          chain: subscribedChain(),
          gateway: gateway,
          bpm: 120,
        );

        controller.play();
        async.elapse(const Duration(milliseconds: 40));
        expect(transportOf(gateway).tempo, 124);

        // Nudging the session tempo must not disturb a domain-bound clip: its
        // clock follows the domain, not the session (polytemporal independence).
        controller.bpm = 90;
        async.elapse(const Duration(milliseconds: 40));
        expect(transportOf(gateway).tempo, 124);

        controller.stop();
        controller.dispose();
      });
    });
  });

  group('EngineMidiController — tempo-source seam (#104)', () {
    test('a resting fader leaves the clock on the base tempo', () {
      fakeAsync((async) {
        final gateway = FakeMidiGateway();
        final controller = EngineMidiController(
          chain: _twoBarChain(),
          gateway: gateway,
          bpm: 120,
        );

        controller.play();
        async.elapse(const Duration(milliseconds: 40));
        // Fader at rest → the seam is the identity, clock plays the base 120.
        expect(controller.tempoFader.position, 0);
        expect(transportOf(gateway).tempo, 120);

        controller.stop();
        controller.dispose();
      });
    });

    test('bending the fader ramps the clock without re-pushing notes', () {
      fakeAsync((async) {
        final gateway = FakeMidiGateway();
        final controller = EngineMidiController(
          chain: _twoBarChain(),
          gateway: gateway,
          bpm: 120,
        );

        controller.play();
        async.elapse(const Duration(milliseconds: 40));
        final transport = transportOf(gateway);
        expect(transport.tempo, 120);
        final startsBefore = shapeOf(transport.events);
        final pushesBefore = transport.pushCount;

        // Pull the fader up: +0.5 of a ±40 BPM span → +20 BPM.
        controller.tempoFader.position = 0.5;
        async.elapse(const Duration(milliseconds: 40));
        expect(transport.tempo, 140);

        // Pull it down past centre: -0.25 → -10 BPM off the base.
        controller.tempoFader.position = -0.25;
        async.elapse(const Duration(milliseconds: 40));
        expect(transport.tempo, 110);

        // Tempo lives in the clock: bending it never re-pushed the note list.
        expect(transport.pushCount, pushesBefore);
        expect(shapeOf(transport.events), startsBefore);

        controller.stop();
        controller.dispose();
      });
    });

    test('the fader bends on top of a subscription-bound clock', () {
      fakeAsync((async) {
        const drum = TimeDomain(name: 'drum', tempo: 124);
        final gateway = FakeMidiGateway();
        final controller = EngineMidiController(
          chain: MidiTransformChain(
            source: MidiClip(
              bars: 1,
              notes: const [
                MidiNote(pitch: 60, start: 0.0, duration: 1.0, velocity: 1.0),
              ],
            ),
            transforms: const [
              DomainSubscriptionTransform(
                domainName: 'drum',
                label: 'domain · drum @ 124',
                domain: drum,
              ),
            ],
          ),
          gateway: gateway,
          bpm: 120,
        );

        controller.play();
        async.elapse(const Duration(milliseconds: 40));
        // Base is the domain's 124, not the session's 120.
        expect(transportOf(gateway).tempo, 124);

        // The fader bends the *domain-bound* base: 124 + 20 = 144.
        controller.tempoFader.position = 0.5;
        async.elapse(const Duration(milliseconds: 40));
        expect(transportOf(gateway).tempo, 144);

        controller.stop();
        controller.dispose();
      });
    });

    test('a hard-down bend floors the clock at a positive tempo', () {
      fakeAsync((async) {
        final gateway = FakeMidiGateway();
        final controller = EngineMidiController(
          chain: _twoBarChain(),
          gateway: gateway,
          bpm: 30, // small base so a full -40 bend would go negative
        );

        controller.play();
        async.elapse(const Duration(milliseconds: 40));
        controller.tempoFader.position = -1; // -40 BPM off a 30 base
        async.elapse(const Duration(milliseconds: 40));
        expect(transportOf(gateway).tempo, greaterThan(0));

        controller.stop();
        controller.dispose();
      });
    });
  });

  group('EngineMidiController — output port by name (#151)', () {
    test('a null port name opens the first port (the default)', () {
      fakeAsync((async) {
        final gateway = FakeMidiGateway()
          ..deviceNames = const ['Port A', 'Port B'];
        final controller = EngineMidiController(
          chain: _twoBarChain(),
          gateway: gateway,
        );

        controller.play();
        async.elapse(const Duration(milliseconds: 20));
        expect(gateway.calls, contains('open:0'));

        controller.stop();
        controller.dispose();
      });
    });

    test('a chosen port name resolves to its current index', () {
      fakeAsync((async) {
        final gateway = FakeMidiGateway()
          ..deviceNames = const ['Port A', 'loopMIDI', 'Port C'];
        final controller = EngineMidiController(
          chain: _twoBarChain(),
          gateway: gateway,
          outputPortName: 'loopMIDI',
        );

        controller.play();
        async.elapse(const Duration(milliseconds: 20));
        // loopMIDI is at index 1, so that's the port opened — not the old 0.
        expect(gateway.calls, contains('open:1'));
        expect(gateway.calls, isNot(contains('open:0')));

        controller.stop();
        controller.dispose();
      });
    });

    test('the chosen name re-resolves after a replug reorders the ports', () {
      fakeAsync((async) {
        // Before: loopMIDI at index 1.
        final gateway = FakeMidiGateway()
          ..deviceNames = const ['Port A', 'loopMIDI'];
        final controller = EngineMidiController(
          chain: _twoBarChain(),
          gateway: gateway,
          outputPortName: 'loopMIDI',
        );

        controller.play();
        async.elapse(const Duration(milliseconds: 20));
        expect(gateway.calls, contains('open:1'));
        controller.stop();
        // A replug reindexes the ports: loopMIDI is now at index 2.
        gateway
          ..deviceNames = const ['New Thing', 'Port A', 'loopMIDI']
          ..close();

        controller.play();
        async.elapse(const Duration(milliseconds: 20));
        // Resolved afresh to the new index — the stored name still works.
        expect(gateway.calls, contains('open:2'));

        controller.stop();
        controller.dispose();
      });
    });

    test('a name that matches no visible port opens nothing', () {
      fakeAsync((async) {
        final gateway = FakeMidiGateway()
          ..deviceNames = const ['Port A', 'Port B'];
        final controller = EngineMidiController(
          chain: _twoBarChain(),
          gateway: gateway,
          outputPortName: 'Ghost Port',
        );

        controller.play();
        async.elapse(const Duration(milliseconds: 20));
        expect(gateway.calls.where((c) => c.startsWith('open:')), isEmpty);

        controller.stop();
        controller.dispose();
      });
    });

    test('setting the port name while idle-open re-opens the resolved port', () {
      fakeAsync((async) {
        final gateway = FakeMidiGateway()
          ..deviceNames = const ['Port A', 'loopMIDI'];
        final controller = EngineMidiController(
          chain: _twoBarChain(),
          gateway: gateway,
        );

        controller.play();
        async.elapse(const Duration(milliseconds: 20));
        controller.stop(); // port stays open after stop
        expect(gateway.isOpen, isTrue);

        controller.outputPortName = 'loopMIDI';
        // The open port is re-resolved to index 1 at once (idle, not playing).
        expect(gateway.openPort, 1);

        controller.dispose();
      });
    });

    group('while a session plays on the port (#715)', () {
      late FakeMidiGateway gateway;
      late EngineMidiController controller;

      setUp(() {
        gateway = FakeMidiGateway()..deviceNames = const ['Port A', 'loopMIDI'];
        controller = EngineMidiController(
          chain: _twoBarChain(),
          gateway: gateway,
          voiceResolver: const VoiceChannelResolver(
            externalChannels: {VoiceAddresses.defaultVoice: 1},
          ),
        );
        // FakeMidiGateway throws when a port closes under a connected transport.
        addTearDown(() {
          controller
            ..stop()
            ..dispose();
          return gateway.dispose();
        });
      });

      test('the new port opens at once, and the session plays on there', () {
        controller.play();
        final transport = transportOf(gateway);
        gateway.calls.clear();
        transport.calls.clear();

        controller.outputPortName = 'loopMIDI';
        expect(gateway.calls, ['allNotesOff:all', 'close', 'open:1']);
        expect(transport.calls, ['disconnectMidiOut', 'connectMidiOut']);
        expect(transport.isPlaying, isTrue);
      });

      test('a paused session goes on there too', () {
        controller
          ..play()
          ..pause()
          ..outputPortName = 'loopMIDI';
        expect(gateway.openPort, 1);
        controller.resume();
        expect(transportOf(gateway).midiOutConnected, isTrue);
      });

      test('a name that matches no port closes the old one', () {
        controller
          ..play()
          ..outputPortName = 'Ghost Port';
        expect(gateway.isOpen, isFalse);

        controller.outputPortName = 'loopMIDI';
        expect(gateway.openPort, 1);
        expect(transportOf(gateway).midiOutConnected, isTrue);
      });
    });

    test('setting the port name before anything played opens nothing', () {
      final gateway = FakeMidiGateway();
      final controller = EngineMidiController(
        chain: _twoBarChain(),
        gateway: gateway,
      )..outputPortName = 'Fake MIDI Out';
      expect(gateway.isOpen, isFalse);
      controller.dispose();
    });
  });
}
