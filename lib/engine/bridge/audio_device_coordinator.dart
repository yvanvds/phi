import '../../domain/project/app_settings/audio_settings.dart';
import 'audio_device_descriptor.dart';
import 'audio_device_exception.dart';
import 'audio_device_notice.dart';
import 'audio_device_recovery.dart';
import 'audio_device_state.dart';
import 'audio_recovery_status.dart';
import 'yse_gateway.dart';

/// Drives the device rules (design `docs/design/settings-and-devices.md` §5,
/// §9.3) over a [YseGateway]: [boot] starts a session straight on the stored
/// device (falling back to the platform default), and [switchTo] moves a
/// running session to a device the performer picks in the settings window.
/// There is one boot path, and it is the one the app runs (issues #405, #449).
///
/// Pure orchestration — it never touches `package:yse` or Flutter, so every
/// fallback path is unit-tested end to end against the fake gateway. It holds a
/// single piece of state, [current]: the settings that describe whichever device
/// is open right now — or `null` when none is (issue #408) — which a failed live
/// switch reverts to. It **never writes the stored preference** — that stays the
/// caller's (`AppSettingsController`'s) job, so an interface that wasn't plugged
/// in yet can't erase its configuration.
///
/// It also **supervises recovery** from a total loss (issue #410): whenever it
/// ends up with nothing open it arms an [AudioDeviceRecovery], a bounded run of
/// re-open attempts, and stands it down as soon as a device is back. That stays
/// Phi's job rather than the engine watchdog's — see [AudioDeviceRecovery] for
/// why boot keeps libyse's `setAutoReconnect` off (issues #410, #445).
/// Owning a timer makes this class disposable: call [dispose] with the engine.
class AudioDeviceCoordinator {
  /// Binds the coordinator to its [gateway]. [_onNotice] receives every
  /// non-blocking notice raised by a fallback (design §5) — `null` drops them.
  /// [recoverySchedule] overrides the retry cadence (tests drive it fast).
  AudioDeviceCoordinator(
    this._gateway, {
    this._onNotice,
    List<Duration> recoverySchedule = AudioDeviceRecovery.defaultSchedule,
  }) {
    _recovery = AudioDeviceRecovery(
      attempt: _attemptRecovery,
      onExhausted: _onRecoveryExhausted,
      schedule: recoverySchedule,
    );
  }

  final YseGateway _gateway;
  final void Function(AudioDeviceNotice)? _onNotice;
  late final AudioDeviceRecovery _recovery;

  AudioSettings? _current;

  /// The device the app is *trying* to be on — the last settings handed to
  /// [switchTo], or `null` when nothing has been asked for and the platform
  /// default is all there is. Distinct from [current], which is what is open;
  /// this is what a recovery run reaches for first.
  AudioSettings? _intended;

  /// Whether the performer already heard that [_intended] is missing and the
  /// default plays instead. A default device that keeps dropping out settles
  /// again on every recovery, and nothing about that is new (issue #726). Reset
  /// when [_intended] opens and whenever the performer acts.
  bool _substitutionAnnounced = false;

  /// The settings describing the device currently open — what a failed live
  /// switch reverts to (design §9.3). Its stored rate / buffer are normalised to
  /// what the device actually accepted (an unsupported override reads back as
  /// `null`, i.e. the device default). The rate is the performer's accepted
  /// *choice* and is what gets persisted; picking a different one restarts the
  /// engine session at it ([restartTo], issue #448).
  ///
  /// **`null` means no device is open at all** (issue #408) — the total loss a
  /// [AudioNoticeKind.noAudioDevice] notice announces, or a [boot] on a machine
  /// whose engine came up without a device. It is deliberately *not* spelled as
  /// an empty [AudioSettings]: that value already means "the platform default is
  /// open", which is exactly the state a reader would confuse it with. Readers
  /// must render "no device" rather than a name — the diagnostics rows and the
  /// pasted report are where a performer goes to find out what happened, and a
  /// stale name there is the one lie that costs a debugging session.
  AudioSettings? get current => _current;

  /// What the recovery supervisor is doing — idle while a device is open,
  /// retrying through a loss, or given up (issue #410). The status-bar chip and
  /// the diagnostics row read this to tell "coming back" from "your move".
  AudioRecoveryStatus get recovery => _recovery.status;

  /// Brings audio up **straight on [stored]** — the performer's saved device,
  /// or the platform default when none is saved (design §5, issue #449).
  /// Returns `true` when [stored] itself is what opened.
  ///
  /// The sequence is `requestedSampleRate` → `initOffline()` →
  /// `refreshDevices()` → resolve [stored] → open exactly that device. So boot
  /// never opens a device the performer did not ask for, and the session rate
  /// is never negotiated against the wrong one. If [stored] is missing or
  /// refuses, it falls back to the platform default with a notice and leaves
  /// the stored preference alone — the caller never persists from here — so an
  /// interface that is not plugged in yet keeps its configuration. If nothing
  /// opens at all, a recovery run is armed.
  ///
  /// Under libYSE 2.4 this was impossible: devices were enumerated only while
  /// opening one, so an offline boot had nothing to resolve against (issue
  /// #403), and boot had to open the default with `init()` and then switch.
  /// yse 0.2.0's `refreshDevices()` lists devices without opening a stream
  /// (issue #445), which is what this rests on — proven against the real
  /// engine in `real_yse_gateway_enumeration_contract_test.dart`.
  bool boot([AudioSettings stored = const AudioSettings()]) =>
      _startSession(stored);

  /// Starts an engine session and opens [target] in it, falling back to the
  /// platform default — the "open the stored device from an offline session"
  /// step. [boot] is its caller; [restartTo] runs the same steps live for a
  /// rate change (issue #448), with a revert to the previous device on failure.
  bool _startSession(AudioSettings target) {
    // What the performer wants, even if it fails to open: recovery reaches for
    // it first, and after a total loss this is the only record of it.
    _intend(target);
    _current = null;
    _gateway.requestedSampleRate = target.sampleRate ?? 0;
    _initSession();
    // The engine's own watchdog stays off; Phi supervises recovery instead —
    // see [AudioDeviceRecovery] for why, under yse 0.2.0 too (issues #410,
    // #445). Called explicitly rather than left to the engine's default so the
    // decision is visible on the wire.
    _gateway.setAutoReconnect(on: false);

    final name = target.outputDevice;
    if (name == null) {
      if (_openInSession(null, target)) return true;
      // Nothing opened and nothing named: the machine has no usable output
      // (an interface held by another process, a default that refused, or no
      // hardware *yet*) — the state recovery exists for. Quietly: the status
      // chip already says RECONNECTING, and every attempt re-enumerates, so a
      // device plugged in later is found (issues #412, #445).
      _recovery.arm();
      return false;
    }

    final descriptor = _resolve(target.outputHost, name);
    if (descriptor != null && _openInSession(descriptor, target)) return true;
    final problem = descriptor == null
        ? 'is not available'
        : 'could not be opened';
    if (_openInSession(null, const AudioSettings(), quiet: true)) {
      _notify(
        AudioNoticeKind.switchReverted,
        'Audio device "$name" $problem — using the default device.',
      );
      return false;
    }
    _current = null;
    _notify(
      AudioNoticeKind.switchReverted,
      'Audio device "$name" $problem — no audio output device is open.',
    );
    _recovery.arm();
    return false;
  }

  /// `initOffline()` + `refreshDevices()`: a session with no device open but
  /// every device listed, so one can be resolved and opened in it (#445).
  void _initSession() {
    _gateway.initOffline();
    _gateway.refreshDevices();
  }

  /// Opens [descriptor] — or the platform default when `null` — in the fresh
  /// session [_startSession] just started, first making sure the session runs
  /// at a rate the device accepts. Returns `false` when there is no such device
  /// or it refuses.
  ///
  /// [sessionRate] is the rate to fit the session to when it differs from
  /// [settings]' own — a revert asks for the rate the session ran at before.
  bool _openInSession(
    AudioDeviceDescriptor? descriptor,
    AudioSettings settings, {
    bool quiet = false,
    int? sessionRate,
  }) {
    final device = descriptor ?? _gateway.defaultAudioDevice();
    if (device == null) return false;
    _fitSessionRate(device, sessionRate ?? settings.sampleRate);
    return _open(descriptor, settings, quiet: quiet);
  }

  /// Restarts the not-yet-used session when it is not at the rate
  /// [_rateFor] picks for [device] — [stored] when the device accepts it, else
  /// the session's own when the device can run at it, else one the device
  /// offers. The session rate is locked from `initOffline()` to `close()`, and
  /// a device that cannot run at it refuses to open (yse 0.2.0, issue #443) —
  /// so a 44.1 kHz-only interface with no stored rate would otherwise never
  /// open on a 48 kHz session. Nothing is open and nothing has been built on
  /// the session yet, so the restart costs only a re-enumeration.
  void _fitSessionRate(AudioDeviceDescriptor device, int? stored) {
    final session = _gateway.sessionSampleRate;
    final wanted = _rateFor(device, stored, session);
    if (wanted == session) return;
    _gateway.close();
    _gateway.requestedSampleRate = wanted.toInt();
    _initSession();
    _gateway.setAutoReconnect(on: false);
  }

  /// The session rate [device] should open on: [stored] when the device
  /// reports it, else [session] when the device can run at it, else the
  /// device's own rate ([_ownRate]).
  static double _rateFor(
    AudioDeviceDescriptor device,
    int? stored,
    double session,
  ) {
    if (stored != null && device.sampleRates.contains(stored.toDouble())) {
      return stored.toDouble();
    }
    if (_runsAt(device, session)) return session;
    return _ownRate(device);
  }

  /// Whether applying [desired] live needs a **new engine session** (issue
  /// #448): its device reports [desired]'s rate and the running session is at
  /// another, or no rate was chosen and the device cannot run at the session's.
  /// The session rate is locked from init until close, so either one can only
  /// be had by [restartTo]; everything else is a plain [switchTo]. `false` when
  /// [desired]'s device is not listed — [switchTo] explains that one.
  bool needsSessionRestart(AudioSettings desired) {
    final session = _gateway.sessionSampleRate;
    if (session <= 0) return false;
    final device = desired.outputDevice == null
        ? _gateway.defaultAudioDevice()
        : _resolve(desired.outputHost, desired.outputDevice);
    if (device == null) return false;
    return _rateFor(device, desired.sampleRate, session) != session;
  }

  /// Applies [desired] by **restarting the engine session** at the rate it
  /// needs (issue #448) — `close()`, then a fresh offline session at that rate,
  /// then [desired]'s device opened in it: the [_startSession] step, run live.
  ///
  /// `close()` frees every native object built on the session, so the caller
  /// (`PhiEngine`) releases its own first and re-materialises them once this
  /// returns — whatever it returns, because a session is up either way.
  ///
  /// Mirrors [switchTo]'s contract: `true` when [desired] is open; on failure
  /// the previous device is reopened — at the rate the session ran at before —
  /// with a [AudioNoticeKind.switchReverted] notice, then the platform default,
  /// then nothing (a [AudioNoticeKind.noAudioDevice] notice and a recovery
  /// run). Returns `false` so the caller does not persist [desired]. When the
  /// restart happened only because the device cannot run the session rate (no
  /// rate was chosen), a [AudioNoticeKind.sessionRateUnsupported] notice says
  /// so — the performer asked for a device, not for a new rate.
  bool restartTo(AudioSettings desired) {
    final previous = _current;
    final previousRate = _gateway.sessionSampleRate;
    final name = desired.outputDevice;
    // Resolved against the list the running session read; the restart
    // re-enumerates, and the device is resolved again against that below.
    final listed = name == null
        ? _gateway.defaultAudioDevice()
        : _resolve(desired.outputHost, name);
    final rateUnsupported =
        listed != null &&
        !_supports(listed, desired.sampleRate) &&
        !_runsAt(listed, previousRate);
    _recovery.cancel();
    _gateway.close();
    _intend(desired);
    _current = null;
    _gateway.requestedSampleRate = listed == null
        ? desired.sampleRate ?? 0
        : _rateFor(listed, desired.sampleRate, previousRate).toInt();
    _initSession();
    _gateway.setAutoReconnect(on: false);

    final descriptor = name == null ? null : _resolve(desired.outputHost, name);
    if ((name == null || descriptor != null) &&
        _openInSession(descriptor, desired)) {
      if (rateUnsupported) {
        _notify(
          AudioNoticeKind.sessionRateUnsupported,
          'Audio device ${_nameOf(desired)} cannot run at '
          '${previousRate.toStringAsFixed(0)} Hz — the audio engine restarted '
          'at ${_gateway.sessionSampleRate.toStringAsFixed(0)} Hz.',
        );
      }
      return true;
    }

    final label = '"${name ?? 'default'}"';
    if (previous != null && _reopenInSession(previous, previousRate)) {
      _notify(
        AudioNoticeKind.switchReverted,
        'Audio device $label could not be opened — reverting to '
        '${_nameOf(previous)}.',
      );
      return false;
    }
    if (_openInSession(null, const AudioSettings(), quiet: true)) {
      _notify(
        AudioNoticeKind.switchReverted,
        'Audio device $label could not be opened — using the default device.',
      );
      return false;
    }
    _current = null;
    _notify(
      AudioNoticeKind.noAudioDevice,
      'No audio output device could be opened.',
    );
    _recovery.arm();
    return false;
  }

  /// Reopens [settings]' device in a fresh session, fitting the session back
  /// to [rate] (the one it ran at before) when [settings] chose none — the
  /// revert of a failed [restartTo]. Quiet: the revert notice says it all.
  bool _reopenInSession(AudioSettings settings, double rate) {
    final name = settings.outputDevice;
    final descriptor = name == null
        ? null
        : _resolve(settings.outputHost, name);
    if (name != null && descriptor == null) return false;
    return _openInSession(
      descriptor,
      settings,
      quiet: true,
      sessionRate: settings.sampleRate ?? rate.toInt(),
    );
  }

  /// Whether [device] reports [rate] — `false` for no rate at all.
  static bool _supports(AudioDeviceDescriptor device, int? rate) =>
      rate != null && device.sampleRates.contains(rate.toDouble());

  /// Whether [device] can run at [rate]. A device that reports no rates is
  /// taken at its word, as is a session with no rate yet.
  static bool _runsAt(AudioDeviceDescriptor device, double rate) =>
      rate <= 0 ||
      device.sampleRates.isEmpty ||
      device.sampleRates.contains(rate);

  /// The rate a session for [device] runs at when the performer chose none:
  /// the engine's 48 kHz default when the device takes it, else 44.1 kHz, else
  /// the first rate it reports.
  static double _ownRate(AudioDeviceDescriptor device) {
    final rates = device.sampleRates;
    if (rates.isEmpty || rates.contains(48000.0)) return 48000;
    if (rates.contains(44100.0)) return 44100;
    return rates.first;
  }

  /// Applies a live device change from the settings window (design §5, §9.3):
  /// close the open device and open [desired] in the running session. (The
  /// stored preference is no longer applied this way at launch — [boot] opens
  /// it directly, issue #449.) On any
  /// failure the previous working device is kept (target missing) or restored
  /// (open failed), a notice is raised, and `false` is returned so the caller
  /// knows **not** to persist [desired] — the stored choice updates only on
  /// success. Returns `true` when [desired] is open (including a no-op when it is
  /// already the current device).
  ///
  /// When the revert fails too — every device gone — a
  /// [AudioNoticeKind.noAudioDevice] notice is raised and [current] becomes
  /// `null`, because at that point the engine is on nothing (issue #408), and a
  /// bounded recovery run is armed to try to get it back (issue #410). Any
  /// outcome that *does* leave a device open stands that run down.
  bool switchTo(AudioSettings desired) {
    // Remember what was asked for even when it fails: a recovery run reaches for
    // the performer's device first, and after a total loss [current] is `null`,
    // so this is the only record of what they wanted.
    _intend(desired);
    final descriptor = desired.outputDevice == null
        ? null
        : _resolve(desired.outputHost, desired.outputDevice);

    // Target device is gone — never disturb the open device (design §9.3 keeps
    // the last working state), just notify and report failure. The message names
    // what is being kept, because this same line greets an unplugged interface at
    // launch, where "the current device" is the platform default the engine came
    // up on and the performer has picked nothing yet (issue #405).
    if (desired.outputDevice != null && descriptor == null) {
      // [current] can be one tick stale: the open device may have vanished
      // since the last telemetry pass, and `observeLiveState` won't have
      // corrected it yet. This exit — unlike its failed-open sibling below —
      // used to trust the cache anyway, so the notice said "staying on Alpha"
      // while the engine was on nothing: the exact lie issue #408 closed, in
      // the one branch it didn't touch (issue #416). Ask the engine first, so
      // the message and [current] cannot disagree with it.
      if (_current != null &&
          _gateway.activeAudioState() == AudioDeviceState.none) {
        _current = null;
      }
      final current = _current;
      _notify(
        AudioNoticeKind.switchReverted,
        current == null
            ? 'Audio device "${desired.outputDevice}" is not available — no '
                  'audio output device is open.'
            : 'Audio device "${desired.outputDevice}" is not available — '
                  'staying on ${_nameOf(current)}.',
      );
      // Nothing is open and the performer's pick isn't there either: keep
      // trying, with a fresh budget, now that we know which device they want.
      if (current == null) _recovery.arm();
      return false;
    }

    // Already on this exact target — avoid a needless dropout (e.g. re-applying
    // "default" at launch when the engine already opened it).
    if (desired == _current) return true;

    final previous = _current;
    if (_open(descriptor, desired)) {
      _recovery.cancel();
      return true;
    }

    // A failed open normally leaves the machine device-less: the gateway closes
    // the running device before it attempts the new one (`closeCurrentDevice()`
    // + `openDevice()`). Not always, though — a target that resolves to no
    // device at all is refused before the close. So ask the engine what is
    // actually running instead of assuming, and let [current] follow it: the two
    // can then never disagree (issue #408).
    _current = _gateway.activeAudioState() == AudioDeviceState.none
        ? null
        : previous;

    if (previous == null) {
      // Nothing was open to revert to: a retry that failed while the machine was
      // already in a total loss. There is no "previous working device" to name.
      _notify(
        AudioNoticeKind.noAudioDevice,
        'No audio output device could be opened.',
      );
      _recovery.arm();
      return false;
    }

    // Reopen what was running to honour "revert to the previous working device"
    // (design §9.3).
    _notify(
      AudioNoticeKind.switchReverted,
      'Audio device "${desired.outputDevice ?? 'default'}" could not be opened — '
      'reverting to ${_nameOf(previous)}.',
    );
    if (_reopen(previous)) {
      // [_reopen] put the reopened device into [current] itself.
      _recovery.cancel();
    } else {
      // Both gone — the total loss. [current] goes to `null`: reporting
      // `previous` here is what made the diagnostics section name a device the
      // engine was not on (issue #408).
      _current = null;
      _notify(
        AudioNoticeKind.noAudioDevice,
        'No audio output device could be opened.',
      );
      _recovery.arm();
    }
    return false;
  }

  /// Notices a device that went away **on its own** — the ordinary way a
  /// performer meets this, by pulling a USB interface mid-set (issue #410).
  /// Called on the engine's telemetry tick (`PhiEngine._emit`), because that is
  /// the only way to find out: libyse has no device-change event of any kind,
  /// and `activeSampleRate == 0` is its documented "nothing is open" sentinel.
  ///
  /// Without this, recovery would only ever arm from a *switch* that failed —
  /// and an unplugged cable involves no switch at all, so the one case the
  /// performer actually hits would be the one case nothing retried.
  ///
  /// Idempotent by construction: it fires only on the edge where [current] still
  /// names a device the engine has stopped reporting, and arming clears
  /// [current], so a standing loss re-arms nothing.
  ///
  /// Raises **no notice while a run is armed**. The shell already surfaces the
  /// drop from the health monitor ("Audio device dropped — reconnecting…", a
  /// warning), and a [AudioNoticeKind.noAudioDevice] here would toast a second
  /// time at *error* level for a state Phi is actively fixing — which is the
  /// distinction this whole change exists to draw. The error notice belongs to
  /// the moment it is true: [_onRecoveryExhausted].
  ///
  /// Under libYSE 2.4 a drop on an engine that had enumerated nothing raised
  /// "restart Phi" here instead, because no run could ever find a device
  /// (issue #412). Every attempt now re-enumerates (issue #445), so that case
  /// arms like any other.
  void observeLiveState() {
    if (_current == null) return;
    if (_gateway.activeAudioState() != AudioDeviceState.none) return;
    _current = null;
    _recovery.arm();
  }

  /// Re-reads the machine's audio devices **while one is playing** (issue
  /// #450) — the Settings › Audio "Rescan devices" action. Returns `true` when
  /// the device that was open is open again afterwards.
  ///
  /// PortAudio cannot rescan with a stream open: `refreshDevices()` then
  /// re-reads the existing enumeration, so an interface plugged in mid-session
  /// never appears and an unplugged one keeps its entry (§4). So this closes
  /// the stream — only the stream: the session, its rate and everything built
  /// on it stay, which is why this is *not* [restartTo] — refreshes, and
  /// reopens [current]: a deliberate, announced dropout. The rescan changes no
  /// choice: the stored preference is never touched and what the performer
  /// asked for stays what recovery reaches for (design §5, §9.3).
  ///
  /// If [current]'s device is gone from the fresh list, the platform default
  /// is opened instead with a [AudioNoticeKind.switchReverted] notice; if that
  /// fails too, [current] becomes `null`, a [AudioNoticeKind.noAudioDevice]
  /// notice is raised and a recovery run armed — [switchTo]'s total loss.
  ///
  /// With nothing open the list is already re-read by every refresh, so a
  /// rescan is one recovery attempt run now: it opens the wanted device (or
  /// the default) if it has arrived, and stands any run down when it does.
  bool rescanDevices() {
    final previous = _current;
    if (previous == null) {
      _substitutionAnnounced = false;
      if (!_attemptRecovery()) return false;
      _recovery.cancel();
      return true;
    }
    _gateway.closeAudioDevice();
    _gateway.refreshDevices();
    if (_reopen(previous)) return true;

    if (previous.outputDevice != null && _reopen(const AudioSettings())) {
      _notify(
        AudioNoticeKind.switchReverted,
        'Audio device ${_nameOf(previous)} is no longer available — using the '
        'default device.',
      );
      return false;
    }
    _current = null;
    _notify(
      AudioNoticeKind.noAudioDevice,
      'No audio output device could be opened after the rescan.',
    );
    _recovery.arm();
    return false;
  }

  /// One recovery attempt (issue #410): re-enumerate, reach for the device the
  /// performer actually wants, then settle for the platform default.
  ///
  /// The re-enumeration comes first and is what makes recovery real (issue
  /// #445). Nothing is open during a run, so `refreshDevices()` restarts the
  /// audio backend and reads the machine as it is now: an interface that was
  /// replugged — possibly under a new index — or one that was never there at
  /// boot becomes resolvable, and one that is gone drops out of the list
  /// instead of failing an open on a stale entry. Under libYSE 2.4 the list was
  /// a cache frozen at the first `init()` (issue #412), so a run could only
  /// ever re-open what the engine had seen at startup. Quiet by design — a
  /// run makes up to eight of these, and eight "unsupported sample rate" toasts
  /// while the audio is already gone would bury the one message that matters.
  /// The one exception is the settle itself: landing on the default while a
  /// *named* device is still wanted says so, once (issue #413, below).
  ///
  /// Returns `true` as soon as a device is open, which is what ends the run.
  /// "Open" here is the engine's own answer: [_open] only reports success once
  /// the gateway has confirmed a stream came up (dart-yse #52), so a run cannot
  /// end on a device that merely failed to complain.
  bool _attemptRecovery() {
    _gateway.refreshDevices();
    final intended = _intended;
    if (intended != null && _reopen(intended)) {
      _substitutionAnnounced = false;
      return true;
    }
    // The default is worth a separate try — the performer's interface may still
    // be missing while the built-in output is perfectly available. Skipped when
    // it *is* what was asked for, so an attempt is never spent twice.
    if (intended != const AudioSettings() && _reopen(const AudioSettings())) {
      // Settled for the default while a *named* device is still wanted: the run
      // stands down here and nothing keeps watching for that interface (design
      // §5, issue #413), so this notice is the only thing standing between the
      // performer and a set finished on the built-in speakers under a green
      // chip. Said once, at the settle — never per attempt. A `null` name means
      // the default (with or without overrides) was all that was ever asked
      // for, in which case landing on it is the intended outcome, not a
      // substitution worth announcing.
      final wanted = intended?.outputDevice;
      if (wanted != null && !_substitutionAnnounced) {
        _substitutionAnnounced = true;
        _notify(
          AudioNoticeKind.recoveredOnDefault,
          'Audio came back on the default device — "$wanted" is still '
          'unavailable. Re-pick it in Settings › Audio once it returns.',
        );
      }
      return true;
    }
    return false;
  }

  /// Announces that the retry budget is spent (issue #410). Recovery is manual
  /// from here: the chip settles on NO AUDIO and the message says where to go,
  /// rather than leaving a performer watching a spinner that will never stop.
  void _onRecoveryExhausted() => _notify(
    AudioNoticeKind.noAudioDevice,
    'No audio output device could be opened after ${_recovery.limit} attempts '
    '— choose an output device in Settings › Audio.',
  );

  /// Stands any recovery run down and releases its timer. Call with the engine
  /// ([PhiEngine.dispose]); a disposed coordinator never retries again.
  void dispose() => _recovery.dispose();

  /// Stands any recovery run down without disposing — the engine stopped, so
  /// there is no device to recover until it starts again.
  void stopRecovery() => _recovery.cancel();

  /// Opens [descriptor] (or the platform default when `null`) with [settings]'
  /// validated rate / buffer and layout, updating [current] on success. Returns
  /// `false` when the gateway refused the open ([AudioDeviceException]).
  ///
  /// [quiet] suppresses the rate / buffer fallback notices — used by the paths
  /// that re-open a device the performer already agreed to (a revert, a recovery
  /// attempt), where the message has either been said already or would be said
  /// eight times over.
  bool _open(
    AudioDeviceDescriptor? descriptor,
    AudioSettings settings, {
    bool quiet = false,
  }) {
    final rate = descriptor == null
        ? settings.sampleRate?.toDouble()
        : _validRate(descriptor, settings.sampleRate, quiet: quiet);
    final buffer = descriptor == null
        ? settings.bufferSize
        : _validBuffer(descriptor, settings.bufferSize, quiet: quiet);
    try {
      _gateway.openAudioDevice(
        descriptor,
        rate: rate,
        buffer: buffer,
        layout: settings.layout,
      );
      _current = AudioSettings(
        outputHost: descriptor?.hostName,
        outputDevice: descriptor?.name,
        sampleRate: rate?.toInt(),
        bufferSize: buffer,
        layout: settings.layout,
      );
      _requestSessionRate(rate);
      return true;
    } on AudioDeviceException {
      return false;
    }
  }

  /// Carries the accepted [rate] (`null` = the device's own) to the engine as
  /// the request for the next session (issue #443). A rate that differs from
  /// the running session's never reaches here as a plain open: the engine
  /// restarts the session for it first ([needsSessionRestart], issue #448).
  void _requestSessionRate(double? rate) =>
      _gateway.requestedSampleRate = rate?.toInt() ?? 0;

  /// Takes [settings] as what the performer wants from here on.
  void _intend(AudioSettings settings) {
    _intended = settings;
    _substitutionAnnounced = false;
  }

  /// Resolves [settings]' device and opens it quietly — the revert of a failed
  /// switch (design §9.3) and each attempt of a recovery run (issue #410). Both
  /// re-open something the performer already chose, so neither says anything the
  /// switch itself has not already said. Updates [current] through [_open] on
  /// success; returns `false` when the device is gone or refuses.
  bool _reopen(AudioSettings settings) {
    final descriptor = settings.outputDevice == null
        ? null
        : _resolve(settings.outputHost, settings.outputDevice);
    if (settings.outputDevice != null && descriptor == null) return false;
    return _open(descriptor, settings, quiet: true);
  }

  /// The device matching [name] + [host] in the current list, or `null` when
  /// none does. A `null` [host] matches on name alone (a hand-edited settings
  /// file may omit the host).
  AudioDeviceDescriptor? _resolve(String? host, String? name) {
    for (final device in _gateway.audioDevices()) {
      if (device.name == name && (host == null || device.hostName == host)) {
        return device;
      }
    }
    return null;
  }

  /// The stored [rate] as a device-accepted value, or `null` (device default)
  /// with a notice when the device no longer reports it (design §5).
  double? _validRate(
    AudioDeviceDescriptor device,
    int? rate, {
    bool quiet = false,
  }) {
    if (rate == null) return null;
    if (device.sampleRates.contains(rate.toDouble())) return rate.toDouble();
    if (quiet) return null;
    _notify(
      AudioNoticeKind.unsupportedSampleRate,
      'Sample rate $rate Hz is not supported by "${device.name}" — using its '
      'default rate.',
    );
    return null;
  }

  /// The stored [buffer] as a device-accepted value, or `null` (device default)
  /// with a notice when the device no longer reports it (design §5).
  int? _validBuffer(
    AudioDeviceDescriptor device,
    int? buffer, {
    bool quiet = false,
  }) {
    if (buffer == null) return null;
    if (device.bufferSizes.contains(buffer)) return buffer;
    if (quiet) return null;
    _notify(
      AudioNoticeKind.unsupportedBufferSize,
      'Buffer size $buffer is not supported by "${device.name}" — using its '
      'default buffer.',
    );
    return null;
  }

  /// How an open device reads in a notice — its name, or "the default device"
  /// when nothing was chosen (the state `boot` leaves behind). Only ever called
  /// with settings that describe a device that *is* open; "no device" is spelled
  /// out by the caller, because it changes the whole sentence.
  String _nameOf(AudioSettings settings) => settings.outputDevice != null
      ? '"${settings.outputDevice}"'
      : 'the default device';

  void _notify(AudioNoticeKind kind, String message) =>
      _onNotice?.call(AudioDeviceNotice(kind, message));
}
