import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'design/theme.dart';
import 'domain/log/crash_report.dart';
import 'domain/log/real_log_file_store.dart';
import 'domain/log/session_log.dart';
import 'domain/midi/custom_transform_registry.dart';
import 'domain/project/app_settings/app_settings_controller.dart';
import 'domain/project/app_settings/real_app_settings_store.dart';
import 'domain/project/lifecycle/project_controller.dart';
import 'domain/project/lifecycle/project_directory_picker.dart';
import 'domain/project/registry_seed.dart';
import 'domain/project/store/real_journal_store.dart';
import 'domain/project/store/real_project_store.dart';
import 'domain/project/store/registry_codecs.dart';
import 'domain/session/session_state.dart';
import 'engine/bridge/code_evaluator.dart';
import 'engine/bridge/code_evaluator_factory.dart';
import 'engine/bridge/engine_log_file.dart';
import 'engine/bridge/registry_mirror_factory.dart';
import 'engine/engine.dart';
import 'platform/thread_cpu/host_thread_cpu_sampler.dart';
import 'platform/thread_cpu/thread_cpu_sampler.dart';
import 'shell/commands/command_registry.dart';
import 'shell/diagnostics/notice_center.dart';
import 'shell/layout/shell_layout_controller.dart';
import 'shell/project/file_selector_project_directory_picker.dart';
import 'shell/workstation.dart';
import 'surfaces/midi/midi_file_io.dart';
import 'surfaces/patcher/patcher_node_types.dart';

class PhiApp extends StatefulWidget {
  const PhiApp({
    super.key,
    this.engine,
    this.session,
    this.projectController,
    this.directoryPicker,
    this.autoStartProject = false,
    this.midiFileIo,
    this.codeEvaluator,
    this.customTransformRegistry,
    this.layoutController,
    this.commandRegistry,
    this.noticeCenter,
    this.sessionLog,
    this.crashReport,
    this.threadCpuSampler,
  });

  /// Optional engine override — tests inject a fake-backed engine here so
  /// the production `PhiEngine.production()` (and its engine-library load)
  /// never runs in a test process.
  final PhiEngine? engine;

  /// Optional session override. Tests can inject a pre-seeded state.
  final SessionState? session;

  /// Optional project-lifecycle controller. `null` lets the app build a
  /// production controller over the real project/journal stores and
  /// per-user settings (`%APPDATA%/phi/`, or `~/.config/phi/` on Linux); tests
  /// inject one wired to fakes.
  final ProjectController? projectController;

  /// Optional folder picker for the project menu. `null` uses the real
  /// `file_selector` dialogs; tests inject a fake that returns canned paths.
  final ProjectDirectoryPicker? directoryPicker;

  /// Whether to restore the last project (and offer recovery) on launch. The
  /// real entry point (`main`) sets this; tests opt in deliberately.
  final bool autoStartProject;

  /// Optional file-dialog backend for the MIDI surface's SMF import/export.
  /// `null` in production (the surface uses the real `file_selector` backend);
  /// tests inject a fake to drive the flow without native dialogs.
  final MidiFileIo? midiFileIo;

  /// Optional Code-surface evaluator override. `null` in production (the shell
  /// builds a `NoOpCodeEvaluator`); tests inject a `FakeCodeEvaluator` to drive
  /// the live-coding → custom-transform handshake (issue #38).
  final CodeEvaluator? codeEvaluator;

  /// Optional shared custom-transform registry. Injected alongside
  /// [codeEvaluator] so a fake evaluator registers into the same instance the
  /// MIDI `+` menu reads (issue #38).
  final CustomTransformRegistry? customTransformRegistry;

  /// Optional workspace layout controller (design `docs/design/shell-layout.md`
  /// §2). `null` lets the workstation seed its own (one pane, Mix open); tests
  /// inject one to drive dock moves and assert surface state survives.
  final ShellLayoutController? layoutController;

  /// Optional command registry (design `docs/design/shell-layout.md` §4). `null`
  /// lets the workstation build and own one seeded with the shell commands; tests
  /// inject one to inspect what the shell registered.
  final CommandRegistry? commandRegistry;

  /// Optional notice channel + unified log (design `docs/design/diagnostics.md`
  /// §2, §3). `null` lets the workstation build and own one (production also
  /// mirrors it to a session file); tests inject one to inspect the toasts a
  /// fallback raised and the entries the sources logged.
  final NoticeCenter? noticeCenter;

  /// Optional session-file mirror (design `docs/design/diagnostics.md` §2).
  /// `null` lets the production path build and boot the real one; tests inject
  /// one over a fake file store (already booted by the test) to observe the
  /// clean-shutdown marker an orderly exit writes (issue #462).
  final SessionLog? sessionLog;

  /// Optional crashed-last-session report (design §6, issue #272). `null` on the
  /// production path lets the app boot the session log and derive it; tests
  /// inject a resolved future to drive the crash notice without touching disk.
  final Future<CrashReport?>? crashReport;

  /// Optional per-thread CPU sampler for the status bar's `SYS` chip (issue
  /// #24). `null` on the production path picks the host OS's sampler
  /// (`/proc/self/task` on Linux, Toolhelp + `GetThreadTimes` on Windows); with
  /// an injected engine (tests) it stays off unless a test injects a fake here.
  final ThreadCpuSampler? threadCpuSampler;

  @override
  State<PhiApp> createState() => _PhiAppState();
}

class _PhiAppState extends State<PhiApp> {
  late final PhiEngine _engine;
  late final bool _ownsEngine;

  /// The Code-surface evaluator the app built for production (a
  /// [RealCodeEvaluator] when the engine has CPython, else a no-op) — held so it
  /// can be disposed. `null` when a test injected its own evaluator, or when an
  /// injected engine means we never took the production path (issue #232).
  CodeEvaluator? _ownedCodeEvaluator;

  /// The production session-file mirror (design `docs/design/diagnostics.md`
  /// §2): booted on the production path so engine / Python / app log entries
  /// land in the per-user logs folder (`%APPDATA%/phi/logs/`, or
  /// `~/.local/state/phi/logs/` on Linux), closed with a clean-shutdown marker on
  /// orderly exit. `null` when a test injected an engine (no disk in tests) or a
  /// notice center (it owns its own recorder).
  SessionLog? _sessionLog;

  /// The session-log boot's crash verdict (design §6, issue #272), set on the
  /// production path and handed to the workstation to surface. `null` when a test
  /// injected a notice center (no disk boot ran); a test can still inject its own
  /// via [PhiApp.crashReport].
  Future<CrashReport?>? _crashReport;

  /// The `SYS` chip's sampler: the injected one, else the host OS's on the
  /// production path, else none (an injected engine with no sampler).
  ThreadCpuSampler? _threadCpuSampler;

  /// Set once [_shutdownForExit] has run, so it runs at most once.
  bool _exitShutdownDone = false;

  late final SessionState _session;
  late final bool _ownsSession;
  late final ProjectController _projectController;
  late final bool _ownsProjectController;
  late final ProjectDirectoryPicker _directoryPicker;

  /// The single settings owner backing a self-built [_projectController]. Held
  /// only so it can be disposed with the controller; `null` when a controller
  /// was injected (the test owns its own settings controller).
  AppSettingsController? _ownedAppSettings;

  @override
  void initState() {
    super.initState();
    // Register the built-in patcher node types before anything can lay out a
    // patch (issue #461). A project reopened at launch has its editor rebuilt
    // from the live instance long before the Patcher surface mounts, and the
    // controller sizes every node from this registry — an empty one measures
    // GUI nodes as one-line object boxes. Idempotent, so the surface's own
    // call stays harmless.
    registerBuiltInPatcherNodes();
    _threadCpuSampler = widget.threadCpuSampler;
    final injectedEngine = widget.engine;
    if (injectedEngine != null) {
      _engine = injectedEngine;
      _ownsEngine = false;
    } else {
      _threadCpuSampler ??= HostThreadCpuSampler.create();
      // First touch of the engine: point libYSE's own log file at the per-user
      // logs folder, so it never leaves a `YSElog.txt` in the folder Phi was
      // launched from (issue #594). It has to run before anything below
      // reaches `package:yse`.
      EngineLogFile.production().pin();
      // Composition root: build the shared Code evaluator *before* the engine
      // (issue #314). Real Python end-to-end when the engine build has CPython,
      // else the no-op — gated behind the bridge factory so this layer never
      // imports `package:yse`. Skipped when a test injected an evaluator.
      final CodeEvaluator evaluator;
      if (widget.codeEvaluator == null) {
        evaluator = _ownedCodeEvaluator = buildCodeEvaluator();
      } else {
        evaluator = widget.codeEvaluator!;
      }
      // Wire the live name-table mirror to that same evaluator (issue #314): on
      // a Python build, creating / renaming a mix/clip/voice entity — and the
      // boot-time full sync — repopulate the interpreter's `phi` name table, and
      // the pushes ride the same ordered queue as user blocks. The bridge
      // factory falls back to the no-op on a Python-less build. The `phi` library
      // itself goes in first, each time the engine starts (issue #718).
      _engine = PhiEngine.production(
        registryMirror: buildRegistryMirror(evaluator),
        liveCodeLibrary: liveCodeLibraryOf(evaluator),
      );
      _ownsEngine = true;
      // Production only: mirror the unified log to a per-session file under
      // the per-user logs folder (design §2). Skipped when a test injected a notice
      // center — it owns its own recorder and wants no disk. Booting is
      // fire-and-forget; early entries that predate it stay in the ring buffer.
      if (widget.noticeCenter == null && widget.sessionLog == null) {
        final sessionLog = SessionLog(files: RealLogFileStore());
        _sessionLog = sessionLog;
        // Capture the boot's crash verdict (design §6, issue #272): a non-null
        // report means the previous session left no clean-shutdown marker. The
        // workstation awaits it to surface the crashed-last-session notice.
        _crashReport = sessionLog.boot();
      }
    }

    // An injected session log (tests) replaces the production one; the test
    // boots it itself.
    _sessionLog ??= widget.sessionLog;

    final injectedSession = widget.session;
    if (injectedSession != null) {
      _session = injectedSession;
      _ownsSession = false;
    } else {
      _session = SessionState();
      _ownsSession = true;
    }

    final injectedController = widget.projectController;
    if (injectedController != null) {
      _projectController = injectedController;
      _ownsProjectController = false;
    } else {
      final appSettings = AppSettingsController(RealAppSettingsStore());
      _ownedAppSettings = appSettings;
      _projectController = ProjectController(
        session: _session,
        settings: appSettings,
        storeFactory: (directory) => RealProjectStore(
          Directory(directory),
          codecs: defaultEntityCodecs(),
          groupPayloadKinds: defaultGroupPayloadKinds(),
        ),
        journalStoreFactory: (directory) =>
            RealJournalStore(Directory(directory)),
        seedRegistry: seedDefaultProject,
        addMissing: addMissingEntities,
      );
      _ownsProjectController = true;
    }
    // Boot audio straight onto the stored device (design §5, issue #449). The
    // engine opens it as it starts — and locks its sample rate there (#443) —
    // while the settings controller only loads once the shell is up, too late.
    // So read the stored audio section synchronously, without adopting it, and
    // hand it over first. The only boot path: the shell no longer re-applies it.
    _engine.requestBootAudio(
      _projectController.settingsController.readStoredSync().audio,
    );
    _engine.start();
    _directoryPicker =
        widget.directoryPicker ?? const FileSelectorProjectDirectoryPicker();
  }

  /// The orderly shutdown for a granted OS close (issue #462), handed to the
  /// workstation's exit path. The embedder ends the process as soon as the exit
  /// is answered, without tearing the widget tree down — so [dispose] never runs
  /// on a real close, and neither did the engine stop nor the clean-shutdown
  /// marker that used to live only there. Stops the engine first (audio device,
  /// native voices and patchers closed in order rather than torn from under a
  /// running audio thread at process exit — that segfaulted on Linux), then
  /// writes the marker, so a crash in the teardown still reads as a crash at
  /// the next boot. Stopping an injected engine too is deliberate: the process
  /// is ending either way, and `stop` is idempotent for its owner's later
  /// `dispose`.
  Future<void> _shutdownForExit() async {
    if (_exitShutdownDone) return;
    _exitShutdownDone = true;
    // Also waits for the files a patch was still writing (issue #611).
    await _engine.stop();
    await _sessionLog?.close();
  }

  @override
  void dispose() {
    // The controller listens to the session, so dispose it before the session.
    if (_ownsProjectController) {
      _projectController.dispose();
      // The project controller listens to the settings owner; dispose it after.
      _ownedAppSettings?.dispose();
    }
    if (_ownsEngine) {
      // `dispose` is `stop` plus the timers, streams and notifiers `start` did
      // not create — the recovery supervisor's retry timer among them (issue
      // #410). Stopping alone left those alive for the life of the process
      // (issue #407). Fire-and-forget: the widget is going away regardless.
      unawaited(_engine.dispose());
    }
    _ownedCodeEvaluator?.dispose();
    // Mark this session's orderly shutdown (design §2, §6): the marker's
    // presence at the next boot means we did not crash. Fire-and-forget — the
    // widget is going away regardless.
    final sessionLog = _sessionLog;
    if (sessionLog != null) unawaited(sessionLog.close());
    if (_ownsSession) {
      _session.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Phi',
      debugShowCheckedModeBanner: false,
      theme: buildPhiTheme(),
      home: Workstation(
        engine: _engine,
        session: _session,
        projectController: _projectController,
        directoryPicker: _directoryPicker,
        autoStartProject: widget.autoStartProject,
        midiFileIo: widget.midiFileIo,
        codeEvaluator: widget.codeEvaluator ?? _ownedCodeEvaluator,
        customTransformRegistry: widget.customTransformRegistry,
        layoutController: widget.layoutController,
        commandRegistry: widget.commandRegistry,
        noticeCenter: widget.noticeCenter,
        sessionLog: _sessionLog,
        crashReport: widget.crashReport ?? _crashReport,
        onExit: _shutdownForExit,
        threadCpuSampler: _threadCpuSampler,
      ),
    );
  }
}
