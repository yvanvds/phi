import '../devices/device_section.dart';
import '../devices/effect_device.dart';
import '../devices/instrument_device.dart';
import '../devices/midi_device.dart';
import '../devices/midi_rack_device.dart';
import '../devices/track_device.dart';
import '../track.dart';
import '../track_payload.dart';
import 'rack_chain_location.dart';

/// The device line of one [payload], edited (design `docs/design/tracks.md`
/// §4). Each edit returns a new payload.
///
/// Devices are named, those inside racks included. An index counts within the
/// device's own section, or within a rack chain, and is clamped into range. A
/// device or chain that is not there, or a device that does not fit, throws an
/// [ArgumentError].
class DeviceLine {
  const DeviceLine(this.payload);

  final TrackPayload payload;

  /// Whether a device of [section] may go on this line, or in [chain] of a rack
  /// on it: only a track has MIDI effects and an instrument, and a rack chain
  /// only takes MIDI effects.
  bool accepts(DeviceSection section, {RackChainLocation? chain}) =>
      switch (section) {
        DeviceSection.midi =>
          payload is Track && (chain == null || _hasChain(chain)),
        DeviceSection.instrument => payload is Track && chain == null,
        DeviceSection.effects => chain == null,
      };

  /// Puts [device] at [index], by default last. An instrument replaces the one
  /// that is there.
  TrackPayload insert(
    TrackDevice device, {
    int? index,
    RackChainLocation? chain,
  }) {
    if (!accepts(device.section, chain: chain)) {
      throw ArgumentError.value(
        device.name,
        'device',
        'a ${device.section.name} device does not go here',
      );
    }
    final payload = this.payload;
    if (device is InstrumentDevice) {
      return (payload as Track).copyWith(instrument: device);
    }
    if (device is EffectDevice) {
      return payload.copyWith(
        effects: _inserted(payload.effects, device, index),
      );
    }
    final track = payload as Track;
    final midi = device as MidiDevice;
    if (chain == null) {
      return track.copyWith(midi: _inserted(track.midi, midi, index));
    }
    return replace(chain.rack, (found) {
      final rack = found as MidiRackDevice;
      return rack.withChains([
        for (final (i, existing) in rack.chains.indexed)
          i == chain.chain
              ? existing.copyWith(
                  devices: _inserted(existing.devices, midi, index),
                )
              : existing,
      ]);
    });
  }

  /// Takes the device called [name] out, with everything inside it.
  TrackPayload remove(String name) => replace(name, (_) => null);

  /// Moves the device called [name] to [index], counted without the device
  /// itself: among its section, or in [chain].
  TrackPayload move(String name, int index, {RackChainLocation? chain}) =>
      DeviceLine(remove(name))
          .insert(_deviceNamed(name), index: index, chain: chain);

  /// Puts what [change] makes of the device called [name] in its place; `null`
  /// removes it. The new device must be for the same section.
  TrackPayload replace(
    String name,
    TrackDevice? Function(TrackDevice device) change,
  ) {
    final changed = change(_deviceNamed(name));
    if (changed != null && changed.section != _deviceNamed(name).section) {
      throw ArgumentError.value(
        changed.name,
        'device',
        'a ${changed.section.name} device does not go here',
      );
    }
    final payload = this.payload;
    final effects = [
      for (final effect in payload.effects)
        if (effect.name != name) effect else ?(changed as EffectDevice?),
    ];
    if (payload is! Track) return payload.copyWith(effects: effects);
    final isInstrument = payload.instrument?.name == name;
    return payload.copyWith(
      midi: _replacedIn(payload.midi, name, changed),
      instrument: isInstrument ? changed as InstrumentDevice? : null,
      clearInstrument: isInstrument && changed == null,
      effects: effects,
    );
  }

  static List<MidiDevice> _replacedIn(
    List<MidiDevice> devices,
    String name,
    TrackDevice? changed,
  ) => [
    for (final device in devices)
      if (device.name == name)
        ?(changed as MidiDevice?)
      else if (device is MidiRackDevice)
        device.withChains([
          for (final chain in device.chains)
            chain.copyWith(devices: _replacedIn(chain.devices, name, changed)),
        ])
      else
        device,
  ];

  static List<T> _inserted<T>(List<T> devices, T device, int? index) =>
      [...devices]
        ..insert((index ?? devices.length).clamp(0, devices.length), device);

  bool _hasChain(RackChainLocation location) {
    final rack = payload.deviceNamed(location.rack);
    return rack is MidiRackDevice &&
        location.chain >= 0 &&
        location.chain < rack.chains.length;
  }

  TrackDevice _deviceNamed(String name) =>
      payload.deviceNamed(name) ??
      (throw ArgumentError.value(name, 'name', 'no device has this name'));
}
