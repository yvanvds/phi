import 'dart:async';
import 'dart:io';

import 'package:yse/yse.dart';

import '../../domain/project/app_settings/speaker_layout.dart';
import 'audio_device_descriptor.dart';
import 'audio_device_exception.dart';
import 'audio_device_state.dart';
import 'bus_tap.dart' show BusTap;
import 'real_bus_tap.dart';
import 'real_materialised_synth.dart' show MixBusResolver;
import 'yse_gateway.dart';

/// Production [YseGateway] that forwards every call to `System.instance`.
///
/// Requires the engine library (`libyse.dll` on Windows, `libyse.so` on Linux)
/// discoverable at runtime — bundled with the executable by the `yse` build
/// hook, or pointed at by the `YSE_DLL_PATH` environment variable. See
/// README.md.
class RealYseGateway implements YseGateway {
  System? _sys;
  final List<MidiIn> _midiInputs = [];
  final List<StreamSubscription<MidiInParsedMessage>> _midiSubs = [];
  final StreamController<void> _midiActivity =
      StreamController<void>.broadcast();
  final Map<int, Channel> _channels = {};
  int _nextChannelId = 1;

  /// Whether an engine session is running — set by [initOffline], cleared by
  /// [close]. The master channel's native implementation (`pimpl`) exists only
  /// inside a session: `System::close()` destroys it and nulls `pimpl`, and
  /// before the first init there is none. A write to `Channel.master` outside a
  /// session is therefore a native null dereference, not a no-op — neither the
  /// wrapper nor the C shim checks `pimpl` (issue #421).
  bool _sessionOpen = false;

  System get _system => _sys ??= System.instance;

  @override
  bool refreshDevices() {
    try {
      return _system.refreshDevices();
    } on YseException {
      // Only an unexpected engine error throws; for Phi it means the same as an
      // unreachable backend — nothing listed, nothing to open.
      return false;
    }
  }

  @override
  int get requestedSampleRate => _system.requestedSampleRate;

  @override
  set requestedSampleRate(int hz) => _system.requestedSampleRate = hz;

  @override
  double get sessionSampleRate => _system.sessionSampleRate;

  @override
  void initOffline() {
    _system.initOffline();
    _sessionOpen = true;
    _openMidiInputs();
  }

  @override
  void close() {
    // Cleared first: from here on the master channel's implementation is being
    // torn down, so no master write may reach it.
    _sessionOpen = false;
    _closeMidiInputs();
    _destroyAllChannels();
    _system.close();
  }

  /// Gated on the same session flag as the master writes (issue #421), so a
  /// subscribe on a closed engine never reaches `yse_bus_tap_create`.
  @override
  late final BusTap busTap = RealBusTap(sessionOpen: () => _sessionOpen);

  @override
  String get engineVersion => System.version;

  @override
  String? get libraryPath {
    final path = Platform.environment['YSE_DLL_PATH'];
    return (path != null && path.isNotEmpty) ? path : null;
  }

  @override
  void startUpdateTimer([
    Duration interval = const Duration(milliseconds: 16),
  ]) {
    _system.startUpdateTimer(interval);
  }

  @override
  double get cpuLoad => _system.cpuLoad;

  @override
  int get deviceStallTicks => _system.missedCallbacks;

  @override
  set audioTest(bool on) => _system.audioTest = on;

  @override
  double get masterVolume => Channel.master.volume;

  /// A no-op outside a session (issue #421). The master channel is the one
  /// handle that outlives [close] — per-channel writes resolve through
  /// `_channels`, which [close] empties — so this guard has to live here rather
  /// than in a caller: `Channel.master.volume =` on a closed engine reaches
  /// `pimpl->sendMessage()` with `pimpl == nullptr`.
  ///
  /// Nothing is cached for the next session: the fresh implementation `init`
  /// creates is born at unity regardless, so the caller re-asserts its gain
  /// after a start (issue #402).
  @override
  set masterVolume(double value) {
    if (!_sessionOpen) return;
    Channel.master.volume = value;
  }

  @override
  double get masterPeak => Channel.master.peakLinearPost();

  @override
  double get activeSampleRate => _system.activeSampleRate;

  @override
  int get activeBufferSize => _system.activeBufferSize;

  @override
  int get activeOutputLatency => _system.activeOutputLatency;

  @override
  List<AudioDeviceDescriptor> audioDevices() => [
    for (final device in _system.devices) _describe(device),
  ];

  @override
  AudioDeviceDescriptor? defaultAudioDevice() {
    final device = _defaultDevice();
    return device == null ? null : _describe(device);
  }

  @override
  void closeAudioDevice() => _system.closeCurrentDevice();

  /// The FFI-free descriptor for an engine [Device] (design §4).
  AudioDeviceDescriptor _describe(Device device) => AudioDeviceDescriptor(
    name: device.name,
    hostName: device.hostName,
    inputChannelNames: device.inputChannelNames,
    outputChannelNames: device.outputChannelNames,
    sampleRates: device.sampleRates,
    bufferSizes: device.bufferSizes,
    defaultBufferSize: device.defaultBufferSize,
    outputLatency: device.outputLatency,
    inputLatency: device.inputLatency,
  );

  @override
  void openAudioDevice(
    AudioDeviceDescriptor? descriptor, {
    double? rate,
    int? buffer,
    SpeakerLayout layout = SpeakerLayout.auto,
  }) {
    // Resolve the target by name + host rather than by index, because indices
    // are only meaningful within the run that enumerated them: a stored choice
    // has to find its device again in a *new* process, where the hardware may
    // well have been replugged and renumbered (design §3).
    //
    // The list is the engine's last enumeration, not a view of the machine: it
    // cannot be rescanned while a stream is open (issues #412, #445). So this
    // can resolve an interface that was unplugged since, and the `openDevice`
    // below is what fails — the way Phi finds out a device went away.
    //
    // A null descriptor means the platform default.
    final device = descriptor == null
        ? _defaultDevice()
        : _findDevice(descriptor.name, descriptor.hostName);
    if (device == null) {
      throw AudioDeviceException(
        descriptor == null
            ? 'no platform-default audio device is available'
            : 'no audio device named "${descriptor.name}" on '
                  '"${descriptor.hostName}" is available',
      );
    }
    // No `setup.sampleRate`: since yse 0.2.0 it cannot change the locked
    // session rate — the stream opens at `sessionSampleRate` regardless, and a
    // differing value only logs a warning (issue #443). [rate] reaches the
    // device through `requestedSampleRate` on the next session instead.
    final setup = DeviceSetup()..output = device;
    if (buffer != null) setup.bufferSize = buffer;
    try {
      _system.closeCurrentDevice();
      // Since yse 0.2.0 a refused open — a device that cannot run the session
      // rate, an unusable target, a PortAudio error — throws `YseException`.
      // libYSE 2.4 returned `YSE_OK` and only logged it (dart-yse #52), which
      // is why this used to read `activeSampleRate` back and treat a zero as a
      // refusal; the real-engine contract test now proves the throw (#445).
      _system.openDevice(setup, layout: _channelType(layout));
    } on YseException catch (e) {
      // Keep the FFI exception type inside the bridge (project boundary): the
      // caller only ever sees the bridge-level failure.
      throw AudioDeviceException(
        'engine failed to open "${device.name}" on "${device.hostName}": '
        '${e.message}',
      );
    } finally {
      setup.dispose();
    }
  }

  @override
  AudioDeviceState activeAudioState() => AudioDeviceState(
    sampleRate: _system.activeSampleRate,
    bufferSize: _system.activeBufferSize,
    outputLatency: _system.activeOutputLatency,
  );

  @override
  void setAutoReconnect({required bool on, int delayMs = 1000}) =>
      _system.setAutoReconnect(on: on, delayMs: delayMs);

  /// The engine [Device] matching [name] + [hostName] in the last enumeration,
  /// or `null` when none does.
  ///
  /// `null` does **not** mean unplugged, nor does a match mean present: the
  /// list is only as fresh as the last [refreshDevices] (issues #412,
  /// #445). An interface pulled out since still matches — only the open that
  /// follows fails — and one plugged in since is missing until a refresh.
  Device? _findDevice(String name, String hostName) {
    for (final device in _system.devices) {
      if (device.name == name && device.hostName == hostName) return device;
    }
    return null;
  }

  /// The platform-default output device, resolved by the engine's reported
  /// default name + host, or `null` when it can't be found.
  Device? _defaultDevice() =>
      _findDevice(_system.defaultDevice, _system.defaultHost);

  /// Maps the domain-owned [SpeakerLayout] to yse's `ChannelType`. The mapping
  /// stays here in the bridge so the domain never imports `package:yse`
  /// (design §7).
  ChannelType _channelType(SpeakerLayout layout) => switch (layout) {
    SpeakerLayout.auto => ChannelType.auto,
    SpeakerLayout.mono => ChannelType.mono,
    SpeakerLayout.stereo => ChannelType.stereo,
    SpeakerLayout.quad => ChannelType.quad,
    SpeakerLayout.surround51 => ChannelType.surround51,
    SpeakerLayout.surround51Side => ChannelType.surround51Side,
    SpeakerLayout.surround61 => ChannelType.surround61,
    SpeakerLayout.surround71 => ChannelType.surround71,
  };

  @override
  Stream<void> get midiActivity => _midiActivity.stream;

  @override
  int createChannel(String name, {int? parentId, int sendSlots = 4}) {
    final id = _nextChannelId++;
    _channels[id] = Channel.createWithSends(
      name,
      parent: _parentOf(parentId),
      sendSlots: sendSlots,
    );
    return id;
  }

  @override
  void destroyChannel(int channelId) {
    final ch = _channels.remove(channelId);
    ch?.dispose();
  }

  @override
  void moveChannel(int channelId, [int? parentId]) {
    _channels[channelId]?.moveTo(_parentOf(parentId));
  }

  @override
  int createReturnChannel(String name, {int sendSlots = 4}) {
    final id = _nextChannelId++;
    _channels[id] = Channel.createReturn(name, sendSlots: sendSlots);
    return id;
  }

  /// Resolves a parent id to a [Channel] for create / re-parent calls: `null`
  /// or an unknown id means the master channel.
  Channel _parentOf(int? parentId) => parentId == null
      ? Channel.master
      : (_channels[parentId] ?? Channel.master);

  /// A [MixBusResolver] closing over this gateway's live channels — the seam the
  /// synth + fx gateways use to turn a mix-bus channel id (the opaque id
  /// [createChannel] hands out) into the live [Channel] a `Sound.fromSynth` or an
  /// insert chain attaches to (issue #208). An id this gateway never minted (the
  /// master bus among them) resolves to `null`, which those gateways read as the
  /// master bus.
  MixBusResolver busResolver() =>
      (id) => _channels[id];

  @override
  void setChannelBusName(int channelId, String? name) =>
      _channels[channelId]?.busName = name;

  @override
  double channelVolume(int channelId) => _channels[channelId]?.volume ?? 0;

  @override
  void setChannelVolume(int channelId, double value) {
    final ch = _channels[channelId];
    if (ch != null) ch.volume = value;
  }

  @override
  double channelPeak(int channelId) =>
      _channels[channelId]?.peakLinearPost() ?? 0;

  @override
  void setSend(
    int channelId,
    int slot,
    int returnId,
    double level,
    bool preFader,
  ) {
    final ch = _channels[channelId];
    final ret = _channels[returnId];
    // The engine itself rejects illegal wiring (non-return target, self-send,
    // cycle, out-of-range slot) as a logged no-op; forwarding is safe.
    if (ch != null && ret != null) {
      ch.send(slot, ret, level: level, preFader: preFader);
    }
  }

  @override
  void setSendLevel(int channelId, int slot, double level) =>
      _channels[channelId]?.setSendLevel(slot, level);

  @override
  void clearSend(int channelId, int slot) =>
      _channels[channelId]?.clearSend(slot);

  @override
  int channelOutputCount(int channelId) =>
      _channels[channelId]?.numOutputs ?? 0;

  @override
  double channelPeakOutput(int channelId, int output) =>
      _channels[channelId]?.peakLinearPost(output: output) ?? 0;

  @override
  double channelPeakPreOutput(int channelId, int output) =>
      _channels[channelId]?.peakLinearPre(output: output) ?? 0;

  @override
  int get masterOutputCount => Channel.master.numOutputs;

  @override
  double masterPeakOutput(int output) =>
      Channel.master.peakLinearPost(output: output);

  void _destroyAllChannels() {
    for (final ch in _channels.values) {
      ch.dispose();
    }
    _channels.clear();
  }

  /// Opens every visible MIDI input and pipes parsed messages into the
  /// shared activity stream. Bottom status only needs an "any activity"
  /// pulse, so individual ports aren't tracked separately yet.
  void _openMidiInputs() {
    for (var i = 0; i < _system.midiInDeviceCount; i++) {
      try {
        final input = MidiIn.open(i);
        _midiInputs.add(input);
        _midiSubs.add(
          input.parsedMessages.listen((_) => _midiActivity.add(null)),
        );
      } on YseException {
        // Some ports may be claimed by other applications — skip them.
      }
    }
  }

  void _closeMidiInputs() {
    for (final sub in _midiSubs) {
      sub.cancel();
    }
    _midiSubs.clear();
    for (final input in _midiInputs) {
      input.dispose();
    }
    _midiInputs.clear();
  }
}
