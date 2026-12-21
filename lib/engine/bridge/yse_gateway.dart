import '../../domain/project/app_settings/speaker_layout.dart';
import 'audio_device_descriptor.dart';
import 'audio_device_exception.dart';
import 'audio_device_state.dart';
import 'bus_tap.dart' show BusTap;

/// Abstract port over the `package:yse` library.
///
/// `PhiEngine` depends on this interface, not on `package:yse` directly, so
/// tests can swap in a fake gateway and the production code is the only
/// place the real FFI surface is touched. See `real_yse_gateway.dart` for
/// the production implementation.
abstract interface class YseGateway {
  /// The sample rate, in Hz, asked for the **next** session, or `0` for none.
  /// It has no effect on a running session: the rate is locked from
  /// [initOffline] until [close], so it is read only when a session starts.
  /// Survives [close]. Issue #443.
  int get requestedSampleRate;
  set requestedSampleRate(int hz);

  /// The running session's sample rate in Hz, locked from [initOffline] until
  /// [close]. Every device opened in the session runs at it, and one that
  /// cannot refuses. `0` when the engine is not initialised.
  double get sessionSampleRate;

  /// Start an engine session **without** opening any audio device. The
  /// session runs at exactly [requestedSampleRate], or — with none requested —
  /// at 48 kHz, whatever an earlier session ran at (yse 0.3.0, upstream #1033).
  ///
  /// This is how Phi boots (issue #449): `initOffline()` → [refreshDevices] →
  /// resolve the stored device → [openAudioDevice] on exactly that one. An
  /// offline session enumerates nothing on its own — [audioDevices] stays
  /// empty and the engine refuses to open a device until [refreshDevices] has
  /// started the audio backend and listed them (yse 0.2.0, issue #445).
  ///
  /// There is deliberately no `init()` here. The engine's own `System.init()`
  /// opens the platform default as it starts, so the session rate is
  /// negotiated against a device the performer may never have asked for —
  /// under libYSE 2.4 it was the only way to enumerate, and the reason boot
  /// used to open the default and then switch (issues #403, #405).
  void initOffline();

  /// Re-enumerate the audio devices **without opening a stream** (yse 0.2.0,
  /// issue #445). Valid before [initOffline], on an offline session and on one
  /// with a device open. Returns `false`, with [audioDevices] empty, when the audio
  /// backend cannot be started.
  ///
  /// What it can see depends on whether a stream is open:
  ///
  /// - **None open** (an offline session, or after a device was lost): the
  ///   backend restarts, so devices plugged in or removed since show up — this
  ///   is what lets recovery find an interface that came back, or one that was
  ///   never there at boot.
  /// - **One open**: the stream is left alone and the list is re-read from the
  ///   backend's existing enumeration, so hot-plugged hardware stays invisible
  ///   until the device is closed and this is called again.
  ///
  /// The refresh replaces the list; match devices by name + host, never by
  /// position.
  bool refreshDevices();

  /// Shut the engine down.
  void close();

  /// The engine's host bus tap, bound to this gateway's session (issue #480):
  /// a subscription attaches a native tap only while a session is running
  /// (between [initOffline] and [close]), and [close] ends every stream it
  /// handed out — the engine releases every tap with its session, so a tap
  /// never outlives one. Subscribe again after the next [initOffline]. The
  /// same object for the gateway's whole lifetime.
  BusTap get busTap;

  /// The libYSE library version string (e.g. `2.0.1`) — a read-only
  /// diagnostics fact (design §6). Available without a device open.
  String get engineVersion;

  /// The directory the engine library was loaded from, as configured through
  /// the `YSE_DLL_PATH` environment variable — the resolved path shown in the
  /// diagnostics section (design §6). `null` when the variable is unset (the
  /// library then resolves from its bundled/package location).
  String? get libraryPath;

  /// The audio devices the engine can see, as pure FFI-free
  /// [AudioDeviceDescriptor]s (design §4) — the list the settings window builds
  /// its output-device dropdown from. Empty until [refreshDevices] has
  /// enumerated — an [initOffline] session on its own sees nothing
  /// (issue #403).
  ///
  /// **A snapshot, not a live view** (issues #412, #445). It is whatever the
  /// last [refreshDevices] read, and survives [close]. While a stream
  /// is open nothing can rescan it, so a device unplugged mid-session **stays
  /// listed** (the only way to find out it is gone is that [openAudioDevice] on
  /// it fails) and a device plugged in mid-session does not appear. Once no
  /// stream is open, [refreshDevices] reads the machine afresh — which is why an
  /// empty list is no longer a restart-level fact.
  List<AudioDeviceDescriptor> audioDevices();

  /// The platform-default output device as it appears in [audioDevices] — what
  /// [openAudioDevice] opens for a null descriptor — or `null` when the last
  /// enumeration did not list it (nothing enumerated yet, or no hardware).
  /// Lets the boot check that the default can run at the session rate before
  /// it opens it (issue #449).
  AudioDeviceDescriptor? defaultAudioDevice();

  /// Close the open audio device, if any, **keeping the session** — every
  /// channel, sound and clock built on it survives (`closeCurrentDevice()`).
  /// With no stream open, [refreshDevices] restarts the audio backend and reads
  /// the machine afresh, so this is the first half of a rescan while a device
  /// is playing (issue #450); [openAudioDevice] is the second.
  void closeAudioDevice();

  /// Open an audio device, or live-swap to it if one is already open
  /// (`closeCurrentDevice` + `openDevice`, design §5 — a brief dropout is
  /// accepted). Passing a null [descriptor] opens the platform-default device.
  /// [buffer] overrides the device's own default when non-null; [layout]
  /// chooses the speaker layout. [rate] is the rate the caller *wants*, kept
  /// for the record only: the device always opens at [sessionSampleRate], and
  /// a device that cannot run at it refuses (issue #443). A different rate
  /// needs a new session — set [requestedSampleRate] before [initOffline].
  ///
  /// Throws [AudioDeviceException] when the descriptor resolves to no visible
  /// device or the engine refuses to open it — the caller reverts to the
  /// previous working device and shows a notice (design §5). The stored
  /// preference is the caller's concern, never dropped by a failed open.
  /// The engine itself throws on every refusal since yse 0.2.0 (libYSE 2.4
  /// returned normally and only logged — dart-yse #52); an implementation must
  /// turn that into [AudioDeviceException].
  void openAudioDevice(
    AudioDeviceDescriptor? descriptor, {
    double? rate,
    int? buffer,
    SpeakerLayout layout = SpeakerLayout.auto,
  });

  /// The live state of the open device — active sample rate, buffer size, and
  /// output latency (design §4). Reads the device, not the stored settings; the
  /// two can legitimately differ. [AudioDeviceState.none] when none is open.
  AudioDeviceState activeAudioState();

  /// Configure the engine's own auto-reconnect watchdog (design §4): when [on],
  /// the engine re-opens the session's last-opened device after [delayMs]
  /// wall-clock milliseconds of silence (yse 0.2.0 semantics). Phi keeps it
  /// **off** and supervises recovery itself — see `AudioDeviceRecovery` for why
  /// (issues #410, #445). Safe to call after [initOffline].
  void setAutoReconnect({required bool on, int delayMs});

  /// Begin the periodic engine-update timer at the given [interval].
  void startUpdateTimer([Duration interval]);

  /// CPU load of the audio thread as a fraction of the callback budget.
  double get cpuLoad;

  /// The engine's **device-stall gauge**: how many *consecutive* engine control
  /// ticks (the [startUpdateTimer] period) saw no audio callback at all.
  ///
  /// Despite the engine spelling it `missedCallbacks`, this is neither
  /// cumulative nor a count of callbacks that missed their deadline — it resets
  /// to `0` on the next control tick that sees a callback, and it is what the
  /// engine's own auto-reconnect watches. At a control tick faster than the
  /// device's callback period a *healthy* device reads `1` here routinely, so
  /// never surface it raw: interpret it with `AudioStallTracker` (issue #350).
  int get deviceStallTicks;

  /// Toggle the engine's built-in audio test signal.
  set audioTest(bool on);

  /// Master-channel volume, in `[0.0, 1.0]`.
  ///
  /// Writing it is a **no-op outside a session** — before [initOffline] and
  /// after [close] — rather than a native crash (issue #421). The write is not
  /// remembered for the next session either: a new session's master starts at
  /// unity, so a caller that wants a gain re-asserts it after starting.
  double get masterVolume;
  set masterVolume(double value);

  /// Peak amplitude on the master channel, measured post-volume — the level
  /// listeners actually hear. Linear, `[0.0, 1.0+]`; values above 1.0 mean
  /// clipping. Sampled once per telemetry tick.
  double get masterPeak;

  /// Sample rate of the currently open audio device, in Hz. `0` when no
  /// device is open.
  double get activeSampleRate;

  /// Frames-per-callback of the currently open audio device. `0` when no
  /// device is open.
  int get activeBufferSize;

  /// Output latency of the currently open audio device, in samples. `0` when
  /// no device is open. Convert to ms with
  /// `(activeOutputLatency / activeSampleRate) * 1000`.
  int get activeOutputLatency;

  /// Broadcast stream that emits a tick on every MIDI input message the
  /// engine receives. UI uses this to flash an activity indicator; the
  /// payload is intentionally empty (a single in/out distinction is not
  /// yet exposed).
  Stream<void> get midiActivity;

  /// Create a new YSE channel and return an opaque integer id. Subsequent
  /// per-channel calls take the same id.
  ///
  /// [parentId] chooses the channel's parent in the mix tree; `null` (the
  /// default) parents to the master channel. Pass another channel's id to nest
  /// this one under it — a child's audio flows through its parent, so the tree
  /// is rooted at master (design `docs/design/mix.md` §3). An unknown
  /// [parentId] falls back to master rather than failing.
  ///
  /// [sendSlots] fixes how many aux sends the channel can drive, once and for
  /// all, as on [createReturnChannel].
  int createChannel(String name, {int? parentId, int sendSlots = 4});

  /// Destroy a channel previously returned by [createChannel] (or
  /// [createReturnChannel]). No-op for an unknown id (already destroyed, or
  /// never existed).
  void destroyChannel(int channelId);

  /// Re-parent [channelId] under [parentId], or under master when [parentId] is
  /// `null` — the regroup-as-`moveTo` operation (design §8). All attached
  /// sounds and subchannels follow. No-op for an unknown [channelId]; an
  /// unknown [parentId] resolves to master.
  void moveChannel(int channelId, [int? parentId]);

  /// Create a **return bus** — an aux bus outside the mix tree (design §4) —
  /// and return its opaque id. Other channels route scaled copies of their
  /// signal into it with [setSend]; its output folds into master after the
  /// source tree. A return may itself send onward into another return.
  ///
  /// [sendSlots] fixes how many onward sends this return can drive; it is set
  /// once at creation and never resized. The default of four matches an
  /// ordinary channel; the engine sync raises it when a payload wants more
  /// (design §10 decision 4, `createWithSends` semantics).
  int createReturnChannel(String name, {int sendSlots = 4});

  /// Names the channel on the engine's bus: what is published to
  /// `channel.<name>.volume` then sets its volume without Phi in between. `null`
  /// takes the name off again.
  ///
  /// Two channels cannot have one name. The engine refuses the second, so take it
  /// off the first one before. A new channel has none; the name given to
  /// [createChannel] is only for the log.
  void setChannelBusName(int channelId, String? name);

  /// Volume of a non-master channel in `[0.0, 1.0]`.
  double channelVolume(int channelId);
  void setChannelVolume(int channelId, double value);

  /// Post-volume peak amplitude of a non-master channel — linear `[0.0, 1.0+]`.
  /// Sampled once per telemetry tick. Mirrors [masterPeak] for user channels.
  double channelPeak(int channelId);

  /// Wire send [slot] of [channelId] to the return [returnId] at [level].
  ///
  /// Sends are post-fader by default (they follow the channel's volume); pass
  /// [preFader] `true` for a cue-style send independent of the fader. The
  /// engine rejects and logs an illegal wiring — a target that is not a return,
  /// a self-send, a return → return edge that would close a cycle, or an
  /// out-of-range slot — as a no-op rather than an error (design §4).
  void setSend(
    int channelId,
    int slot,
    int returnId,
    double level,
    bool preFader,
  );

  /// Set the level of send [slot] on [channelId], ramped and click-free — safe
  /// to write every control tick (design §4). No-op for an unset slot.
  void setSendLevel(int channelId, int slot, double level);

  /// Detach send [slot] on [channelId], disconnecting it from its return bus.
  void clearSend(int channelId, int slot);

  /// Number of speaker outputs [channelId] feeds — index the per-output peak
  /// reads with `[0, channelOutputCount)`. `0` for an unknown id.
  int channelOutputCount(int channelId);

  /// Post-fader peak on a single [output] of [channelId] — linear `[0.0, 1.0+]`.
  /// Out-of-range outputs read `0`.
  double channelPeakOutput(int channelId, int output);

  /// Pre-fader peak on a single [output] of [channelId] — linear `[0.0, 1.0+]`,
  /// measured before the channel volume (design §6; exposed but no v1 UI).
  /// Out-of-range outputs read `0`.
  double channelPeakPreOutput(int channelId, int output);

  /// Number of speaker outputs the master channel feeds — the master strip
  /// renders one meter bar per output (design §6).
  int get masterOutputCount;

  /// Post-fader peak on a single master [output] — linear `[0.0, 1.0+]`.
  /// Out-of-range outputs read `0`.
  double masterPeakOutput(int output);
}
