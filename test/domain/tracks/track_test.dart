import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/fx/fx_definition.dart';
import 'package:phi/domain/fx/fx_kind.dart';
import 'package:phi/domain/synth/sine_synth.dart';
import 'package:phi/domain/tracks/devices/effect_device.dart';
import 'package:phi/domain/tracks/devices/instrument_device.dart';
import 'package:phi/domain/tracks/launch_quantisation.dart';
import 'package:phi/domain/tracks/return_track.dart';
import 'package:phi/domain/tracks/track.dart';
import 'package:phi/domain/tracks/track_group.dart';
import 'package:phi/domain/tracks/track_payload.dart';
import 'package:phi/domain/tracks/track_slot.dart';

import 'track_fixtures.dart';

void main() {
  TrackPayload reread(TrackPayload payload) => TrackPayload.fromJson(
    (jsonDecode(jsonEncode(payload)) as Map).cast<String, Object?>(),
  );

  test('a track survives JSON with nested racks and empty rows', () {
    final track = fullTrack();
    final back = reread(track);
    expect(back, track);
    expect(back.hashCode, track.hashCode);
    expect(jsonEncode(back), jsonEncode(track));
    expect((back as Track).slots.map((s) => s?.id), [
      null,
      's4',
      null,
      's2',
      null,
    ]);
  });

  test('a return and a group survive JSON', () {
    final strip = fullTrack();
    final returned = ReturnTrack(
      color: 'voice3',
      volume: 0.2,
      muted: true,
      sends: strip.sends,
      effects: strip.effects,
    );
    final group = TrackGroup(
      soloed: true,
      sends: strip.sends,
      effects: strip.effects,
    );
    expect(reread(returned), returned);
    expect(reread(group), group);
  });

  test('the JSON has the shape of the design', () {
    final json = fullTrack().toJson();
    expect(json['type'], 'track');
    expect(json['domain'], 'domain.drum');
    expect((json['slots']! as List)[1], {
      'id': 's4',
      'clip': 'clip.intro',
      'transpose': 7,
      'offset': 1.5,
      'loop': false,
      'launch': 'beat',
    });
    expect((json['midi']! as List).first, {
      'name': 'transpose',
      'kind': 'transpose',
      'active': true,
      'params': {'semitones': 3},
    });
    expect(ReturnTrack().toJson()['type'], 'return');
    expect(TrackGroup().toJson()['type'], 'group');
    expect(TrackGroup().toJson().keys, isNot(contains('slots')));
    expect(ReturnTrack().toJson().keys, isNot(contains('soloed')));
  });

  test('missing keys read as defaults', () {
    final track = TrackPayload.fromJson(const {'type': 'track'}) as Track;
    expect(track, Track());
    expect(track.domain, addr('domain.main'));
    expect(track.instrument, isNull);
    final slot = TrackSlot.fromJson(const {'id': 's1', 'clip': 'clip.a'});
    expect(slot.loop, isTrue);
    expect(slot.launch, LaunchQuantisation.bar);
  });

  test('malformed payloads throw a FormatException', () {
    for (final json in <Map<String, Object?>>[
      {},
      {'type': 'bus'},
      {
        'type': 'track',
        'slots': [
          {'id': 's1', 'clip': 'clip.a'},
          {'id': 's1', 'clip': 'clip.b'},
        ],
      },
      {
        'type': 'track',
        'slots': [
          {'id': 's1', 'clip': 'clip.a', 'launch': 'phrase'},
        ],
      },
      {
        'type': 'return',
        'effects': [
          {'name': 'play', 'kind': 'phaser'},
        ],
      },
    ]) {
      expect(
        () => TrackPayload.fromJson(json),
        throwsFormatException,
        reason: '$json',
      );
    }
  });

  test('two devices cannot share a name, inside a rack included', () {
    expect(
      () => Track(midi: [transposeDevice(1), transposeDevice(2)]),
      throwsArgumentError,
    );
    expect(
      () => Track(
        midi: [nestedRack()],
        instrument: InstrumentDevice.synth(const SineSynth(), name: 'up'),
      ),
      throwsArgumentError,
    );
  });

  test('the device line runs MIDI, instrument, effects', () {
    final track = fullTrack();
    expect(track.devices.map((d) => d.name), [
      'transpose',
      'rack',
      'keys',
      'delay',
      'patch',
    ]);
    expect(
      track.deviceNames,
      containsAll(<String>['up', 'inner', 'inversion']),
    );
    expect(track.deviceNamed('inner')!.active, isFalse);
    expect(track.deviceNamed('nope'), isNull);
  });

  test('references cover domain, sends, clips, patches and states', () {
    expect(fullTrack().references, {
      addr('domain.drum'),
      addr('track.verb'),
      addr('clip.intro'),
      addr('patch.grain'),
      addr('state.bridge'),
    });
  });

  test('repointing a reference and back restores the track', () {
    final track = fullTrack();
    for (final from in track.references) {
      final to = addr('${from.kind}.renamed');
      final moved = track.withReferenceUpdated(from, to);
      expect(moved.references, contains(to));
      expect(moved.references, isNot(contains(from)));
      expect(moved.withReferenceUpdated(to, from), track);
    }
  });

  test('copyWith can clear the instrument, and a null one keeps it', () {
    final track = fullTrack();
    expect(track.copyWith(volume: 0.1).instrument, track.instrument);
    expect(track.copyWith(clearInstrument: true).instrument, isNull);
  });

  test('a return is never soloed', () {
    expect(ReturnTrack().copyWith(soloed: true).soloed, isFalse);
  });

  test('a new slot id is past every one in use or reserved', () {
    expect(Track().newSlotId(), 's1');
    expect(fullTrack().newSlotId(), 's5');
    expect(fullTrack().newSlotId(reserved: ['s9', 'odd']), 's10');
    expect(fullTrack().rowOf('s2'), 3);
    expect(fullTrack().slotById('s2')!.clip, addr('clip.intro'));
    expect(fullTrack().slotById('s3'), isNull);
  });

  test('changing one field makes a track unequal', () {
    final track = fullTrack();
    expect(track.copyWith(volume: 0.7), isNot(track));
    expect(
      track.copyWith(
        effects: [EffectDevice(const FxDefinition(kind: FxKind.phaser))],
      ),
      isNot(track),
    );
    expect(track.copyWith(slots: const []), isNot(track));
  });
}
