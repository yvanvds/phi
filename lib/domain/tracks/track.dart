import 'package:flutter/foundation.dart';

import '../project/entity_address.dart';
import '../time_domains/time_domain_seed.dart';
import 'devices/device_names.dart';
import 'devices/effect_device.dart';
import 'devices/instrument_device.dart';
import 'devices/midi_device.dart';
import 'devices/track_device.dart';
import 'track_payload.dart';
import 'track_send.dart';
import 'track_slot.dart';
import 'track_type.dart';

/// A track (design `docs/design/tracks.md` §2–§3): MIDI effects → instrument →
/// audio effects, a mixer strip, a time domain and a list of slots.
///
/// [slots] may hold `null`: an empty row. Building a track throws an
/// [ArgumentError] when two slots share an id.
class Track extends TrackPayload {
  Track({
    super.color,
    EntityAddress? domain,
    super.volume,
    super.muted,
    this.soloed = false,
    super.sends,
    Iterable<MidiDevice> midi = const [],
    this.instrument,
    super.effects,
    Iterable<TrackSlot?> slots = const [],
  }) : domain = domain ?? mainTimeDomainAddress,
       midi = List.unmodifiable(midi),
       slots = List.unmodifiable(slots) {
    DeviceNames.validate(devices);
    final ids = <String>{};
    for (final slot in this.slots) {
      if (slot != null && !ids.add(slot.id)) {
        throw ArgumentError.value(slot.id, 'slots', 'two slots share this id');
      }
    }
  }

  factory Track.fromJson(Map<String, Object?> json) {
    final domain = json['domain'] as String?;
    final instrument = json['instrument'] as Map?;
    return Track(
      color: json['color'] as String? ?? TrackPayload.defaultColor,
      domain: domain == null ? null : EntityAddress.parse(domain),
      volume: (json['volume'] as num?)?.toDouble() ?? 1.0,
      muted: json['muted'] as bool? ?? false,
      soloed: json['soloed'] as bool? ?? false,
      sends: TrackPayload.sendsFrom(json),
      midi: [
        for (final device in json['midi'] as List? ?? const [])
          MidiDevice.fromJson((device as Map).cast()),
      ],
      instrument: instrument == null
          ? null
          : InstrumentDevice.fromJson(instrument.cast()),
      effects: TrackPayload.effectsFrom(json),
      slots: [
        for (final slot in json['slots'] as List? ?? const [])
          slot == null ? null : TrackSlot.fromJson((slot as Map).cast()),
      ],
    );
  }

  /// The `domain.` whose clock the track runs on. `domain.main` by default.
  final EntityAddress domain;

  @override
  final bool soloed;

  /// The MIDI effects in order.
  final List<MidiDevice> midi;

  /// The instrument, or `null`: the track is then a plain bus.
  final InstrumentDevice? instrument;

  /// The slots, top to bottom. `null` is an empty row.
  final List<TrackSlot?> slots;

  @override
  TrackType get type => TrackType.track;

  @override
  List<TrackDevice> get devices => [...midi, ?instrument, ...effects];

  /// The slot with [id], or `null`.
  TrackSlot? slotById(String id) {
    final row = rowOf(id);
    return row < 0 ? null : slots[row];
  }

  /// The row of the slot with [id], or -1.
  int rowOf(String id) => slots.indexWhere((slot) => slot?.id == id);

  /// An id for a new slot: `s1`, `s2`, … one past the highest in use here or in
  /// [reserved]. Pass the ids that states still name for this track, so a new
  /// slot never takes over the place of a deleted one.
  String newSlotId({Iterable<String> reserved = const []}) {
    var highest = 0;
    for (final id in [...slots.map((slot) => slot?.id), ...reserved]) {
      final match = id == null ? null : _numberedId.firstMatch(id);
      final number = match == null ? 0 : int.parse(match[1]!);
      if (number > highest) highest = number;
    }
    return 's${highest + 1}';
  }

  static final RegExp _numberedId = RegExp(r'^s(\d{1,15})$');

  /// A copy with the given fields replaced. [clearInstrument] removes the
  /// instrument (a `null` [instrument] keeps it).
  @override
  Track copyWith({
    String? color,
    EntityAddress? domain,
    double? volume,
    bool? muted,
    bool? soloed,
    List<TrackSend>? sends,
    List<MidiDevice>? midi,
    InstrumentDevice? instrument,
    bool clearInstrument = false,
    List<EffectDevice>? effects,
    List<TrackSlot?>? slots,
  }) => Track(
    color: color ?? this.color,
    domain: domain ?? this.domain,
    volume: volume ?? this.volume,
    muted: muted ?? this.muted,
    soloed: soloed ?? this.soloed,
    sends: sends ?? this.sends,
    midi: midi ?? this.midi,
    instrument: clearInstrument ? null : instrument ?? this.instrument,
    effects: effects ?? this.effects,
    slots: slots ?? this.slots,
  );

  /// The domain, clips, send targets, patches and rack-condition states.
  @override
  Set<EntityAddress> get references => {
    domain,
    ...super.references,
    for (final slot in slots) ?slot?.clip,
  };

  @override
  Track withReferenceUpdated(EntityAddress from, EntityAddress to) =>
      (super.withReferenceUpdated(from, to) as Track).copyWith(
        domain: domain == from ? to : domain,
        midi: [
          for (final device in midi) device.withReferenceUpdated(from, to),
        ],
        slots: [
          for (final slot in slots)
            slot?.clip == from ? slot!.copyWith(clip: to) : slot,
        ],
      );

  @override
  Map<String, Object?> toJson() => {
    'type': type.wire,
    'color': color,
    'domain': domain.format(),
    'volume': volume,
    'muted': muted,
    'soloed': soloed,
    'sends': [for (final send in sends) send.toJson()],
    'midi': [for (final device in midi) device.toJson()],
    'instrument': instrument?.toJson(),
    'effects': [for (final effect in effects) effect.toJson()],
    'slots': [for (final slot in slots) slot?.toJson()],
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Track &&
          other.color == color &&
          other.domain == domain &&
          other.volume == volume &&
          other.muted == muted &&
          other.soloed == soloed &&
          other.instrument == instrument &&
          listEquals(other.sends, sends) &&
          listEquals(other.midi, midi) &&
          listEquals(other.effects, effects) &&
          listEquals(other.slots, slots);

  @override
  int get hashCode => Object.hash(
    color,
    domain,
    volume,
    muted,
    soloed,
    instrument,
    Object.hashAll(sends),
    Object.hashAll(midi),
    Object.hashAll(effects),
    Object.hashAll(slots),
  );
}
