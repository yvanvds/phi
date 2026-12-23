# Phi — Project Overview

> Read this at the start of any session before exploring code. Updated after
> structural changes; refresh with the `project-overview-update` skill when
> the diff vs `git log` grows.

## What this is

Phi is a flexible workstation for live electronic music performance — see
[phi-vision.md](phi-vision.md) for the full vision. Personal years-long
project, Windows and Linux (x64) desktop (`windows/`, `linux/` runners; Linux
since issue #454). The 3D Scene view runs on Flutter GPU via `flutter_scene`
(#455).

## Stack at a glance

| Layer        | Tech                                                  |
|--------------|-------------------------------------------------------|
| Audio engine | C++ (`yse-soundengine`)                               |
| FFI bridge   | `dart-yse` — Dart wrapper, package name `yse`         |
| UI shell     | Flutter, pinned master revision (`.fvmrc`, #478), Windows + Linux x64 desktop; Material widgets from `package:material_ui` |
| Design       | Dart tokens derived from `design system/colors_and_type.css` |
| 3D viewport  | `flutter_scene` on Flutter GPU (Impeller) — `FlutterSceneRenderer` (#455; macbear_3d removed in #456) |
| Scripting    | Python with DSL (Phase ≥ 2 — not yet)                 |

`yse` is consumed from pub.dev (`^0.5.0`, libYSE 3.4.0; bumped in #685). Its native-assets
build hook downloads the pinned engine release and bundles `libyse.dll` plus
its runtime DLLs next to the executable on Windows (`libyse.so` into
`bundle/lib/` on Linux, which links libsndfile/portaudio/alsa/jack from the
system; RtMidi is inside the engine), locally and in CI; `YSE_DLL_PATH`
(a directory) overrides it for a local engine build. The `dart-yse` source
checkout at `d:\dart-yse` is only needed to work on the wrapper itself.

## Toolchain

Phi tracks a **pinned Flutter master revision**, not a stable release (#478):
it builds on Flutter's experimental multi-window API, which is master-only and
behind `flutter config --enable-windowing` (the #296 re-evaluation, fired
early on purpose). Returning to beta/stable once the API is public and on by
default is tracked in #554. The pin is the 40-char commit in `.fvmrc` at the
repo root (`{"flutter": "<sha>"}`, the FVM format). Every "Set up Flutter" step in
`ci.yaml` (three jobs) and `integration.yaml` reads it via
`flutter-version-file:` with `channel: master`, then runs
`flutter config --enable-windowing`. On master the action `git clone`s
flutter/flutter, which needs long paths on Windows, so the Windows jobs set
`git config --global core.longpaths true` first.

Current pin: `934720261be051307da25be7911628d61ccb8b72` (2026-11-03),
`flutter --version` `3.50.0-1.0.pre-376`, Dart `3.15.0-101.0.dev`.

Windowing API available at this pin. Import
`package:flutter/src/widgets/_window.dart` (and
`package:flutter/src/foundation/_features.dart` for `isWindowingEnabled`)
under `// ignore_for_file: invalid_use_of_internal_member,
implementation_imports`: every name is `@internal` and throws
`UnsupportedError` while the flag is off.
- `WindowController` (factory `WindowController({size, constraints, title,
  delegate})` and `WindowController.shrinkWrap`) plus the `Window` widget.
  These were `RegularWindowController` / `RegularWindow` in earlier builds.
- `WindowControllerDelegate`, for lifecycle such as close requests.
- `DialogWindowController` / `DialogWindow`, `PopupWindowController` /
  `PopupWindow`, `TooltipWindowController` / `TooltipWindow`,
  `SatelliteWindowController` / `SatelliteWindow`.
- `WindowScope` (the controller from inside a window), `WindowingOwner`
  (`WidgetsBinding.instance.windowingOwner`), `WindowRegistry` /
  `WindowEntry` / `WindowManager`.
- `runWidget` and `View` (public `package:flutter/widgets.dart`).

The flutter-material split also landed on master:
`package:flutter/material.dart` is deprecated, so Phi depends on
`material_ui` (pub.dev) and imports `package:material_ui/material_ui.dart`
everywhere. Its classes are copies, not re-exports, so a dependency still on
the legacy library (`re_editor`) sees a different `Theme` and `Material`
than Phi's. Don't rely on theme fallbacks inside such a package, and give
Phi widgets their own `Material` when it hosts them (see
`PhiCompletionListView`).

**Linux engine caveat.** Every master build since the clang roll of
2026-09-12 (flutter PR 192607) ships a `libflutter_linux_gtk.so` that exports
LLVM libunwind's `_Unwind_*` / `unw_*` symbols. Those shadow libgcc_s for the
whole process, so a `pthread_cancel` crashes: PipeWire cancels its loop thread
whenever libYSE closes the audio device, which killed Phi on every engine
restart and on exit.
`linux/runner/CMakeLists.txt` therefore links `libgcc_s` first, ahead of the
engine and the plugins. `integration_test/control_plane_real_bus_tap_test.dart`
catches a regression when run on Linux. CI runs it on Windows only, so run it
locally on each bump. Drop the workaround once
`nm -D --defined-only libflutter_linux_gtk.so | grep _Unwind_` comes back
empty.

**Linux frames on Wayland (#757).** At the pin, the engine has GTK repaint the
whole window on the CPU for every Flutter frame, though Flutter's subsurface
hides all of it: about 11 ms per frame at 2880x1800.
`linux/runner/wayland_frame_commits.cc` drops that repaint and commits the
window's surface itself, for every native window. It relies on the name of the
engine's private widget (`FlViewRendererSubsurface`), and if that changes the
repaint returns without an error. Drop the file once the pin has
flutter/flutter#195287 (2026-11-19), which fixes this in the engine. At that
time, check second native windows on Wayland first: flutter/flutter#198260
(black) and #198318 (crash on closing) were open in December 2026.

**Linux windows on X11 (#556).** GTK draws with GLX there and the engine with
EGL, and a thread can hold a context of only one of the two. The pinned engine
uses EGL on the GTK thread when a view is realized and when it is freed, and
can leave its context behind; the next GTK paint then ends the app with a GLX
`BadAccess`. `linux/runner/x11_gl_contexts.cc` wraps those two functions of
the engine's private widget (`FlViewRendererOpenGL`) and puts the thread's
contexts back after each, for every native window.
`integration_test/native_windows/window_gl_context_test.dart` fails without it.
CI runs that folder on Windows only, where the test is skipped, so run it
locally on each bump. Drop the file once the pin has flutter/flutter#198295
(2026-12-10), which moves that work to the raster thread, and keep the test.

**Bumping the pin** (its own PR, labelled `ci:integration`):
1. `git -C ~/flutter-master fetch origin` and
   `git -C ~/flutter-master checkout <sha>`, detached at a recent master
   commit. A full clone with tags is required, because the version comes
   from `git describe`.
2. From inside `~/dev/phi`, `flutter --version` must report `<sha>`. That
   needs the shim map line `/home/phi/dev/phi /home/phi/flutter-master` in
   `~/.config/flutter-sdk/map`; see CLAUDE.md "Running locally".
3. Write `<sha>` into `.fvmrc`. Set `pubspec.yaml`'s `environment:` floors to
   that revision: `flutter: ">=<framework version>"` and
   `sdk: ^<Dart version>`.
4. Run `flutter pub get` to regenerate `pubspec.lock`; CI enforces it with
   `--enforce-lockfile`.
5. Run the gates: `dart format`, `flutter analyze`, the full `flutter test`,
   `flutter build linux`, and integration files headless (always including
   `control_plane_real_bus_tap_test.dart` and
   `native_windows/window_gl_context_test.dart`, see the Linux notes above).
   Fix new deprecations, check that the windowing names above still exist, and
   whether the three Linux workarounds above can go.
6. Update the "Current pin" line and the API list in this section.

Machines without the shim can use any master clone at the pin, or
`fvm use`, which reads `.fvmrc`.

## Layered folder structure under `lib/`

One-way dependency flow — top depends on bottom, never the reverse.

```
main + app          (orchestration)
├── shell           (workstation chrome)
├── surfaces        (Scene · Patcher · Code · State · MIDI · Racks · Mix)
├── engine          (PhiEngine façade + bridge over package:yse)
├── design          (tokens + reusable widgets — no domain knowledge)
├── domain          (pure-Dart models — session/ wired; more arrives later)
├── platform        (OS facilities outside the engine — per-thread CPU
│                    sampling over procfs / kernel32, issue #24; pure Dart +
│                    dart:ffi, no Flutter, no package:yse)
└── core            (cross-cutting helpers — `Clock` wall-clock seam,
                     `PerUserFolders` settings/logs folder resolver)
```

## Current phase

**Phase 1 — Audio hello-world + workstation chrome.** Implemented:
- Design tokens (colors, type, spacing, motion, radii) in `lib/design/tokens/`
- Theme in `lib/design/theme.dart`
- `PhiDragDevices.editing` in `lib/design/gestures/`: the `supportedDevices` of
  every `GestureDetector` whose drag changes something, so that a touchpad scroll
  over it does not (issue #733)
- Widget library: `PrimaryButton`, `PeakMeter`, `Capsule`, `PhiToggle`,
  `InlineEditableText`, `TransportButton`, `RailButton`, `StatusChip`,
  `PhiFader`, `ChannelStrip`, `PhiSelect` (token-first dropdown — flat or
  host-grouped options, keyboard nav, disabled state; issue #153) +
  `PhiChecklistRow` (label + checkbox + trailing slot)
- `PhiEngine` façade over a `YseGateway` interface (`RealYseGateway` for
  production, `FakeYseGateway` for tests). Owns the master + N user
  `MixerChannel` instances and exposes add/remove/volume/mute/solo;
  mute/solo are collapsed to an effective gateway volume since YSE has no
  native notion of them. Since issue #150 `YseGateway` also carries the
  **device surface** the settings epic (design `settings-and-devices.md`)
  consumes: `audioDevices()` hands out FFI-free `AudioDeviceDescriptor`s (name +
  host identity, reported rates/buffers/latencies) from the engine's **last
  enumeration** — a snapshot that cannot be rescanned while a stream is open,
  so an unplugged device keeps its entry and a newly plugged one is invisible
  until `refreshDevices()` (yse 0.2.0) runs with nothing open (issues #412,
  #445) — `openAudioDevice()` does the
  `closeCurrentDevice`+`openDevice` live-swap (throwing a bridge-level
  `AudioDeviceException` the caller falls back on), and
  `activeAudioState()` reads back the live device state — the `SpeakerLayout`
  domain enum maps to yse's `ChannelType` only inside the bridge.
- `SessionState` in `lib/domain/session/` — pure-Dart cross-cutting state
  (transport intent, projection, scene name)
- Workstation chrome: top toolbar (wordmark, inline-editable scene name,
  play/stop transport, time-domain placeholder, projection toggle), left
  rail (6 buttons, only Mix enabled), bottom status (LIVE dot, CPU + drops),
  right inspector (tap to expand 28→320px, hosts a master-volume fader)
- Shell layout — dockable single-instance surfaces in a split tree (design
  `docs/design/shell-layout.md`, epic #249). The pure-Dart layout domain
  (`lib/domain/shell_layout/`, issue #250) — `ShellLayout` over a `LayoutNode`
  split tree of tab-stack `LayoutPane`s + `LayoutSplit`s, with split / join /
  move / reorder / activate / close / resize ops, fraction geometry, JSON
  round-trip and fit-fallback. Issue #251 wired it into the centre: a shell-side
  `ShellLayoutController` (`lib/shell/layout/`, `ChangeNotifier`) owns the tree +
  the active pane and turns the **rail into identity + summon** (a tap focuses a
  surface wherever it is docked, or opens it in the active pane if closed);
  `SplitTreeView` renders the tree into nested rows/columns and `SurfacePane`
  renders each pane's resident tab stack (active tab paints, others stay mounted
  offstage). Each surface is wrapped in a stable `GlobalKey` so a **dock move
  re-parents its element rather than rebuilding it** — its state survives the
  move; Scene stays the exception (mounted only while it is the visible tab). Behaviour-neutral default: one pane, Mix open —
  the app looks identical until the performer splits (drag-to-dock UI + tab
  strips are #252). `Workstation`/`PhiApp` accept an injected controller so a
  dock move is driveable end-to-end. Issue #253 persists the arrangement in the
  **project manifest** (`ProjectManifest.layout`, journal-free): the
  `ProjectController` owns the `ShellLayout` as manifest state — the shell's live
  controller pushes edits in through `ProjectController.updateLayout` (dirties
  the manifest so save/autosave picks it up, but never journals and is not
  undoable), and on New/Open the controller bumps a `layoutRestored` signal the
  shell listens to, adopting the restored layout into its live controller with
  `ShellLayout.fit` (clamps splitter fractions, drops unknown surfaces). Recovery
  replay never touches it — layout is workspace arrangement, not authored
  content, so the manifest's last save wins (design §3, §7 decision 1).
  Issue #254 adds the **command registry + palette overlay** (`lib/shell/commands/`,
  design §4). A `PhiCommand` value type (id · title · category · optional
  `CommandShortcut` · enabled-predicate · `invoke`) is registered into a
  `CommandRegistry` (ChangeNotifier) the workstation seeds with the shell commands
  — surface summon (one per rail identity), transport play/stop (enabled-gated on
  what plays, through the `ShellTransport` the toolbar uses too), projection toggle, and, when the project stack is wired,
  project ops + settings — each `invoke` reusing the *exact* callback the
  rail/toolbar/menu already runs, so the palette is a launcher, never a second
  implementation. `CommandRegistry.invoke` routes execution and records recents;
  `shortcutBindings()` exposes the default map as `{ShortcutActivator:
  VoidCallback}` for issue #255 to fold the app's bindings in. A pure `CommandSearch`
  (`command_search.dart`, no Flutter) ranks a query: empty → every enabled command
  recents-first then registration order; non-empty → a subsequence fuzzy match over
  title (then, weaker, category) rewarding contiguous runs + word-starts, best score
  first, ties toward the more recently used. `CommandPalette` is the Ctrl+Shift+P /
  F1 overlay (`showDialog`, top-anchored) — an autofocused field whose focus-node
  `onKeyEvent` intercepts arrows/enter/escape ahead of the text editing shortcuts,
  disabled commands hidden, matched glyphs highlighted, the shortcut chord shown per
  row. `Workstation`/`PhiApp` accept an injected registry; the shell owns one
  otherwise. Covered by unit tests (registry, pure search, shortcut label/activator),
  a `CommandPalette` widget test (open · filter · disabled hidden · keyboard nav ·
  Enter/tap invoke · recents float · shortcut render), and an end-to-end
  `command_palette` integration test (Ctrl+Shift+P → filter → Enter summons MIDI;
  play then reopen shows the now-enabled Stop; F1 opens).
  Issue #487 adds the **keyboard shortcuts overlay** (`lib/shell/shortcuts/`):
  `KeyboardShortcutsOverlay` (Ctrl+/, alias Ctrl+numpad-/, the
  `view.keyboardShortcuts` command and the File menu's "Keyboard Shortcuts"
  item) lists `ShortcutHintSection`s — the focused surface's table first, then
  Global (read live off the registry, aliases included), the other surfaces and
  "Lists & dialogs" — with a filter reusing `CommandSearch.score`
  (`ShortcutFilter`). `ShortcutHint` / `ShortcutHintSection` are pure data in
  `lib/domain/shortcuts/`; each surface declares its local table next to its key
  handler (`surfaces/patcher/patcher_shortcut_hints.dart`,
  `surfaces/midi/piano_roll_shortcut_hints.dart`,
  `surfaces/code/code_shortcut_hints.dart`), and `ShortcutCatalog` is the one
  place that gathers them all — the source the user docs' shortcut page (#486)
  is checked against. Rail tooltips read `Patcher (Ctrl+2)` off the registry;
  panic shows `F12`; an empty patch in edit mode shows "double-click or N to
  add an object".
- Settings dialog (`lib/shell/settings/`, design `settings-and-devices.md`
  §6, issues #154 + #151): a modal overlay (no rail button, no OS window) opened
  from the File menu's `Settings…` item, with a left section list (AUDIO · MIDI ·
  PROJECTS · DIAGNOSTICS) and no OK/Cancel — every control applies immediately.
  All four sections now carry fields:
  - **AUDIO**: `PhiSelect` pickers for output device (grouped by host), sample
    rate + buffer size (from the *selected* device's reported lists, "device
    default" first), and speaker layout, plus a live read-back of the active
    rate / buffer / latency. Each change goes through `PhiEngine.switchAudioDevice`
    — the *only* device path (issue #405): `PhiEngine.start()` brings the platform
    default up (it takes no settings, since the engine enumerates hardware only
    while opening a device, #403) and the shell applies the stored choice through
    the same switch once settings have loaded. On success the new `AudioSettings`
    persists through the
    single `AppSettingsController` (§7), on failure the coordinator reverts to the
    previous working device and the picker snaps back (§9.3). `PhiEngine` exposes
    `audioDevices()` / `activeAudioState()` so the dialog reaches the device
    surface without touching the gateway. `activeAudioSettings` is **nullable**
    (issue #408): `null` means *no device is open at all* — the total loss where a
    switch and its revert both failed, or a boot on a machine whose engine came up
    device-less — and is deliberately not spelled as an empty `AudioSettings`,
    which already means "the platform default is open". Every reader renders it as
    "no device" through the one shared `DiagnosticsReport.describeDevice`, so the
    DIAGNOSTICS row and the pasted bundle can never name an output the engine is
    not on.
  - **Device-loss recovery** (issue #410, `audio_device_recovery.dart` +
    `audio_recovery_status.dart` in `lib/engine/bridge/`): the engine's own
    `setAutoReconnect` is **off** — under libYSE 2.4 it reopened the default
    device on every control tick; yse 0.2.0 fixed that, and #445 re-evaluated
    and kept Phi's own supervisor (it settles on the default *with a notice* and
    refreshes the device list each attempt). `AudioDeviceCoordinator` supervises. It
    watches for the loss on the telemetry tick (`observeLiveState` — libyse has no
    device-change event, so `activeSampleRate == 0` is the only signal) as well as
    on the failure exits of `switchTo`, then runs a **bounded** `AudioDeviceRecovery`:
    eight refresh + `openAudioDevice` attempts over about two minutes (so a device
    plugged in after boot is found too), the performer's device
    first and the platform default second, standing down the moment a stream comes
    up and raising a give-up notice when the budget is spent. `PhiEngine.audioRecovery`
    publishes the run as an `AudioRecoveryStatus`, which is what lets the status
    chip mean two different things: **RECONNECTING** while attempts remain,
    **NO AUDIO** only once recovery is manual.
  - **MIDI** (`midi_settings_section.dart`): an output-port `PhiSelect` (stored by
    name) and an input-port `PhiChecklistRow` list with a per-port `MidiActivityDot`.
    Changes persist through `AppSettings.withMidi` and push to `PhiEngine.applyMidiSettings`,
    which sets the player's output-port *name* (`EngineMidiController` resolves it to
    a device index each open, so a replug keeps working — replacing the old hard-coded
    port 0) and opens the enabled input ports. `PhiEngine` exposes `midiOutputPorts()` /
    `midiInputPorts()` / `midiInputActivity`; the chosen output port is read back off
    `EngineMidiController.outputPortName` (issue #407 dropped the façade's duplicate).
  - **PROJECTS** (`projects_settings_section.dart`): an autosave-cadence field
    (`0` disables; `AppSettings.withAutosaveInterval`, applied on the next timer arm —
    `ProjectController` re-arms/disables) and recents management — per-entry remove,
    clear-all, and pin/unpin (`withoutRecentProject` / `withClearedRecents` /
    `withPinnedProject`). Pins float above recents in the File menu (mirrored via the
    controller's new `pinnedProjects` notifier), so a pin/remove shows there at once.
  - **DIAGNOSTICS** (`diagnostics_settings_section.dart`): read-only rows — libYSE
    version, resolved `YSE_DLL_PATH`, active device + host, audio-stall counter —
    with a copy button that writes a paste-ready block. Fed by
    `PhiEngine.engineVersion` / `engineLibraryPath` / `audioStalls`.

  Covered by unit (`AppSettings`/`MidiSettings` copy-withs, `EngineMidiController`
  output-port-by-name re-resolution), widget (each section's apply/persist + the
  dialog shell), and end-to-end `settings_dialog_audio` + `settings_dialog_sections`
  integration tests (open from the File menu → drive each section → persisted).
- Mix surface: horizontal rack of `ChannelStrip` widgets (master pinned
  right, user strips left). Header has a `+` to add channels and the
  `System.audioTest` toggle. Each strip carries voice-swatch + name + fader
  with overlaid peak meter + mute/solo buttons. A user strip's header name is
  inline-editable and carries a `×` remove control (issue #141) — the master
  strip has neither. Beneath each leaf strip and group-bus header sit an
  **INSERTS** area (the ordered `fx.` insert chain — place / reorder / remove /
  move-with-impact, issue #212) and a **SENDS** area (aux sends to return buses);
  see the racks-epic and mix-epic entries below.
- Scene surface: renderer-agnostic `SceneRenderer` bridge in
  `lib/engine/bridge/`. Production wires `FlutterSceneRenderer` (issue #455):
  [`flutter_scene`](https://pub.dev/packages/flutter_scene), a 3D engine on
  Flutter GPU, so it draws through Impeller on Linux and Windows alike with no
  native plugin (the `macbear_3d`/`flutter_angle` proof of concept was removed
  in #456: its Linux plugin did not build). Both runners turn Flutter GPU on as
  a project setting (`fl_dart_project_set_enable_flutter_gpu`,
  `DartProject::set_enable_flutter_gpu`), so release builds keep it; the
  engine's own build hook compiles its shaders with the SDK's `impellerc`.
  The pieces, one per file: `FlutterSceneSpace` maps Phi's right-handed +Z-up
  scene space onto the engine's left-handed +Y-up world by swapping Y and Z
  (so the picture is not mirrored) and folds that swap into the view-projection
  the pick ray uses; `FlutterSceneGraph` owns the engine `Scene` — pooled
  unlit core + translucent halo spheres per agent in its voice colour, a
  selection shell, a faint ground grid, linear tone mapping and a soft bloom;
  `SceneOrbitCamera` (pure, Phi space) holds the orbit pose; and
  `ScenePointerController` (pure) turns pointer events into picks, grabs,
  orbit, pan and zoom. `FlutterSceneView` hosts the engine's `SceneView` with
  `autoTick: false` and redraws on demand from the renderer's `changes`
  notifier, so an idle Scene schedules no frames (and `pumpAndSettle` settles).
  The engine resources load when the view first mounts, not at boot. Where
  Flutter GPU is off — notably the `flutter test` runner, which has no
  Impeller — the renderer reports `SceneViewStatus.unavailable` and the view
  shows a "3D view unavailable" notice while the seam keeps accepting calls.
  Pointer picking + grab (issue #86, surface half of #82): a left press
  unprojects the pointer into a world `PickRay` via the pure `SceneUnproject`
  (screen→world math over `FlutterSceneSpace.viewProjection`), asks
  `SceneField.pick` which agent sits under it, and — on a hit — selects + grabs
  it (drag → `moveGrabTo` on a camera-facing plane at the agent's depth →
  `releaseGrab`); a miss clears the selection and orbits, right/middle-drag
  pans, the wheel zooms, two fingers on a touchpad pan and a pinch zooms
  (`touchpadUpdate`, issue #735). The Scene surface implements the renderer-agnostic
  `ScenePickHandler` seam (forwarding pick/grab to `EngineMidiController`,
  which owns the shared field, so mouse and code grab the same agents) and
  owns selection: the selection shell (`FlutterSceneGraph.setSelection`)
  tracks the picked agent's live position, refreshed by the surface's own
  gated ticker. Field *motion*, though, is stepped by the player's one frame
  ticker in all cases as of issue #103 — a grab starts that ticker even on a
  stopped transport — so the surface no longer owns a separate
  `stepFromSurface`, and the old play/stopped stepping split is gone. The pure
  math, camera and pointer controller are unit-tested, the surface wiring is
  widget-tested behind fakes, and `integration_test/scene_3d_view_test.dart`
  runs the real renderer (headless under Xvfb on Linux): it reads the drawn
  pixels back to check each agent's colour sits where the pick math projects
  it, then clicks, grabs, orbits and zooms through the real pointer path.
  `integration_test/native_windows/scene_audience_window_test.dart` (#297) does
  the same draw check in a second native window, including the pixels that
  window shows on the display; the result and the caveats for the projected
  audience view are in [design/shell-layout.md](design/shell-layout.md) §5.6.
  Issue #90 adds a
  debug-only **pick demo** toggle on the Scene surface: the playback demo's
  notes are too short and clustered to click by hand, so flipping the toggle
  calls `EngineMidiController.loadSceneDemo` — seeding a handful of long-lived,
  well-separated static agents (`pickDemoAgents`, `lib/domain/scene/`) into the
  shared field so pick/select/grab can be exercised at leisure; toggling off
  (or a transport stop) clears them.
- Code surface: `re_editor`-backed Python editor with custom
  Phi-flavoured highlight theme, projected view (full-line comments
  stripped, blank-line runs collapsed) driven by
  `SessionState.projection`, and Ctrl+Enter dispatching the block under
  the cursor to a `CodeEvaluator` abstraction. Issue #232 makes it real:
  `RealCodeEvaluator` runs blocks through the engine's embedded CPython
  (`LiveCoding.run`) and republishes `LiveCoding.errors` as `EvalStderr`
  frames; the app wires it in production when the build has Python
  (`buildCodeEvaluator()` gated on `LiveCoding.enabled`), falling back to
  `NoOpCodeEvaluator` otherwise (tests keep the no-op default). The header
  carries a **`fresh` toggle** (off by default — layering; on prefixes each
  evaluation with `yse.cancel_all()`) with a visible mode indicator, and an
  inline **traceback strip** pinned under the editor renders the newest
  Python error verbatim (`PythonTraceback` parses the `"<script>"` line),
  turning the eval flash red when it maps onto the just-run block —
  callback-origin tracebacks (no matching editor line) still render. The
  `RealRegistryMirror` production wiring (live `phi` name table) is deferred
  to #314. Issue #235 gives scripts a home in the registry: a new `code.`
  entity kind whose payload is a `CodeScript` (source text under one `source`
  key; `lib/domain/code/`, `CodeScriptCodec` at schema v1, registered in
  `defaultEntityCodecs`) — so a saved script reopens byte-identical, and the
  `phi` library models no `code` namespace (the mirror silently ignores the
  kind). A fresh project is seeded with `code.scratch` (its source the shared
  `codeScratchSource`, also the surface's project-less fallback) so the editor
  is never empty. A **script library panel** (`CodeLibraryPanel`, mirroring the
  MIDI clip library, minus play/loop) docks on the Code surface's left, driven
  by a `CodeLibraryController` (`lib/engine/state/`, ChangeNotifier over the
  `code.` namespace): the tree, new / duplicate / rename-refactor / delete
  (+ groups, drag-regroup / reorder — the usual registry affordances via the
  journaled command layer), and **select-to-open** (the editor swaps its content
  to the picked script; an in-flight edit to the previous one is flushed first —
  the ordinary dirty-tracking guard). Edits are **coalesced per idle pause**:
  typing restarts a debounce, and the settled burst journals one
  `UpdateEntityPayloadCommand` (de-duped by content), never one per keystroke.
  Evaluation is unchanged — what has been evaluated is performance state, never
  persisted. The surface takes an optional `libraryController`; without one (the
  bare Phase-1 path) it stays a single seeded buffer with no panel. Covered by
  unit (`CodeScript`, `CodeLibrary` + byte-identical save/load round-trip,
  `CodeScriptCodec`), controller, and `CodeLibraryPanel` widget tests, plus an
  end-to-end `code_library` integration test (scratch shows → add a script →
  type → save → a second launch restores the source verbatim; selection swaps
  the editor content). Issue #236 adds **registry-driven completion** (no LSP):
  a pure-Dart `PhiCompletionResolver` (`lib/domain/code/completion/`) turns the
  text left of the cursor into rows — a `phi` namespace + dot (`voice.`) lists
  that kind's entities and groups from the live registry (Phi-flavoured: voice
  colour tokens, clip bar-lengths, group markers), a group dot (`clip.drums.`)
  narrows to its members, and an entity dot (`voice.bells.`) offers a **static
  method table** (`phiMethodTable`, a checked-in artifact mirroring the `phi`
  library's `_VERB_NAMES`, guarded by a drift test); a non-`phi` line resolves to
  `null` so plain Python typing is untouched. It hosts in `re_editor`'s
  autocomplete hook via a `PhiCompletionPromptsBuilder` + a `PhiCompletionListView`
  overlay (`lib/surfaces/code/completion/`, keyboard nav + identifier-only
  insertion), wired into `CodeEditorView` from the engine's live registry.
  Covered by resolver unit tests, the drift guard, prompts-builder / list-view /
  editor-wiring widget tests, and an end-to-end `code_completion` integration
  test (real seeded project → each namespace resolves its real entities, a leaf
  the method table, a plain line nothing).
- MIDI surface — editable piano roll plus a 250px transformation-chain
  sidebar of eight chips. Domain in `lib/domain/midi/`: pure-Dart
  `MidiNote` / `MidiClip` (now **mutable**) / `MidiTransform` +
  `MidiTransformChain` (ChangeNotifier). `MidiNote.pitch` is a **fractional**
  MIDI number (issue #36): `60.5` sits a quarter-tone above middle C, so a clip
  carries microtonal / just-intonation tunings through the whole chain; whole
  numbers behave exactly like the old `int` pitch. Four pitch transforms work
  end-to-end — `TransposeTransform`, `ScaleConformanceTransform` (snaps to a
  `ScaleTuning` — a cents-per-degree table, so non-12-TET scales like just
  intonation and arbitrary/non-octave tunings work; `.diatonic` builds one from
  a `MusicScale`; tie-break upward), `InversionTransform` (mirrors pitch around
  a fractional axis, keeping the fractional result), and
  `SpectralMappingTransform` (arbitrary pitch→fractional-pitch lookup table). Four time transforms follow (issue #32):
  `QuantizationTransform` (gravity-weighted snap to a beat grid — wired into
  the default chain), `StretchTransform` (scale start+duration by a factor),
  and the seedable/reproducible `HumanizationTransform` (±jitter on start and
  velocity) and `ProbabilisticSkipRepeatTransform` (per-note skip / echo
  draws) as library code awaiting UI. Three voice transforms (issue #33):
  `VoiceRoutingTransform` (ordered first-match `VoiceRoutingRule`s — pitch
  range, velocity range, or 1-based scale degree — assign `MidiNote.voice`, a
  `voice.` registry address string (issue #205); wired into the default chain as
  `route · voice.default`), `VelocityToParameterTransform` (velocity →
  engine-parameter `ParameterEvent`s via a pure `VelocityCurve` callback — the
  `CodeEvaluator`-friendly seam; notes pass through untouched), and
  `SplittingTransform` (each note copied once per `SplitVoice` —
  voice/pitch-offset/velocity-scale layers). Three structural transforms
  (issue #34): `LoopTransform` (tiles notes across a loop window, fixed
  repeat count or fill-to-length, with a phase offset — wired into the
  default chain as `loop · 4 bars`), `ReverseTransform` (mirrors start times
  within a fixed window, preserving duration), and
  `ConditionalMutingTransform` (drops notes matching a declarative
  `NoteCondition` — a leaf `NoteFieldCondition` (field · comparison ·
  threshold over pitch/velocity/start — the note's voice is an address, not a
  comparable scalar, so it is not a field) or an `all`/`any`
  `NoteConditionGroup` of them; issue #109 replaced the bare `NotePredicate`
  callback with this serialisable model, keeping `NotePredicate` only as the
  evaluated keep-form, and still standing in for the future
  state-machine/scene-volume/code-variable read). The `spawn · agent @ p,v` chip is real as of issue #37:
  `AgentSpawnTransform` (voice-family) maps each note onto an `AgentSpawn`
  (position + voice + lifetime) while passing notes through untouched — the
  same control-vs-note seam as `VelocityToParameterTransform`. Position is
  three independent `SpawnAxis`es (`lib/domain/midi/spawn_axis.dart`), each a
  clamped linear remap of a `SpawnSource` (pitch / time / velocity / voice —
  the voice folded into a stable bucket by `voice_hash.dart`) into a spatial
  range; voice colour derives from the note's routed voice, and an optional
  constant `velocity` seeds the spawn's initial drift. During
  playback `EngineMidiController` reads the chain's active spawn transform and
  drives a new `SceneAgentSink` bridge (`lib/engine/bridge/`, implemented by
  `SceneRenderer`): each note-on spawns a live `SceneAgent`, its note-off
  despawns it, and stop clears the scene — so playing the demo clip populates
  the 3D Scene. As of issue #79 spawned agents are *live participants* rather
  than static points: a pure-Dart `SceneField` (`lib/domain/scene/`) owns the
  keyed agent set and a deterministic `step(dt)` that integrates each agent's
  `SceneAgent.velocity` (`position += velocity·dt`). The player routes
  spawns/despawns through the field and steps it each tick, pushing the moving
  set at the sink — the demo's `+Z` spawn drift makes agents visibly rise as
  they play (the scene camera's up axis is `+Z`, so `+Z` reads as up on
  screen; issue #89). Issue #80 adds **effect volumes**: an `EffectVolume` is a spatial
  region (`SphereVolume` or AABB `BoxVolume`) carrying a named effect + a send
  amount; the field holds a set of them and, each `step`, recomputes every
  agent's `SceneAgent.sends` (effect tag → amount) from its new position, so an
  agent picks up or drops a send as it drifts across a boundary. This is a
  *send* the DSP layer will later route, not a velocity force — the actual
  engine-bridge wiring (consuming `sends` into real effect routing) is a separate
  slice. `EngineMidiController` exposes `addEffectVolume` / `removeEffectVolume` /
  `clearEffectVolumes` / `effectVolumes` (issue #93), so the spawn→scene path
  routes spawned agents through placed volumes and volumes outlive a transport
  stop; pointer placement still waits on the Scene surface graduating.
  Issue #81 adds **scatter**: a `Scatter` (`lib/domain/scene/`) is a one-shot,
  seedable, bounded random impulse that kicks every live agent's position (and
  optionally velocity) apart; `SceneField.scatter` applies it in-place keeping
  keys, and `EngineMidiController.scatter` exposes it as a one-shot performer
  action that disperses the live set and pushes the throw to the sink — the UI
  trigger waits on the Scene surface graduating. The `domain · drum @ 124` chip is real as of issue #61:
  `DomainSubscriptionTransform` (time-family) resolves a `TimeDomain` by name
  through a `TimeDomainRegistry` and **binds the clip's transport clock** to it.
  Since issue #102 the subscription is a *clock choice, not a note rewrite*: it
  is the identity on the note stream and exposes `boundTempo`, which
  `EngineMidiController` runs the transport's domain clock at while the chip is
  active (the session tempo when unsubscribed) — so subscribing the demo phrase
  to `drum @ 124` plays it at 124 BPM without moving a single note beat, and a
  live tempo change never forces a re-push (`docs/timing-architecture.md` §4).
  An unresolved name binds nothing (`boundTempo == null` → the session tempo).
  `branch · state.break` stays a
  `StubTransform` in the linear chain, but the branching model it points to
  now exists (issue #35): `lib/domain/midi/graph/` adds `MidiTransformGraph`
  — see below. Performers can also **author their own** transforms from the
  Code surface (issue #37→#38, the registration-seam slice): a stable
  immutable `DslNote` (`lib/domain/midi/dsl_note.dart`) is the note shape a
  live-coded `def my_transform(notes)` sees, deliberately decoupled from the
  internal `MidiNote`; a `CustomTransformDefinition` names a hot-reloadable
  `DslTransform` function; `CustomTransform` (in `transforms/`) is a
  `MidiTransform` that holds the *definition* (not the raw fn) and bridges
  `MidiNote`↔`DslNote` in `apply`; and `CustomTransformRegistry`
  (ChangeNotifier) is the catalogue the DSL registers into. Re-registering the
  same name hot-reloads the function in place, so chips already in a chain keep
  their slot and active state and just run the new logic — hot-reload preserves
  chain state. The MIDI sidebar's `+` add-transform gesture is real as of issue
  #39: the header `+` opens a menu grouping every addable transform by family
  (pitch · time · voice · struct) — the built-in `BuiltinTransformCatalog`
  (`lib/domain/midi/`) plus the registry's custom transforms — and picking one
  appends a chip with sensible defaults (callback/table-driven built-ins get a
  passthrough default the performer edits later). Chips reorder by dragging a
  handle (`ReorderableListView` → `MidiTransformChain.reorder`) and carry a
  right-click context menu: remove, duplicate (`chain.insert` places the copy
  after the original), rename (labels now thread through
  `MidiTransform.copyWith({label})`; `CustomTransform` gains a per-chip label
  override), and **edit parameters…** (issue #71): every scalar transform
  exposes its editable params as `TransformParam` descriptors
  (`lib/domain/midi/transform_param.dart` — sealed `IntParam`/`DoubleParam`
  with optional bounds) plus a `MidiTransform.withParam(name, value)` mutation
  seam, and `TransformParamEditor` (`lib/surfaces/midi/`) renders one field per
  descriptor, applying each parse-valid keystroke live through
  `MidiTransformChain.replaceAt` so ghost and playback follow while the dialog
  is open. The five table/rule-list transforms (spectral map, routing rules,
  split voices, spawn axes, scale tuning) don't fit that scalar seam, so
  issue #95 gives each a dedicated **typed editor** under
  `lib/surfaces/midi/param_editors/` (a shared field vocabulary in
  `editor_fields.dart`, one per family, dispatched by
  `typed_param_editors.dart`, shown in the one `TransformParamDialog`); each mutates the chip in place through the
  transform's own `copyWith({…data field…})` — again live via
  `MidiTransformChain.replaceAt`. Issue #108 graduated the velocity→parameter
  transform into that same typed-editor set: its bare `double Function(double)`
  callback is now a declarative, serialisable `VelocityCurve`
  (`lib/domain/midi/transforms/velocity_curve.dart`) — a pure, immutable
  value-type carrying a `VelocityCurveShape` (linear / exponential / logarithmic
  / stepped) and an output range `[valueAt0, valueAt1]`, evaluated in
  `eventsFor`; a `VelocityCurveEditor` reshapes it live from the chip menu, so
  the catalogue's identity-curve default becomes meaningful through editing
  alone. Issue #109 did the same for the muting predicate: its bare
  `NotePredicate` callback is now a declarative `NoteCondition`
  (`lib/domain/midi/transforms/note_condition.dart`) — a leaf
  `NoteFieldCondition` or an `all`/`any` `NoteConditionGroup` — and a
  `NotePredicateEditor` builds it live from the chip menu, so no transform is
  callback-driven any more. Real Python is still
  a `NoOpCodeEvaluator`
  (issue #9's kernel decision is open), so the live-coding→registration
  handshake runs through `FakeCodeEvaluator` (now carrying an `onEvaluate`
  hook); the shell owns a shared registry passed to both the Code and MIDI
  surfaces, and `Workstation`/`PhiApp` accept injected evaluator+registry so
  the whole flow is driveable end-to-end.
  (ChangeNotifier) — a DAG of `TransformNode`s wired by guarded
  `TransformEdge`s. Each edge carries an `EdgeCondition` (`AlwaysCondition`,
  `StateMatchCondition` on a live `PerformanceStateId`, or
  `RuntimeVariableCondition`); `evaluate([GraphEvalContext])` walks the
  subgraph whose edges are open for the current state — broadcasting a node's
  output down every open branch and merging fan-in — with `connect` rejecting
  cycles so a topological order always exists. `MidiTransformGraph.linear`
  bridges an existing chain into a degenerate DAG whose `evaluate` matches
  `MidiTransformChain.output`. The node-and-cable editor UI is real as of issue
  #65: a `CHAIN | GRAPH` toggle in the MIDI surface swaps the piano-roll area
  for a patcher-style canvas (`lib/surfaces/midi/graph/`, mirroring
  `state_canvas`) driven by a `MidiGraphController` (`lib/engine/state/`) that
  holds the graph plus node layout (positions live in the controller — the
  domain graph stays position-free) and seeds itself from the linear chain via
  `MidiTransformGraph.linear`. Nodes render the wrapped transform (kind tag +
  label + active pill); drag a node's output port onto another node to author
  an edge (the domain rejects cycles / duplicate pairs / edges into the source,
  surfaced as a banner); tap a cable to guard it (`unconditional`, a
  state-machine state, or a `var · name = value` runtime variable). Those
  variables come from a `RuntimeVariableRegistry` (`lib/domain/runtime/`,
  ChangeNotifier) — the store #78 added to close the loop #65 left open: a
  `RuntimeVariable` is an *enumerated* choice (name + candidate string values +
  current), so the picker offers concrete guards instead of the old free-text
  stub, and a guard can only ever name a value the variable can actually take
  (value type settled as string — stable, hashable, `==`-comparable). The engine
  owns the registry (like the `StateMachine`) and a graph-mode **variables bar**
  (`lib/surfaces/midi/graph/runtime_variables_bar.dart`) defines variables and
  flips their value live. The surface feeds a live `GraphEvalContext` mirroring
  **both** `StateGraph.activeStateId` and the registry's current values
  (`snapshot()`), lights the active subgraph on the canvas, and re-evaluates a
  slim read-only piano-roll preview strip below — so switching the live state
  *or moving a variable* changes the preview. A clip is
  **either** a linear (chain) or branching (graph) clip — its
  `MidiClipMode` (`lib/domain/midi/`) — and you move between them by
  **conversion**, not a casual toggle (issue #77). Chain is the default: the
  piano roll edits the source, the `TRANSFORM CHAIN` sidebar manages the linear
  transforms, and a `convert to graph` action (behind a `ConfirmDialog`,
  `lib/design/widgets/dialog/`) re-seeds the graph from the *current* chain
  (`MidiGraphController.loadFromChain`) and flips the mode. Graph mode drops the
  sidebar and shows `NOTES | GRAPH` tabs — the roll stays a first-class editor
  (you never leave graph mode to edit notes) while the canvas gets the full
  width — plus a `convert to chain` action that warns before dropping branches
  when the graph is no longer `MidiTransformGraph.isLinear`, writing the
  extracted spine (`linearTransforms`) back via `MidiTransformChain.setTransforms`.
  Playback follows the mode: `EngineMidiController` owns the shared
  `graphController`, holds the `StateGraph` and `RuntimeVariableRegistry` for the
  live context, and reads the chain's `output` or `graph.evaluate(context)`
  accordingly — so a state- or variable-guarded branch re-routes the *sounding*
  notes as the live state flips or a variable moves, not just the preview. The linear chain stays the zero-overhead default;
  `MidiTransformGraph.evaluate` is memoised the same way the chain is (below),
  the cache keyed additionally on the eval context so a state flip recomputes
  once, not every tick.
  Editing (issue #28) is a command layer: `ClipEditor` (ChangeNotifier)
  owns the clip, the selection, and an undo/redo stack of `ClipEditCommand`s
  (`lib/domain/midi/edit/` — add / delete / in-place edit). Gestures author
  the **source** clip while the chain's transformed output paints dim behind
  as a "ghost"; `PianoRollGeometry` is the shared pixel↔(pitch,beat) mapping
  so the painter and hit-test never drift. `PianoRollEditor` handles
  click-to-add, drag body/edges (move · resize · move-start), shift-drag
  marquee, arrow-key nudge, Delete, and Ctrl+Z/Y; a `VelocityLane` below the
  roll (shared time axis) does click/drag-to-paint velocity. Playback is
  wired (issue #29): `EngineMidiController` (`lib/engine/state/`) owns the
  chain + editor. **Since issue #101 note dispatch belongs to the engine, not
  the UI isolate** ([timing-architecture.md](timing-architecture.md) §2): on
  `play` the controller flattens the chain's transformed `output` into a
  `TransportNote` list and **pushes** it (plus the loop length) to a
  `MidiTransport` bound to a domain clock, and the engine fires every note from
  the audio thread. A frame ticker still runs, but only for the display
  playhead and the Scene agent field — **both now queries of the engine clock**
  (issue #103): each tick reads the transport's `beatPosition` (the audio-thread
  integral of tempo) and derives the playhead and the Scene-spawn window from it
  rather than integrating a Dart accumulator, so display and visuals track the
  notes actually sounding even under UI jank; stop rewinds through the
  transport's stopped state. The same tick also **re-pushes on change**: the
  `output` read is memoised (issue #56), so it hands back a *fresh list
  instance* only when the transform list changes, the source clip is edited
  (`MidiClip.revision`, bumped by the edit commands and `replaceWith`), a chip
  hot-reloads (`MidiTransform.revision`), or — graph mode — a state/variable
  flip re-evaluates; the tick detects the new instance and re-pushes, so "read
  every tick" became "push on change" and an edit is heard within one audio
  block with UI jank out of the timing path. `MidiTransport` (Real over
  `package:yse`'s `DomainClock` + `ClipTransport`, Fake recording the pushed
  events in tests) is minted by `MidiGateway.createTransport` with a clock of its
  own, or by `createTransportOn` on a published domain clock (a `PatchClock`,
  #685), whose tempo and lifetime stay with its publisher. `playAt` / `stopAt`
  start and stop it on a beat of that clock, on the audio thread, with the clip's
  beat 0 at the start beat (yse 0.5.0). The tracks launch through them
  (**Track playback**, #687).
  The gateway's own
  surface shrank to the genuinely immediate MIDI — device enumeration, opening
  the port, and `allNotesOff` on stop (the same Real/Fake split as `YseGateway`).
  Issue #150 grows `MidiGateway` with the **input** surface the settings epic
  needs: name-addressed input enumeration, `openInputs`/`closeInputs` of the
  enabled ports, and an `inputActivity` stream ticking the receiving port's name
  for the UI dot — the hardware is opened and its activity shown, but nothing
  routes MIDI-in anywhere yet (that is the racks & voices epic).
  An opt-in `microtonal` flag (issue #36) voices a
  note's fractional pitch as its nearest semitone plus normalised pitch-bend
  event data the transport carries (±2-semitone GM range assumed); off by
  default it just rounds, and flipping it while playing re-pushes. SMF export
  rounds fractional pitch to the nearest
  semitone (a `.mid` can't carry cents). `PhiEngine.midi` exposes it; the top-toolbar
  transport drives `play`/`stop` at `SessionState.tempo`, the piano-roll
  painter animates a non-zero playhead, and stop sends `allNotesOff`. The
  shell sources the chain/editor from `engine.midi` when present (falling
  back to its own pair when no MIDI gateway is wired). SMF import/export
  (issue #30) round-trips Standard MIDI Files through a pure-Dart codec in
  `lib/domain/midi/smf/` (`SmfReader` / `SmfWriter`, timing in quarter-note
  beats, velocity normalised): drop a `.mid` onto the surface (or use the
  header IMPORT button) to rewrite the shared clip in place — via
  `MidiClip.replaceWith` + `ClipEditor.reset` + `chain.notifySourceChanged`,
  keeping every reference intact — and the header EXPORT button encodes the
  chain's transformed `output` back to a file. **Note:** note dispatch has
  migrated to the engine clip transport (issue #101,
  [timing-architecture.md](timing-architecture.md) §2) — the UI isolate no
  longer times notes; the chain/graph interpretation layer stays in Dart and
  pushes revision-keyed note lists to the transport instead of dispatching them
  tick-by-tick. Scene spawn re-anchoring and the playhead as an engine-clock
  query landed with issue #103 (§4); still Dart-side and slated to follow:
  playable/ramped domain tempo (§3). Issue #82 adds
  the **domain-side
  grab** (direct-manipulation pull): `SceneField` holds a grabbed key + a held
  target and, inside `step`, pulls the held agent `grabStrength` of the way to
  the target each tick — carrying that displacement as velocity, so `release`
  throws a moving grab and lets a settled one rest. A pure `PickRay`
  (`lib/domain/scene/pick_ray.dart`) + `SceneField.pick` ray/sphere hit-test
  resolves which agent sits under a ray, and `EngineMidiController` exposes
  `pick` / `grab` / `moveGrabTo` / `releaseGrab` as code-drivable performer
  actions — so code grabs exactly as the mouse will. The macbear surface half
  (pointer picking, selection highlight, custom input controller) is split into
  #86 (needs the GL viewport; not CI-testable). The native open/save dialogs
  live behind a `MidiFileIo` seam (`FileSelectorMidiFileIo` in production,
  faked in tests) so the flow is driveable end-to-end; `desktop_drop` +
  `file_selector` own the OS shell only.
  MIDI **recording** (design `docs/design/midi-recording.md`, epic #259) begins
  with the capture spine (issue #260): a pure-Dart `TakeRecorder`
  (`lib/domain/midi/record/`) turns live MIDI-in into a clip's *source* notes.
  Driven by injected note-on/off calls + an injected beat-clock reader (no
  engine, no UI — that wiring is #261), it pairs on/off by pitch into `MidiNote`s
  stamped straight off the clock (**raw always** — pitch as played, velocity
  normalised, no snapping; design §2 / §8 decision 1), tags each with the armed
  `voice` (§8 decision 3), edge-closes notes held at **stop** (at the stop beat)
  and across a **loop wrap** (closed at `MidiClip.totalBeats`, reopened at beat 0
  as a new note), drops orphan note-offs, and commits **each loop pass as one
  batch** through the ordinary clip-edit command layer (a bare `AddNoteCommand`,
  or a `CompositeClipCommand` for a multi-note pass) so Ctrl+Z removes a whole
  pass. Pure-domain, unit-tested against a fake keyboard + fake clock.
  Issue #261 wires it into the editor as the **record arm + capture flow**: a
  `RecordController` (`lib/engine/state/`, ChangeNotifier) holds the record-arm
  flag (performance state, never persisted) and drives a `TakeRecorder` against
  the edited session through a small `RecordTarget` seam (which `ClipSession`
  implements — source clip · undo scope · `autoExtend` · address · play-relative
  beat). It subscribes to the gateway's parsed MIDI-in, so **arm + play** starts
  a take, **arming while playing** punches in, and **stop or disarm** ends it
  (keeping the notes); each finished pass commits through the clip's `UndoScope`
  so the ordinary revision bump refreshes the ghost / re-pushes playback live and
  Ctrl+Z peels passes newest-first. The engine's frame ticker fires the pass
  boundary: with **auto-extend off** the loop wraps and passes overdub; **on**,
  the clip grows to contain the take (the length grow journaled *with* the notes,
  one undo). Recorded notes carry the racks audition path's **armed voice**
  (monitoring is that same path — no extra plumbing). A record button joins the
  editor transport row (`ClipTransportRow`), lit while armed/recording. Covered
  by `RecordController` unit tests (fake session/clock/input — arm+play, punch-in,
  overdub + undo peeling, auto-extend grow/wrap, armed-voice tagging, live ghost),
  a `MidiSurface` record widget test, and an end-to-end `midi_record_arm`
  integration test (arm → play → a played note lands in the clip → undo).
  Issue #262 adds the **metronome** — the click to record against (design §4).
  A pure-Dart `ClickPattern` (`lib/domain/metronome/`) generates a one-bar click
  per meter (`beatsPerBar` + downbeat `accent`) as `ClickBeat`s. A
  `MetronomeController` (`lib/engine/state/`, ChangeNotifier) turns it into a
  **click session** built on the ordinary transport machinery: it mints a
  `MidiTransport` on its own reserved clock (`phi.metronome`), pushes the pattern
  flattened into `TransportNote`s (looping the meter) and lets the engine
  dispatch every click — paced from the **bound domain's tempo** (the session
  tempo when none is bound), so switching the domain, or editing the bound
  domain's tempo (`refreshDomains`), re-paces the running click without ever
  re-pushing the note list. The click plays a reserved, seeded **click voice** —
  a sine synth `PhiEngine` materialises **lazily** on first enable, on a reserved
  channel routed to master, and connects the click transport to (a project that
  never clicks pays nothing, and the racks stay untouched). Click state is
  performance state — enabled / domain / meter / accent / volume — never
  persisted, so a loaded project starts silent. The toolbar `MetronomeControl`
  (`lib/shell/top_toolbar/`) replaces the domain-summary placeholder: a click
  toggle plus a popover (`MetronomePopover`) with a `PhiSelect` over the `domain.`
  entities, beats-per-bar, the accent toggle, and a volume slider. Covered by
  `ClickPattern` unit tests (per meter, accent placement), `MetronomeController`
  unit tests (enable/disable, domain re-binding + tempo re-pacing via
  beat-position math, meter/accent/volume re-push, click-voice connect), an
  `engine_metronome` wiring test (lazy click-synth materialisation on master), a
  `MetronomeControl` widget test (toggle + popover controls), and an end-to-end
  `metronome_click` integration test (toolbar enable → bind `drum @ 124` →
  re-pace → change meter → stop).
  Issue #263 adds the **count-in** (design §5) — an N-bar delay before a fresh
  play/record. A `CountInController` (`lib/engine/state/`, ChangeNotifier) holds
  the count length in bars (`0 / 1 / 2`, performance state, never persisted) and
  schedules the wait as a **query of the engine clock** each frame — no Dart
  timer in the timing path: [begin] captures the clock's beat as the origin and
  the count completes once it advances `bars × beatsPerBar` beats, firing a
  downbeat callback (audio-agnostic — the click counts when enabled, a silent
  wait when not; the schedule is identical). `EngineMidiController.play` gates a
  **fresh** start on it: with `bars > 0` it mints/paces a reserved count clock
  (`phi.midi.countin`) at the edited session's tempo and, at the clip's meter,
  waits before starting the session and any armed take on the downbeat; a stop or
  pause aborts the count cleanly, and a punch-in into an already-running session
  never waits (only a fresh play is scheduled). The toolbar `MetronomePopover`
  gains a count-in `PhiSelect` (off / 1 bar / 2 bars) bound to the controller.
  Covered by `CountInController` unit tests (scheduling at several meters, origin
  capture, abort, no-op guards), `EngineMidiController` fake-clock tests (the
  waited start, capture beginning on the downbeat, stop-abort, punch-in bypass,
  0-bar immediate, meter-driven length), a `MetronomeControl` widget test (the
  picker), and an end-to-end `count_in` integration test (set count-in → play
  waits → stop aborts).
  Issue #264 adds **panic** (design §6) — the one unmissable, idempotent
  stop-everything. `EngineMidiController.panic` ends any armed take **keeping its
  notes** (the held notes close at the current beat and commit as authored
  content, done before the transports rewind so the beat is real), aborts a
  running count-in, stops every clip session (each rewinding and clearing its own
  scene agents), then — beyond the per-session stop — all-notes-off the MIDI-out
  port and every materialised voice synth (releasing a held arm-for-input / test
  strip audition the transport never dispatched — `MaterialisedSynth.allNotesOff`,
  a thin wrap of yse's `Synth.allNotesOff`) and clears every remaining live scene
  agent (the whole field, so pending spawns despawn). `PhiEngine.panic` composes
  that with stopping the click and silencing the reserved click voice; every step
  is idempotent, so a double-panic is a no-op. The shell surfaces it three ways
  that share one code path (`PhiEngine.panic` plus a toolbar-transport reset): a
  `PanicButton` in the bottom status right of the `LIVE` dot, a permanent `F12`
  shortcut, and a `transport.panic` palette command (design shell-layout §4).
  Covered by `EngineMidiController` panic unit tests (the four steps against
  fakes, take-note survival, idempotency), `PhiEngine` panic tests (click stop +
  click-voice silence, session stop + port all-notes-off, before-start no-op), a
  `BottomStatus` widget test (the button runs `onPanic`), a `shell_commands` test
  (the permanent F12 Transport command), and an end-to-end `panic` integration
  test (F12 and the button each stop the click, the session, and the transport).
- State surface: pan/zoom canvas (reuses the patcher's 16px dot grid
  backdrop) of rounded-square state nodes with four voice-coloured corner
  pins, plus directed transition arrows drawn as cubic Béziers between the
  closest source/target edges with arrowheads. Since issue #241 the canvas is
  **registry-backed**: nodes are `state.` entities, and the
  `StateMachineController` (`lib/engine/state/`) fronts the registry — the
  view rows (`StateNodeData`) and edges (`StateTransition`, both
  `lib/domain/state_machine/`) derive from the entity payloads on every
  change, and every structural edit (add / duplicate / rename / delete /
  connect / disconnect / node move) is a journaled command through the
  ordinary create/move/remove/update-payload command layer, so it dirties,
  saves, and undoes like any other project change. Node drags stay transient
  while the pointer is down (16px snap as always) and commit **one** position
  command on release. Which state is **live** and which transitions are
  **armed** are performance state keyed by entity address — never persisted;
  a loaded or reloaded project re-seeds live on its first `state.` entity.
  **Rename = refactor**: a rename is a registry move, sibling transition
  targets rewrite in the same command, live/armed/drag references remap in
  place (rename mid-arm keeps the arm), and the controller's `onStateMoved`
  hook has the engine repoint every open MIDI session's `state.` guards
  (`EngineMidiController.repointStateGuards`) so guard evaluation re-routes
  live. Standard affordances ride context menus: right-click empty canvas →
  *new state* at that spot; right-click a node → *duplicate* / *delete* (the
  latter behind the delete-impact dialog when other entities still point at
  the state; deleting also clears inbound transitions as journaled payload
  updates). Drag any corner pin onto another node to author a transition;
  click a transition arrow to arm it (the target renders the amber
  `▲ ARMED · {fireOn}` capsule); tap the armed capsule to fire — live flips
  to the target and every arm clears, journal-free. Exactly one state is live
  whenever any exists (fuchsia `● LIVE` capsule). `PhiEngine.start` seeds the
  default `intro → verse` pair into its own scratch registry when no project
  is bound (bare engine, tests); a bound project's states are authored
  content (`state_seed.dart` seeds fresh projects), and `bindRegistry`
  rebinds the controller so New/Open re-render the canvas and re-seed the
  live capsule. Tapping a node publishes a `StateEntitySelection`
  (controller + address + the runtime-variable registry) into
  `SessionState.selection`; the right inspector
  renders the entity — inline rename through the journaled refactor
  (re-publishing the selection at the new address), the dotted address, and
  the full SLICES / ON ENTER / TRANSITIONS panels (issue #245, below).
  Covered by the controller
  suite (journaled edits, arm/fire, rename-refactor + undo, delete impact,
  rebind), canvas + inspector widget tests (context menus, impact dialog,
  selection, rename re-publish, stale-selection fallback), and the
  `state_graph_canvas` integration test (drag journals the position, rename
  mid-arm keeps the arm on-screen, context-menu new state, save + second
  launch restores the graph, the positions, and the live-state seed).
  The state-graph epic (design `docs/design/state-graph.md`, epic #239) began
  with the **`state.` entity domain** (issue #240): a new registry kind whose
  payload is a `StateDocument` (`lib/domain/state_machine/store/`) — canvas
  position, the **ordered outbound transitions** (`StateTransitionSpec`:
  target address · `StateTrigger` data (sealed manual / code / timed-on-domain
  / variable — behaviour lands with #244) · optional label), the explicitly
  captured per-category `StateSlices` (`lib/domain/state_machine/slices/` —
  clips + loop flags, mix volume/mute per bus, string variable values,
  per-domain tempos; `null` = uncaptured ≠ captured-empty; capture-from-live
  is #242), and an optional on-enter `code.` ref. `StateDocument` is a
  `ReferenceSource` (targets, trigger/tempo domains, slice clips/buses,
  on-enter script), stored typed (`StateDocumentCodec`, schema v1, in
  `typedPayloadCodecs`, #719) — so delete-impact on a state lists its inbound
  transitions and rename-refactor rewrites them, also in a crash recovery.
  Which state is *live* never persists (§8 decision 2 — firing is
  performance, not authorship). A fresh project seeds `state.intro` (one
  manual transition) → `state.verse` at the canvas positions the surface has
  always used; the registry-backed controller/canvas landed with #241.
  `StateMatchCondition` **migrated** from the old canvas-local id to the
  entity address (no compat shim): `GraphEvalContext.activeState` is an
  `EntityAddress` mirrored from the state machine's `activeStateAddress`
  (real registry addresses since #241), the guard picker authors addresses,
  `EdgeConditionCodec`
  persists the dotted address, and the graph exposes `guardStateAddresses` +
  `repointGuardState` — the guard-rename machinery #241 drives on every
  state rename. The
  `ClipRegistryPublisher` also listens to the domain graph and re-declares
  `ClipDocument.guardStateReferences` on every publish, so delete-impact on a
  state lists the clips whose MIDI-graph guards branch on it. Covered by
  domain unit tests (trigger/spec/slices/document round-trip identity, codec,
  registry seed + delete-impact + rename-refactor, guard repoint), publisher
  reference-sync tests, and an end-to-end `state_entities` integration test
  (seed → delete-impact → save → second launch restores the payloads
  identically).
  Issue #242 makes the slices **capturable from the live performance**.
  Capture is per category and explicit (design §4 — never a whole-world
  snapshot): `StateMachineController.captureSlice(address, category)` reads a
  `StateSliceSource` seam (`lib/engine/state/state_slice_source.dart`) and
  writes the state's payload as one journaled command — capturing is
  authorship (it dirties, saves, undoes), while *applying* a state stays
  journal-free (#243). The production source (`EngineStateSliceSource`,
  wired in `PhiEngine.start` through closures so a project swap needs no
  rewiring) reads each category off its owning controller: **clips** from
  `EngineMidiController.playingClipEntries` (the playing sessions with clip
  addresses + live loop flags; the boot session contributes nothing),
  **mix** off the materialised `mixTree` (strips *and* group buses with
  their live volume/mute; master is implicit and returns sit outside the
  tree, so neither captures), **variables** from the
  `RuntimeVariableRegistry`'s current values, and **tempos** from the bound
  registry's top-level `domain.` entities (authored tempo — a transient
  fader bend is performance, not the domain's tempo). A live-empty category
  captures as empty — meaningfully distinct from uncaptured. Editing rides
  the same journaled path: `clearSlice` un-captures a category, and the
  per-entry `remove…SliceEntry` methods (backed by pure
  `StateSlices.without…` helpers) trim one clip/bus/variable/tempo without
  recapturing — removing the last entry keeps the category
  captured-but-empty. Captured entries are entity addresses declared as
  payload references, so rename-refactor rewrites them and delete-impact on
  a clip/bus/domain lists the states that captured it; a *deleted* referent
  degrades gracefully at apply time through `StateSliceResolution`
  (`lib/domain/state_machine/slices/`) /
  `StateMachineController.resolveSlicesOf` — the surviving entries stay
  applicable and the missing addresses are surfaced for #243's notice.
  Covered by domain unit tests (category helpers, per-entry editing,
  resolution), controller capture tests against a fake source (capture
  reflects the source exactly, recapture replaces, clear/remove journal +
  undo, references follow a rename), an `EngineStateSliceSource` +
  `playingClipEntries` suite, and an end-to-end `state_slices` integration
  test (really-playing clip + live bus + variables + `domain.drum` captured
  exactly → per-entry trim → save → second launch restores the slices
  identically → deleting the captured bus resolves the rest and surfaces
  the missing address).
  Issue #243 makes entering a state **apply** what it captured — the
  journal-free application engine (design §4, §8 decision 2). A
  `StateApplicationEngine` (`lib/engine/state/state_application_engine.dart`)
  applies the entered state's resolved slices through a `StateSliceApplier`
  write seam (the mirror of `StateSliceSource`; production
  `EngineStateSliceApplier` over closures) in fixed order — **variables →
  tempos → mix → clips → on-enter script** (structure first, sound last,
  script over everything). Application is performance, not authorship: no
  payload writes, no journal entries — variables set through the
  `RuntimeVariableRegistry`, tempos as live per-domain overrides on the clock
  binding (`EngineMidiController.applyDomainTempo`, consulted by
  `ClipSession`'s base-tempo resolution and cleared on a project swap), mix
  levels live + engine-ramped (`PhiEngine.applyLiveBusLevel`, never
  persisted), and clips play/stop-to-match through the sessions (uncaptured
  leaves the playing set alone; captured-but-empty stops it). The entry
  itself comes from `StateMachineController.onStateEntered` — fired by
  `fire`/`setLive`, *not* by passive live re-seeding (load/rebind/delete
  fallback), so recovery lands on the authored state. The on-enter `code.`
  ref evaluates through the shell's shared `CodeEvaluator`
  (`PhiEngine.stateScriptEvaluator`, wired by the workstation). Every
  degradation — deleted referents, undefined variables, unstartable clips, a
  missing or failed script, even a throwing controller — becomes a
  `StateApplicationNotice` on `PhiEngine.lastStateNotice`, never a crash.
  Covered by application-engine unit tests (order, partial application,
  journal-free across applications, every degradation path), applier +
  tempo-override suites, controller entry-hook tests, and an end-to-end
  `state_apply_on_fire` integration test (capture → move the performance →
  save → fire from the canvas snaps variables/tempo/mix/clips back and runs
  the script while the project stays saved → deleting a captured bus
  surfaces the notice on the next fire).
  Issue #244 makes the stored `StateTrigger` data **behave** (design §5, §8
  decision 3). A `StateTriggerScheduler`
  (`lib/engine/state/state_trigger_scheduler.dart`, created in
  `PhiEngine.start`, exposed as `stateTriggers`) owns the three non-manual
  kinds: **timed** triggers arm on *entry* (the engine chains
  `onStateEntered` beside the application engine — a passively re-seeded
  live state starts no timers) with one reserved transport clock per
  schedule (`phi.state.timed.*`) paced from the domain's effective tempo
  (live override over the authored BPM) and checked by **querying the
  engine clock** each frame (the count-in precedent — no Dart timer in the
  timing path), cancelled when the source state is left early;
  **variable** triggers watch the `RuntimeVariableRegistry` and fire only
  on a change *onto* the match value (an already-matching value when the
  watcher arms never fires); **code** is `StateTriggerScheduler.fireTo`,
  adapted to the control plane's `StateControlPort` by
  `StateMachineControlPort` (v1: one machine, the qualifier is ignored) —
  kind-agnostic by design, the seam any trigger source can ride. Renames
  follow the refactor (`onStateMoved` remaps armed references in place, and
  the schedule sync is positional so a rename mid-count keeps the count); a
  fired transition whose target was deleted no-ops with a notice on
  `lastStateNotice`; `bindProject` cancels the old performance's schedules.
  Arming stays meaningful for **manual** transitions only:
  `StateMachineController.toggleArmed` refuses non-manual arms, and the
  journaled `setTrigger` drops the arm when a trigger leaves manual. On the
  canvas each transition wears a `StateTransitionBadge` at its curve
  midpoint naming the kind — the badge is the tap target (tap-to-arm moved
  to the badge for manual; the trigger editor for the rest) and tapping the
  curve opens the `StateTriggerEditor` dialog (kind + beats/domain from the
  project's `domain.` entities + variable/value from the runtime registry)
  for any kind. Covered by scheduler unit tests (fake-clock timed fire,
  cancellation on early exit, re-pace mid-count, rename-keeps-the-count,
  variable-match on change, fireTo resolution, every degradation), control
  port + controller trigger suites, badge/editor widget tests, and an
  end-to-end `state_triggers` integration test (badge → arm on the badge →
  editor authors timed (clock armed on the entered live state) → variable
  (schedule cancels; the variable change fires the transition) → fireTo).
  Issue #245 replaces the inspector placeholders with the **real SLICES /
  ON ENTER / TRANSITIONS panels** (design §6): `StateInspectorPanel`
  (`lib/shell/right_inspector/state_inspector_panel.dart`, rendered by
  `RightInspector` for a `StateEntitySelection`; the shared empty panel is
  `NoSelectionPanel`). **SLICES** shows the categories with per-category
  capture / clear and the captured entries listed with per-entry `×` remove
  — an uncaptured category reads *not captured*, meaningfully distinct from
  *captured · empty*; capture is disabled without a wired `StateSliceSource`.
  **ON ENTER** is a `PhiSelect` over the project's `code.` tree (or none; a
  stored script no longer in the project stays offered as `… · missing`)
  driving the controller's journaled `setOnEnter`. **TRANSITIONS** lists the
  outbound specs — target, a tappable trigger summary (kind + params) that
  opens the shared `StateTriggerEditor` (its domain options now come from
  the static `StateTriggerEditor.domainOptionsOf`; the variable picker reads
  the selection's registry), and an inline-editable label through the
  journaled `setTransitionLabel` — with per-row remove (`disconnect`) and an
  add picker offering only unconnected non-self targets (`connect`), so
  transitions are authored here as well as on the canvas and both sides stay
  consistent (same controller, same journaled commands). Covered by
  controller tests (`setOnEnter` / `setTransitionLabel` journal one command,
  no-op on stored values, declare the on-enter reference), panel widget
  tests (every panel interaction mutating the payload through commands,
  not-captured vs captured-empty, canvas ↔ inspector consistency), and an
  end-to-end `state_inspector` integration test (capture / trim / clear on
  the live engine, on-enter to the seeded `code.scratch`, trigger + label
  edits re-badging the canvas, canvas-authored state offered by the add
  picker, inspector-side remove dropping the canvas badge).
  Issue #246 completes the epic with the **end-to-end + live-code wiring**.
  `state.` rows already ride the registry mirror like every kind (the boot
  full sync carries the seeded `intro`/`verse`); the `phi` library's `fire`
  verb gains the entity form — `state.verse.fire()` publishes the root
  `phi.ctl.state.fire` carrying the entity's own path as the target (v1: one
  machine; `state.fire('verse')` and the named-machine form are unchanged) —
  and the state root gains a **`state.current` readable** (the live state's
  path, `None` until pushed; reserved on the root, listed by `dir(state)`).
  The host side of that readable is a `StateCurrentMirror`
  (`lib/engine/bridge/`): `PhiEngine` pushes
  `phi._sync_state_current(...)` scripts through the shared
  `stateScriptEvaluator` (de-duped, fire-and-forget, the `RealRegistryMirror`
  pattern) on every live-state change — entries, passive re-seeds, renames —
  seeded at boot beside the mirror resync (memo reset across a stop → start
  re-init) and, because the controller notifies before it publishes an entry,
  queued **ahead of** the entered state's on-enter script, so the script
  already reads the new value; wiring the evaluator late seeds it
  immediately. Fire-from-code dispatches through #233's control plane —
  `phi.ctl.state.fire` → `ControlPlaneDispatcher` →
  `StateMachineControlPort` → `StateTriggerScheduler.fireTo` → the normal
  fire path — with the production dispatcher construction deferred to #334
  (blocked on the engine host bus tap, the #314/#316 pattern). Completion
  fixtures cover the `state.` namespace (the seeded states, the method
  table's `fire`). Covered by the python suite (entity / grouped /
  renamed-proxy fire forms, root-fire and non-state errors, `state.current`
  sync + reset + `dir`), `StateCurrentMirror` unit tests, a
  `state_current_wiring` engine suite (boot seed, entry/rename re-push,
  push-before-on-enter-script ordering, re-init re-seed), and the end-to-end
  `state_end_to_end` integration test — a two-state performance walking
  capture → fire-from-code on the exact frame `state.verse.fire()` emits
  (mix + variable slices apply, the journal stays empty, `state.current`
  reaches the evaluator, a `state.verse`-guarded MIDI-graph branch re-routes
  the preview exactly as a manual fire) → the timed follow-on armed on entry
  and cancelled on early manual exit → a variable-match transition re-firing
  and re-routing the guarded branch, with the LIVE capsule following.
- Time-domains layer seed (issue #60): pure-Dart `TimeDomain` (a named
  BPM tempo reference with a metre, `beatsPerBar`, default 4, #681) and an
  immutable, copy-on-write `TimeDomainRegistry` (name→domain lookup) in `lib/domain/time_domains/`. The minimal object a
  clip subscribes to — the resolution surface the `DomainSubscriptionTransform`
  binds to (issue #61, wired into the demo chain). Since issue #102 a
  subscription is a **clock binding**: the transform is the identity on the note
  stream and its `boundTempo` sets the transport clock's rate — the first step
  of the inversion in [timing-architecture.md](timing-architecture.md) §4.
  Issue #104 adds the **Dart-side tempo-source seam** ([timing-architecture.md]
  (timing-architecture.md) §3): tempo is *played, not set*, so a played domain's
  tempo is a base rate (the subscription or session tempo) bent by a
  `TempoSourceStack` — a list of `TempoSource`s summed at control rate in Dart,
  never crossing the FFI boundary. Zero idle cost: with every source at rest the
  stack is the identity (no offset, no ticker, no FFI). The first and only source
  today is `FaderTempoSource` — a bipolar hand fader (`position` in `[-1, 1]`,
  `offset = position * bendRange`) riding the played domain's tempo, the "first
  gesture" that lets two time streams be bent against each other by hand.
  `EngineMidiController` owns the stack + fader (`tempoSources` / `tempoFader`),
  folds them into its `_effectiveTempo`, and re-ramps the transport clock live on
  a bend — and because tempo lives in the clock, bending it never re-pushes a
  note (the same clock-not-data property as the subscription). Future sources
  (state-machine ramps, LFO-on-time, spatial coupling, a convergence autopilot)
  compose behind the same seam without touching the engine. Still no tempo chrome
  (the fader is code-drivable, like the scatter / grab / effect-volume performer
  actions, until it graduates into the toolbar with the wider time-domain UI) and
  no independent per-domain engine clock (one shared default clock); domains as
  rampable, *playable* beat-accumulator clocks in the engine remain ahead.
- Project model & registry (design `docs/design/project-registry.md`) — the
  Phase-2 foundation for named, serialisable entities. Registry core (issue
  #118) in `lib/domain/project/`: an `EntityAddress` value type (dotted
  `kind.group….name`, valid by construction through the shared `NameValidator`),
  `RegistryEntity` / `RegistryGroup` nodes, and a kind-generic `ProjectRegistry`
  (ChangeNotifier) tree with transactional create / move / remove. Issue #119
  adds the command + undo layer (design §6): a self-contained `ProjectCommand`
  (`label` · `entitiesTouched` · `apply` / `revert` · `toJson`; the target —
  registry or clip — is bound at construction, so `apply`/`revert` take no arg)
  with concrete create-entity / remove-entity / move / create-group registry
  commands; a per-surface `UndoScope` (an undo *applies the inverse command*,
  recorded like any other) and an `UndoScopes` router so **undo follows focus** —
  Ctrl+Z/Y route to the active surface's stack, wired at the shell over a
  `CallbackShortcuts` that focuses the scope of the selected surface. The
  existing `ClipEditor` stack folds into this: its `ClipEditCommand`s now
  implement `ProjectCommand` and its stack *is* an `UndoScope` (exposed as
  `ClipEditor.undoScope`), making the MIDI surface the first registered scope;
  the piano roll no longer handles Ctrl+Z itself, letting the combo bubble to
  the shell. Issue #512 registers the patcher's stack too: `PatcherSurface`
  registers the open patch editor's `undoScope` under
  `PatcherController.undoScopeId` (re-registered on a patch switch / project
  swap / session restart, withdrawn in run mode or with no patch open), so
  Ctrl+Z reaches the patch after a click in the palette or reference panel;
  `UndoScopes.unregister` keeps focus on the id so a re-register resumes it.
  Gesture coalescing stays a convention (a drag mutates transient
  state and commits one command on release). `entitiesTouched` is the seam
  save/autosave dirty-tracking (#121) and the recovery journal (#122) will
  consume. Issue #120 adds references and refactoring (design §4): each entity
  declares its outgoing references (from its payload when that is a
  `ReferenceSource`, else an explicit set at `createEntity`), and the registry
  keeps a `BackReferenceIndex` (who points at whom) current on every mutation.
  That index makes **rename = refactor** — `move`/rename rewrites every referent
  (external *and* between moved siblings, payload included via
  `withReferenceUpdated`) as one undoable `MoveEntityCommand`, returning the
  dirtied referents for `entitiesTouched`; its undo restores the sibling order,
  removes the groups the move created (#700) and leaves references that already
  dangled at the new address alone (#701) — and powers **delete warnings**:
  `impactOfRemoving` returns a `DeleteImpact` listing the external entities a
  delete would strand. The `ReferenceSource` hook is structural today but does
  not preclude the deferred textual refactor of `code.` sources (live-coding
  epic). Issue #121 adds the persistence seam (design §5, §8) in
  `lib/domain/project/store/`: a project is a `.phi` folder whose `project.json`
  is a `ProjectManifest` (format version + name + tempo + scene name + master
  volume/mute + the journal-free workspace `layout`, issues #166/#253) and whose
  every entity is one pretty-printed JSON file (`kind` · `version` · `name` ·
  `references` · `payload`) at a path that mirrors its address — folders are
  groups, with an optional `_group.json` per group (display order + cosmetic
  colour, `GroupMetadata`) and per kind folder (the order of its top-level
  children, #703); an empty group always has one, if need be `{}` (#704). There
  are also reserved `assets/` and `files/` folders (the
  latter holds the files patches write, issue #566; Save As / Duplicate copies
  both to the new folder through `ProjectStore.copyReservedFolders`, #577). A
  `ProjectStore`
  interface has the same Real/Fake split as `YseGateway`: `RealProjectStore`
  (`dart:io`) reads/writes the folder, an in-memory `FakeProjectStore`
  (`test/domain/project/test_doubles/`) backs the same bytes onto a map, and both
  delegate every byte of format logic to a pure `ProjectSerializer` (snapshot ↔
  flat path→contents map). Save writes **dirty entities only** (the command
  layer's `entitiesTouched` — a removed address deletes its file, or a removed
  group its whole subtree; a full save mirrors the registry by pruning stale
  files); a load rebuilds a fresh registry (references and their back-index
  restored) in each group's authored order. Opaque payloads (de)serialise through
  a per-kind `EntityPayloadCodec` — the `version` field is the migration seam —
  defaulting to a `JsonPassthroughCodec` until kinds carry real payloads (the v1
  migration epic). No lifecycle UI yet (later epic issue); the seam is
  domain-only and exercised by unit + real-filesystem round-trip tests.
  Issue #122 adds the command journal + crash recovery (design §7). A new
  `JournalStore` I/O seam (`lib/domain/project/store/`, `RealJournalStore` over
  `dart:io` + in-memory fake) owns the project's `.recovery/` corner:
  `journal.jsonl` (one JSON line per applied command, **fsynced per command** —
  review decision 4) and the `recovering` sentinel. Over it,
  `lib/domain/project/recovery/` holds the domain logic: `CommandJournal`
  (records a command's `toJson` as one line, `truncate` on save, sentinel
  passthrough; it runs one store operation at a time in call order, so a save's
  truncate waits for the fire-and-forget appends before it — Windows refuses
  to delete a journal an append holds open, #616), a `RegistryCommandCodec` that reconstructs each of the four
  registry commands from its journaled JSON (forward-only — replay never calls
  `revert`; an undo is journaled as its inverse command, #699), and `CrashRecovery`, which on launch `detect`s a dirty journal
  (returning a `RecoveryOffer` with the unsaved count + a crash-loop flag when
  the sentinel is still set) and `recover`s by **domain-only replay**: load the
  last clean save → re-apply the journal onto the pure-Dart registry → hand back
  the snapshot for the engine to boot once, exactly as a normal load. The three
  options are `RecoveryChoice.replayAll` / `replayToPrevious` (walk back over a
  poison edit) / `skipJournal`; `recover` marks the sentinel for the duration so
  a crash mid-replay is caught next launch, and `resolve` truncates the journal +
  clears the sentinel after a clean re-save. The launch prompt is a
  `RecoveryDialog` (`lib/shell/recovery/` — shell, not the domain-agnostic design
  layer, since it reads a domain `RecoveryOffer`). The launch wiring landed with
  the project-lifecycle UI (#123); this seam is domain-only and exercised by
  unit + real-filesystem recovery round-trip tests (the epic's persistence-leg
  "Done when") + a `RecoveryDialog` widget test.
  Issue #123 wires all of the above into a running lifecycle (design §9). A
  pure-Dart `ProjectController` (`lib/domain/project/lifecycle/`, ChangeNotifier)
  ties the registry, a location-bound `ProjectStore` + `CommandJournal` (built
  lazily through injected factories, so the controller itself touches no
  filesystem), `SessionState` (tempo + scene name live in the manifest),
  `CrashRecovery`, and an `AppSettings` store together — exposing New / Open /
  Save / Save-As-Duplicate / Rename, a `ValueNotifier<bool> isDirty`, a
  recent-projects list, and an autosave timer (default 60 s, cadence in settings,
  which keeps running while the transport plays). `AppSettings` (a `version` field,
  recent projects, pinned projects, autosave cadence, plus `AudioSettings` and
  `MidiSettings` value sections) persists to `%APPDATA%/phi/settings.json` (Linux: `$XDG_CONFIG_HOME/phi/`,
  default `~/.config/phi/`, resolved by `lib/core/per_user_folders.dart`, #454) through
  a Real/Fake `AppSettingsStore` seam (`lib/domain/project/app_settings/`); each
  section parses tolerantly (missing/malformed keys fall back to defaults) so an
  older file still loads, and pinned projects are listed first in the File menu and
  never dropped by the recents cap. A
  `ProjectDirectoryPicker` seam (real `file_selector` folder dialogs, faked in
  tests) fronts the Open/Save-location pick. Open replays a dirty journal through
  `CrashRecovery` behind the existing `RecoveryDialog`, then re-saves + resolves,
  all before it lets go of the open project: `location`, the registry and the
  notification change in one event-loop turn, so no patch of the old project runs
  while its files resolve into the new one's `files/` (issue #676, the
  `open_recovery_patch_files` integration test);
  save/autosave write the manifest (always) plus the dirty entities and truncate
  the journal; a Save-As names the project after the chosen `<name>.phi` folder.
  The shell adds the toolbar `ProjectMenu` + `DirtyIndicator`, a Ctrl+S save
  shortcut, and confirm-on-close via an `AppLifecycleListener` → widget-free
  `CloseGuard` (save / discard / keep-working) — all in `lib/shell/project/`,
  shared through a `ProjectActions` orchestrator. Production restores the
  most-recent project (and its recovery prompt) on launch via
  `Workstation.autoStartProject`; `PhiApp` owns the real controller + picker and
  passes an injected pair in tests. Dirty tracking is driven today by
  manifest-level changes (scene name, tempo — both persisted) and by the
  registry commands passed to `ProjectController.recordCommand`.
  **Undo is journaled too** (#699): a registry command is a `RegistryCommand`,
  whose `revert()` returns the inverse it applied as a command of its own, and
  an `UndoScope` made with `recordCommand: controller.recordCommand` records the
  command on run / record / redo and the inverse on undo. Such a scope is the
  only place that records its commands; it refuses a command without an inverse.
  The clip editor's and patcher's scopes have none, because they publish their
  whole payload after an undo. Covered by unit
  (controller + `AppSettings` + real-FS settings round-trip), widget (menu, dirty
  indicator, close guard), and an end-to-end `project_lifecycle` integration test
  (menu save clears the dirty dot; a dirty journal offers recovery on launch).
  Issue #124 migrates the app's existing singletons into the registry as the v1
  entity kinds (design §2, §8, review decision §12.1). Each migrated kind gets a
  typed payload + versioned `EntityPayloadCodec` wired onto every `ProjectStore`
  through `defaultEntityCodecs()`: `mix.` strips carry a `MixStrip`
  (`lib/domain/mix/`, a JSON-map payload — a strip is minted through the ordinary
  registry command layer, whose journal lines must be JSON), `clip.` carries the
  source `MidiClip` (`MidiClipCodec` — notes + meter; the transform chain/graph is
  a deferred serialisation surface), and `domain.` carries a `TimeDomain`
  (`TimeDomainCodec`). A fresh project is populated by `seedDefaultProject`
  (`lib/domain/project/registry_seed.dart`) — the demo clip (`clip.phrase_a`),
  the main time domain (`domain.main`, 120 BPM in 4/4, #681, from
  `time_domain_seed.dart`) and the demo time domains (`domain.drum`) created
  directly (initial state, not journaled). An older project without `domain.main`
  gets it when it is opened (`addMissingEntities`, same file, #745, through the
  controller's `addMissing` hook): that leaves the project clean, and the first
  journaled command takes the creation along, so a replay has it too. Display names
  are slugged into valid addresses by `NameSlug`
  (`lib/domain/project/name_slug.dart`). **`PhiEngine` now consumes the registry
  as the channel source of truth (design §8, "channels first"):** it holds a
  bindable `mixRegistry`, materialises one `MixerChannel` per `mix.` entity
  (keyed by address so identity + live volume/peak survive a re-sync), and routes
  `addChannel`/`removeChannel` through `CreateEntityCommand`/`RemoveEntityCommand`
  recorded via `ProjectController.recordCommand` (dirty-tracking + journal). A
  bare engine (Phase-1 tests, no controller) owns a private empty registry so it
  still adds channels — they just live nowhere persisted. `Workstation` binds the
  engine to the controller's registry and rebinds when New/Open swaps it; the
  controller gained an injected `seedRegistry` hook. Live volume/mute/solo were
  left as engine-side performance state at the migration; issue #136 persists them
  (see below). Covered by unit tests (payloads, codecs,
  `NameSlug`, seed, registry-backed engine channels, store round-trip) plus an
  end-to-end `registry_migration` integration test (add a channel through the Mix
  surface → save → a second launch restores the channel, clip and domain).
  Issue #125 adds the **`RegistryMirror` seam** (design §8), the engine-bridge
  counterpart that will later mirror registry state into the engine's embedded
  Python namespace for the live-coding epic. Two halves: the domain
  `ProjectRegistry` now emits a fine-grained `Stream<RegistryEvent>` alongside its
  `ChangeNotifier` bump — one `RegistryEntityCreated` / `RegistryEntityMoved` /
  `RegistryEntityDeleted` per structural mutation (`setReferences` emits none;
  edges are not namespace) — and `lib/engine/bridge/` gains the `RegistryMirror`
  interface (`onCreate` / `onRename` / `onRegroup` / `onDelete`) with its
  production `NoOpRegistryMirror` and a `RegistryMirrorBinder` that forwards the
  event stream onto it, classifying a move into a rename (same parent group) or a
  regroup (new parent). `PhiEngine` owns the binder and rebinds it alongside its
  channel registry on every `bindProject`, so the no-op mirror is live in the
  running app. **No user-visible behaviour yet** — the seam exists so the
  live-coding epic plugs a real mirror in without re-plumbing the registry.
  Covered by unit tests (registry event emission, binder forwarding + move
  classification, no-op) plus an engine-level wiring test (channel add/remove and
  a project swap reach the injected mirror).
  Issue #135 finishes the `clip.` migration #124 bounded: a clip's
  **interpretation** now persists alongside its source notes. `lib/domain/midi/store/`
  adds the serialisation surface — a polymorphic `MidiTransformCodec` (a `type`-
  tagged, frozen wire contract over all ~20 transforms; `domain.` subscriptions
  persist by name and re-resolve live, `custom` transforms persist by definition
  name and re-link against the `CustomTransformRegistry`, falling back to a
  passthrough stub), an `EdgeConditionCodec` (always / state-match / runtime-
  variable) and a `MidiTransformGraphCodec` (nodes + guarded edges, ids remapped
  on load), all bundled by a `ClipDocument` (source + `MidiClipMode` + chain +
  optional graph). `MidiClipCodec` jumps to **schema v2** carrying that document
  and migrates a v1 payload (a bare clip) forward; the seed and the store now
  round-trip the whole document. Clip-edit **dirty tracking** (deferred from #123)
  lands too: `ProjectRegistry.updateEntityPayload` + an `UpdateEntityPayloadCommand`
  (journalable, replayed by `RegistryCommandCodec`) let a new engine-side
  `ClipRegistryPublisher` (`lib/engine/state/`) watch the live chain / editor /
  graph and publish each edit into the `clip.` entity through
  `ProjectController.recordCommand` (de-duped by JSON so selection/layout noise
  never dirties), so an edited-then-saved project persists the edits, not the seed.
  Covered by unit round-trip tests (every transform, the
  graph, the document + v1 migration, the registry method + command + journal
  replay), an engine-level publisher test, and an end-to-end `clip_persistence`
  integration test (edit a note + toggle a chip → save → reload restores both).
  Issue #139 closes the loop #135 left open: on **project open** the engine now
  **adopts** the loaded `clip.` document into its *live* session, so reopening a
  saved project runs the edited clip rather than the boot `defaultDemoChain()`.
  On every `PhiEngine.bindProject` the engine decodes the bound registry's first
  `clip.` payload into a `ClipDocument` and hands it to a new
  `EngineMidiController.adoptDocument`, which mutates the shared live objects **in
  place** — `chain.source.replaceWith` + `chain.setTransforms`, `ClipEditor.reset`,
  and a re-seed of the `MidiGraphController` from the document's graph + mode (a
  new `MidiGraphController.loadFromGraph` copies a branched graph over the live
  source, best-effort laid out by topological depth since positions aren't
  persisted) — so every surface already listening follows without re-wiring. The
  decode re-resolves `DomainSubscriptionTransform` names against the project's
  `domain.` entities and re-links `CustomTransform`s against the
  `CustomTransformRegistry`, both through a `MidiTransformCodec` that gained an
  optional `timeDomains` param (symmetric with its existing `customRegistry`); the
  shell threads its registry through `bindProject`. The `ClipRegistryPublisher` is
  detached during adoption and re-bound after, so replaying the loaded clip never
  dirties the project (it re-seeds its de-dupe baseline from the adopted state).
  Covered by unit tests (codec re-resolution, `loadFromGraph`, `adoptDocument`
  chain + graph modes), an engine-level `bindProject`-adopts test (incl. domain
  re-resolution and the no-spurious-publish contract), and an end-to-end
  `clip_adopt_on_open` integration test (edit → save → reopen restores the edit
  into `engine.midi.chain`, not just the registry payload).
  Issue #186 refactors `EngineMidiController` from *the clip* into a **session
  manager** (design `docs/design/midi-clips.md` §4), the structural heart of the
  MIDI-clips epic — deliberately behaviour-neutral. A new `ClipSession`
  (`lib/engine/state/`) bundles everything the controller used to hold globally
  **per clip**: the source clip + linear pipeline (`MidiTransformChain`), the
  piano-roll edits (`ClipEditor`), the branching interpretation
  (`MidiGraphController`), the engine `MidiTransport`, and the push-on-change
  memoisation — keyed by `EntityAddress` and borrowing the engine's shared pieces
  through a `ClipSessionHost` seam. The controller now owns only the genuinely
  **shared** singletons (the MIDI output gateway, the 3D `SceneField` + agent sink,
  the global `TempoSourceStack`/hand fader, and the live `GraphEvalContext` from
  the state machine + runtime variables), keeps a `_sessions` map with one
  **edited** session (the surface binds to it exactly as it bound to the single
  controller before), and drives the one frame ticker across sessions. Its whole
  pre-refactor surface (`chain`/`editor`/`graphController`/`playhead`/`play`/
  `stop`/`bpm`/`microtonal`/`tempoFader`/`adoptDocument` + the scene actions) now
  delegates to the edited session, so every caller and the full existing test
  suite are unchanged; `adoptDocument` still swaps the edited session's clip **in
  place** (surface bindings survive), while a new `openSession(address, document)`
  seam swaps the edited session outright — the library-selection hook the panel UI
  will drive. Covered by a `ClipSession`-in-isolation unit test (a stub host proves
  the bundle plays decoupled from the manager), a session-manager test
  (`openSession` swaps/reuses the edited session, a graph-mode document restores,
  and swapping leaks neither the transport nor the previous session), plus the
  controller suite and the MIDI/scene/clip integration suite.
  Issue #187 turns that seam into **concurrent playback** (design
  `docs/design/midi-clips.md` §4). Any number of sessions now play at once, each
  minting its transport on its **own** domain clock (`ClipSession.clockName`,
  derived per address) so two phrases run in different time domains against each
  other. The manager grows `playSession`/`pauseSession`/`resumeSession`/
  `stopSession` (keyed by address), group `playGroup`/`stopGroup` (act on every
  open session beneath a `clip.` group), and `stopAll` (the panel header); the
  edited-session `play`/`stop` gain `pause`/`resume`/`loop`. **Pause** freezes the
  bound clock (tempo 0 — a tempo-0 clock holds its beat, verified in dart-yse's
  `clock_clip_test`) and `allNotesOff`s, so **resume** continues mid-loop without
  depending on the clip transport re-anchoring across a stop/play; **stop**
  rewinds. The **loop** flag (#184) is finally wired into playback — loop off
  pushes `loopBeats <= 0` (one-shot); toggling it live re-pushes only the loop
  length. **Scene keys are namespaced** per session (`ClipSession.sceneKeyBase`,
  a disjoint band the manager allocates) so concurrent clips spawn side by side in
  the one `SceneField` and a stopped clip clears **only its own** agents (the scene
  demo and other clips survive — the pre-#187 whole-field clear on stop is gone).
  Covered by concurrency + pause/resume + loop unit tests and a
  `midi_concurrent_playback` integration test driving two clips through the real
  shell.
  Issue #188 wires all of that domain + engine work into an actual **library
  panel** on the MIDI surface (design `docs/design/midi-clips.md` §3, §4) — a
  collapsible left sidebar (`lib/surfaces/midi/library/library_panel.dart`,
  default collapsed, mirroring the transform-chain sidebar) showing the `clip.`
  namespace as a tree: groups as folders, clips ordered within them (registry
  child order = the persisted `_group.json` order). A new engine-side
  `ClipLibraryController` (`lib/engine/state/`, a `ChangeNotifier`) is the panel's
  single seam over the `clip.` registry, the `EngineMidiController` session
  manager, and the `ClipLibrary` command factory: it flattens the tree into
  `ClipTreeNode`s, and every structural edit goes through the journaled command
  layer (create-entity via `ClipLibrary` for new/duplicate, `CreateGroupCommand`
  for groups, `MoveEntityCommand` for rename-refactor + drag-to-regroup,
  `ReorderChildCommand` for in-section reorder, `RemoveEntityCommand` for delete),
  applied + recorded through `ProjectController.recordCommand`. **Selection** opens
  the clip as the edited session (the roll/ghost/graph rebind to it — the surface
  keys the viewport by the edited address); the **context menu** offers new clip ·
  new group · duplicate · rename · delete (delete routing through the
  `DeleteImpactDialog` when the node is still referenced); **drag** re-parents a
  row into a group, out onto the body to un-group, or onto a sibling to reorder;
  **per-row play/loop toggles** + a playing dot, group rows play/stop their whole
  subtree, and the header carries **stop-all**. To let a row play a clip *other*
  than the one open in the editor, `EngineMidiController` gains `ensureSession`
  (open a session without making it edited); `openSession` is now that plus the
  edit-swap. The shell builds the controller when a project + MIDI subsystem are
  present and rebinds it on New/Open (registry swap). Covered by a
  `ClipLibraryController` unit test (tree/order, selection swap, every command,
  regroup/reorder reflected in the registry, per-row/group play state), a
  `library_panel` widget test (fake gateway — tree rendering, select, every
  context-menu path, drag-to-group, play/loop/stop-all), and an end-to-end
  `midi_library_panel` integration test (expand → add → select → play → stop-all
  through the real shell). **Deferred (follow-up #197):** the `ClipRegistryPublisher`
  still watches the boot session's objects, so edits made *after* a library
  selection don't yet persist — the publisher must follow the edited session.
  Issue #190 gives the piano-roll editor **length authority, auto-extend, a loop
  toggle, and a transport row** (design `docs/design/midi-clips.md` §5) — building
  on #189's parametrised header. A new `ClipTransportRow`
  (`lib/surfaces/midi/clip_transport_row.dart`) sits under the header with editable
  `bars × beats-per-bar` fields (the loop window is the clip's declared
  `totalBeats`, not the output's extent), an **auto-extend** toggle (default on),
  and — when a session is live — **play / pause / stop / loop** for the edited clip.
  `ClipEditor` gains `setLength` and `autoExtend`: entering or dragging a note past
  the end grows `bars` to fit (rounded up), journaled *with* the note edit as one
  `CompositeClipCommand` (`lib/domain/midi/edit/`, alongside the new
  `SetLengthCommand`) so a single undo restores both note and length; a velocity
  paint never re-grows. Shrinking below where notes live first warns
  (`ConfirmDialog`); the transport buttons drive the edited session through new
  `ClipLibraryController` methods (`playEdited` resumes from a pause, `pauseEdited`,
  `stopEdited`, `toggleEditedLoop`). The **loop flag now persists**: the
  `ClipRegistryPublisher` reads the live loop into its snapshot and exposes
  `republish()`, which `EngineMidiController.onEditedLoopChanged` fires on a toggle
  (fixing the prior `loop: true` overwrite). Covered by `ClipEditor` length +
  auto-extend unit tests (grow-on-entry, undo restores both, floors, velocity
  no-regrow), a `ClipTransportRow` widget test, a `midi_surface_transport` widget
  test (length applies, shrink warns/confirms/cancels, play/pause/stop against the
  fake transport), publisher loop/length persistence tests, and an end-to-end
  `midi_length_loop_transport` integration test (length field grows + persists,
  loop toggle flips + persists, header play/stop drive the transport).
  Issue #191 closes the MIDI-clip epic (design `docs/design/midi-clips.md` §5,
  §7 decision 3) with **caret step entry** and an **import/export flow polish**.
  The piano roll gains a `PianoRollCaret` (`lib/surfaces/midi/piano_roll_caret.dart`,
  a beat-position/lane edit cursor, pure view state): with the roll focused, an
  arrow key summons + moves it by one grid step, `Enter` drops a grid-length note
  at its lane/beat (through `ClipEditor.addNote`, so it undoes normally) and
  advances it, and `Escape` dismisses it — while a *selected* note still nudges
  with the arrows when no caret is up (`_arrow` routes caret vs. selection). The
  painter draws the caret as an insertion cursor (a guide at its beat + an outlined
  grid-length cell). **Import** no longer overwrites the open clip: the `MidiFileIo`
  seam now returns the picked *filename* alongside the bytes, and the surface routes
  a dropped / picked `.mid` through a new `ClipLibraryController.importFromSmf`,
  which lands it as a **new** clip entity in the selected group (the edited clip's
  group, or top level), slugged from the filename, and opens it — via the #185
  `ClipLibrary.importFromSmf` command, journaled like any create. **Export** is
  unchanged in spirit (the header writes the *selected* clip's transformed output,
  named from its leaf). A bare viewport with no library still falls back to the
  legacy in-place import. Covered by `piano_roll_caret` widget tests (summon /
  move / drop / advance at 1/8 + 1/16 grids, Escape dismisses, selection still
  nudges), a painter caret repaint test, a `ClipLibraryController` import test
  (new entity in the selected group + opened), and an end-to-end
  `midi_step_entry_import_export` integration test (caret authors a note, IMPORT
  lands a new entity, EXPORT round-trips the selected clip) — the old
  `midi_smf` integration test (which asserted the now-removed in-place overwrite)
  is superseded by it.
  Issue #198 gives the zoomed roll **independent panning** (follow-up to #189,
  which only moved the view by zooming): `PianoRollScrollbar`
  (`lib/surfaces/midi/piano_roll_scrollbar.dart`, unit-agnostic — beats for the
  horizontal bar, lanes for the vertical) and a **middle-mouse drag** (a `Listener`
  path that leaves the left button free for editing). Both feed the session-local
  view that the parent of the roll owns, so the velocity lane — sharing that view —
  scrolls in lock-step. The header snap picker's dropped `SNAP` label (a
  narrow-width layout concern) is split out to #274.
  Since issue #723 the roll holds **all MIDI pitches**, 0 to 127, a lane each.
  `PianoRollView` has two `RollAxis`es (`lib/surfaces/midi/roll_axis.dart`: scale and
  scroll position, with all zoom, scroll and clamp arithmetic). An axis that is
  `null` still fits: `beats` the whole clip, `lanes` a `PitchWindow` around the notes
  the clip opened with. That window only grows, for recorded notes or edits from
  elsewhere, so nothing moves under the pointer. `PianoRollGeometry` never clamps a
  pitch to what is in view. A drag is kept in beats and lanes, so the wheel can turn
  during it, and `NoteEditor.moved` is both its preview and its result. The arrow
  keys scroll along with the caret or the selection. Covered by `roll_axis`,
  `pitch_window`, `piano_roll_pitch` and `piano_roll_pan` tests, and end to end by
  `midi_pan` and `piano_roll_pitches`.
  Issue #136 finishes the `mix.` migration #124 bounded: a channel's **live mix
  state** (user volume, mute, solo) now persists alongside its identity. `MixStrip`
  gains `volume`/`muted`/`soloed` and `MixStripCodec` jumps to **schema v2**,
  migrating a v1 (identity-only) payload forward with defaulted keys. The engine
  restores that state when it materialises a channel from a `mix.` entity
  (`applyVolume`/`applyMuted`/`applySoloed` before the solo-aware effective-volume
  sweep), and publishes live changes back through the same
  `UpdateEntityPayloadCommand` seam #135 built — **gesture-coalesced** (design §6):
  a fader drag brackets its transient per-tick mutations between
  `beginChannelVolumeGesture` / `endChannelVolumeGesture`, so the whole drag emits
  **one** journaled `mix.` payload command on release instead of one per tick,
  while discrete mute/solo toggles persist immediately (all de-duped by JSON so a
  no-op change never dirties). `ChannelStrip` gained `onVolumeChangeStart` /
  `onVolumeChangeEnd`, wired by the Mix surface to the engine's gesture boundary.
  Covered by unit tests (strip + codec incl. v1→v2 migration, store round-trip),
  engine tests (materialisation restores state; the coalescing contract — one
  command per drag, immediate for taps/toggles, de-dupe, master no-op), widget
  tests (the fader brackets its changes with start/end), and an end-to-end
  `mix_persistence` integration test (add a channel → mute + solo + drag its fader
  → save → reload restores volume/mute/solo).
  Issue #165 opens the mix epic (design `docs/design/mix.md` §3) with
  **kind-declared group payloads** — the registry seam that lets a `mix.` group
  *be a bus*. A `RegistryGroup` now carries an optional `payload` + `references`
  (the same shape an entity does, mutable in place since a group is a container),
  so a group bus has its own fader/sends. Which kinds' groups *persist* a payload
  is a store-level declaration (`defaultGroupPayloadKinds()` → `{mix}`); for a
  declared kind the group's `_group.json` gains a `kind`/`version`/`name`/
  `references`/`payload` envelope beside the existing order/colour metadata,
  encoded by the same per-kind `EntityPayloadCodec`, while an undeclared kind
  (`clip.`) is byte-for-byte unchanged. Group payloads join the ordinary command
  layer — `createGroup(payload:, references:)` (via `CreateGroupCommand`) and a
  new `UpdateGroupPayloadCommand`/`ProjectRegistry.updateGroupPayload`, both
  journalled and replayed by `RegistryCommandCodec` — and the **back-reference
  index** now indexes a group bus's own edges, so delete-impact warns when a
  return still has a group sending to it and rename-refactor rewrites a group
  bus's sends (a `ReferenceSource` payload via `withReferenceUpdated`, or its
  declared set). No surface wiring yet — a group bus is created only through the
  domain layer until the grouped rack lands (#169); `MixStrip` grows real `sends`
  in #166. Covered by domain unit tests (registry create/update/delete-impact/
  rename-refactor over group payloads, the two commands, journal replay) plus
  in-memory and real-filesystem store round-trips (`_group.json` payload
  envelope; `clip.` groups unchanged).
  Issue #166 grows the **mix domain** (design `docs/design/mix.md` §3–§4, §10):
  `MixStrip` gains `isReturn` (a top-level return bus) and an ordered `sends`
  list of the new `MixSend` value type (`{to, level, preFader}`, slot = index),
  and `MixStripCodec` jumps to **schema v3**. A strip is now a `ReferenceSource`:
  its `references` are its send targets, so a strip's sends feed the
  back-reference index and `withReferenceUpdated` rewrites a send's `to` when its
  return is renamed/moved (the same seam group buses already use). For that, `mix.`
  payloads are stored typed, on strips and on group buses (issue #743). Send targets
  are validated at edit time — `SendTarget.isReturn`/`validate`
  (`lib/domain/mix/send_target.dart`) reject a send to anything but a top-level
  `mix.` return, so an illegal wiring never reaches the journal or the engine.
  **One-name re-alignment (§10 decision 1):** `MixStrip`'s free-form display name
  is **dropped outright** — no compat shim, a stored `name` key is simply no
  longer read. A channel is named by its **address leaf**: the engine names each
  `MixerChannel` from `address.name` (now `final`), so `renameChannel` collapses
  to a pure registry **move** (a same-slug rename is a no-op) and the surface
  header shows the slug (`lead synth` → `lead_synth`). Master state (volume, mute)
  moves into the **project manifest** (`ProjectManifest.masterVolume`/
  `masterMuted`) — master is not an entity, so its state persists there; wiring
  the live engine master into/out of the manifest lands with the engine work
  (#168). Covered by domain unit tests (strip/send/codec incl. v2→v3, the
  `ReferenceSource` rewrite, send-target validation, manifest master round-trip),
  engine tests (channels named from the address, rename-as-move, live-state
  persistence preserving sends), and the end-to-end `mix_rename_remove`
  integration test (a spaced rename now shows the slugged leaf and round-trips a
  save/reload).
  Issue #168 makes the engine **tree-aware** (design `docs/design/mix.md` §5, §8):
  `PhiEngine._syncChannelsFromRegistry` now walks the whole `mix.` tree instead of
  the flat top level — materialising a channel per node (a `mix.` group *is* a bus,
  created **before** its children so they have a parent; a top-level `return: true`
  entity is a `createReturnChannel` outside the tree with auto-upgraded send slots),
  re-parenting a moved node with `moveChannel` (a regroup keeps the same leaf name,
  so the engine correlates the gone/appeared addresses and preserves the gateway
  channel + its live meters rather than tearing it down), destroying removed nodes,
  and — in a **second pass**, once every channel exists — wiring aux sends to their
  return buses (`setSend`/`setSendLevel`/`clearSend`, reconciled against what is
  already applied). Tree **mute/solo** collapse to effective gateway volumes
  (`_recomputeEffectiveVolumes`): mute wins on the path (a soloed leaf inside a
  muted group stays silent), solo keeps the soloed nodes ∪ their descendants ∪ their
  ancestors audible, and **returns are exempt from solo** (§10 decision 3). The
  engine exposes a returns list (`PhiEngine.returns`) and a send-edit API
  (`setChannelSend`/`clearChannelSend`/`setChannelSendLevel` with
  `begin`/`endSendLevelGesture` coalescing, the same one-command-per-drag pattern as
  the fader) for the surface work (#170). **Master** volume/mute — not a registry
  entity, so manifest state (design §3) — now round-trips: `SessionState` grows
  `masterVolume`/`masterMuted` (the manifest's in-memory carrier, like tempo), the
  `ProjectController` folds them into / out of the manifest on save/open (a master
  change dirties the project), the shell mirrors them onto the engine, and
  `PhiEngine.setMasterMuted` collapses the effective master volume to zero while
  remembering the user value. The right inspector's master fader now binds to the
  session. Covered by engine unit tests (`engine_mix_tree_test` — group create/move/
  remove reconciliation, second-pass send wiring incl. sender-before-target,
  the full solo/mute truth table, returns, send-edit + gesture coalescing; plus
  master-mute effective volume in `engine_test`), controller tests (master
  volume/mute manifest round-trip + dirty-on-change), and an end-to-end
  `mix_master_persistence` integration test (drag the master fader → save → reload
  restores it).
  Issue #169 turns the flat Mix rack into the **grouped rack** (design
  `docs/design/mix.md` §7). `PhiEngine` gains a tree view — `mixTree`, a
  `MixTreeNode` forest (`lib/engine/state/`) rebuilt on every re-sync, nesting each
  non-return channel under its parent — plus the surface-facing tree-editing façade:
  `addGroup` (a `mix.` group bus via `CreateGroupCommand`), `addReturn` (a top-level
  `return: true` entity), `moveChannelToGroup` (drag-into / drag-out re-parenting via
  `MoveEntityCommand`), and `moveChannelBefore` (in-section reorder). Reorder lands as
  a new registry primitive: `RegistryGroup.reorder` + `ProjectRegistry.reorderChild`
  (order-only, no address/reference change, so no lifecycle event) and a journalled
  `ReorderChildCommand` (decoded by `RegistryCommandCodec`); the `ProjectController`
  now derives each group's `_group.json` child `order` from the **live registry** on
  save, so a reorder persists (the order of a kind's top-level children goes in
  `<kind>/_group.json`, #703). Group
  buses also finally persist their own fader/mute/solo — `_persistChannelState` writes
  through `updateGroupPayload` for a group node. The surface (`mix_surface.dart`)
  renders top-level strips + framed group sections (a group's own header strip beside
  its child strips), a `+` add-menu (`showMenu`: add channel · group · return), and a
  `Draggable` header handle per leaf strip (added as an optional `dragHandle` slot on
  `ChannelStrip`); nested `DragTarget`s route a drop — onto a group section = re-parent
  in, onto a sibling = reorder / re-parent, onto the open rack = un-group. Covered by
  domain unit tests (`reorder_child_command` — registry reorder, command apply/revert,
  journal codec), engine tests (`engine_mix_surface_api` — addGroup/addReturn, drag
  re-parenting, reorder, `mixTree`, group-bus persist), widget tests (`mix_surface` —
  group rendering, the add-menu paths, drag-to-group + un-group + reorder driven by
  real drag gestures), and an end-to-end `mix_grouped_rack` integration test (add a
  group + channels → drag both in → reorder → save → reload restores the group with
  its children in the dragged order).
  Issue #170 adds the **returns section + per-strip sends UI** (design
  `docs/design/mix.md` §4, §7). The Mix rack pins a framed **returns section**
  beside master, one `_ReturnStrip` per `PhiEngine.returns` bus — fader, mute,
  meter, **no solo** (returns are exempt, §5, via a new `ChannelStrip.soloable`
  flag) and no drag handle. Every leaf strip and group-bus header gains a compact
  **SENDS** area under it: one row per aux send — a returns-only target picker
  (`PhiSelect<MixerChannel>`), a vertical-drag level **mini-fader**, a pre/post
  toggle, and a remove `×` — plus an add-send picker while a return exists to
  target (slots auto-upgrade, no cap). The surface reads/edits sends through two
  new engine getters (`channelSends`, `returnChannelFor`) over the #168 send-edit
  API (`setChannelSend` / `clearChannelSend` / `setChannelSendLevel` +
  `begin`/`endSendLevelGesture`): editing a target rewires the slot through the
  registry sync, removing clears it, and a level drag is **gesture-coalesced**
  (the mini-fader holds a transient value during the drag; the engine journals one
  payload command on release) — the same pattern as the fader. Covered by widget
  tests (`mix_surface` — add/edit/remove send, returns-only picker, pre/post
  toggle, one-command-per-drag coalescing, group-bus sends, returns render without
  a solo button) and an end-to-end `mix_sends_and_returns` integration test (wire
  a send → flip pre-fader → drag its level → save → reload restores target,
  pre/post and level, and the return re-renders in its section). Return delete via
  the delete-impact dialog stays with #171.
  Issue #171 completes the mix epic with **layout-aware master meters + return
  delete-impact** (design `docs/design/mix.md` §6, §7). The master strip now shows
  **one meter bar per speaker output** (`ChannelStrip.outputPeaks` → a row of
  vertical bars keyed by `ChannelStrip.outputMeterKey`): two on stereo, six on 5.1.
  `MixerChannel` gains telemetry-driven `outputPeaks` (`applyOutputPeaks` notifies
  on a count change *or* a perceptible level move), and the engine's telemetry tick
  reads the gateway's live `masterOutputCount` + `masterPeakOutput(i)` — so the bar
  count follows a device/layout swap **without a restart** (user strips keep their
  single meter). **Return delete-impact**: a return strip gains a remove `×` (keyed
  `MixSurface.returnRemoveKey`, distinct from the leaf strips' shared key) that runs
  `PhiEngine.channelRemovalImpact` → the strips / group buses still sending to it →
  and, when non-empty, raises a new string-based `DeleteImpactDialog`
  (`lib/design/widgets/dialog/`, beside `ConfirmDialog`) listing them; confirming
  calls `removeChannelClearingSenders`, which clears each sender's targeting send
  (journaled payload edits) before removing the return, so no dangling send is left.
  It lists only the senders, read off the live mix model, because those are what the
  delete clears; the registry's back-reference index also has the voices that play out
  of the return.
  Covered by widget tests (`mix_surface` — stereo/5.1 bar-count derivation from the
  fake gateway, user strips stay single-meter, delete-a-return warn → confirm →
  clear, cancel keeps, no-sender direct remove; `channel_strip` — bar rendering),
  engine tests (`engine_mix_surface_api` — impact lists strip + group-bus senders,
  clear-then-remove, per-output telemetry + live count change), and an end-to-end
  `mix_master_meters_and_return_delete` integration test (stereo → 5.1 without
  restart; wire a send → delete the return → dialog warns → confirm clears it).
- **Racks & voices domain foundation** (issue #204, epic #203, design
  `docs/design/racks-and-voices.md` §3–§5) — the pure-Dart entities the racks
  epic binds *note → sound → bus* on, three new registry kinds registered in
  `RegistryKinds` + `defaultEntityCodecs()`:
  - `voice.` — `VoiceDefinition` (`lib/domain/voice/`), the keystone: an
    `internal` voice points at a `synth.` definition + `mix.` bus, an `external`
    voice carries a MIDI channel + bus; colour is an opaque design-token string.
    It is a `ReferenceSource`, so `voice → synth` and `voice → mix` edges feed the
    back-reference index (delete-impact, rename-refactor); the payload is stored
    typed, so a rename also rewrites it (issue #743). `ChannelAllocation`
    (same folder) is the immutable, copy-on-write 1–16 engine-channel table for
    internal voices — stable assignment, lowest-free reuse on delete, and a
    `ChannelExhaustedException` at the accepted v1 16-voice ceiling; it round-trips
    to JSON so allocations survive save/load.
  - `synth.` — `SynthDefinition` (`lib/domain/synth/`), an `abstract` recipe
    hierarchy dispatched on `SynthKind`: `SineSynth`, `VaSynth` (the full VA
    panel — oscillator stack, filter, amp/filter envelopes, LFO), `FmSynth`
    (bank-asset ref + patch index + optional algorithm/feedback/per-op
    overrides), `SamplerSynth` (SFZ asset *or* single-sample recipe). Definitions
    carry no engine identity — voices instantiate them.
  - `fx.` — `FxDefinition` (`lib/domain/fx/`), one effect instance = `FxKind` +
    a flat `name → value` param bag; placement lives in each `mix.` bus's ordered
    `inserts` list (`MixStrip` gained `inserts`, codec bumped to v4), so
    `mix.inserts → fx` edges also feed the index.
  - Every payload round-trips identity through its versioned codec; the
    `racks_round_trip_test` builds a synth/voice/fx/mix registry, saves & reloads
    through the store, and asserts both identity and the three delete-impact edges.
    Pure-domain issue (no user-visible surface) — covered by unit tests plus the
    serializer round-trip; UI + gateway materialisation land in later epic issues.
- **`MidiNote.channel` → `MidiNote.voice`** (issue #205, epic #203, design
  `docs/design/racks-and-voices.md` §6) — the note-flow half of the racks epic,
  no compat shim. A note now carries a `voice.` **address string** (`null` =
  unrouted → the seeded `voice.default`) instead of a bare channel int; the same
  migration threads through `DslNote`, `VoiceRoutingRule`/`SplitVoice` (voice
  refs), the transform codec, clip persistence + the edit journal, and the
  `NoteField` enum (the `channel` field dropped — a voice is an address, not a
  comparable scalar). `seedDefaultProject` now seeds `voice.default` →
  `synth.sine` → `mix.master`, and the default demo chain routes there.
  `VoiceChannelResolver` (`lib/domain/voice/`) is the pure voice-address → `0..15`
  transport-channel map (internal via `ChannelAllocation`, external via configured
  channel); at flatten time `ClipSession.pushEvents` resolves each voice through
  the `ClipSessionHost` seam and **degrades gracefully** — a note routed to an
  unknown voice plays nothing and is surfaced via `EngineMidiController.unresolvedVoices`
  rather than crashing. SMF `SmfReader`/`SmfWriter` map file channels ↔ voices
  (channel 1 ↔ `voice.default`, others ↔ `voice.channel_<n>`), so a
  voice → SMF → voice round-trip is lossless. Scene keying + voice colour fold a
  voice into a stable bucket via `voice_hash.dart`. Full engine/gateway voice
  materialisation is still a later epic issue.
- **Gateway synth surface** (issue #206, epic #203, design
  `docs/design/racks-and-voices.md` §3–§4) — the engine-bridge half that turns a
  `synth.` *definition* into a live engine voice pool, the same Real/Fake split as
  `YseGateway`/`MidiGateway`. `SynthGateway.materialiseSynth(definition, channel:)`
  (`lib/engine/bridge/`) mints a `MaterialisedSynth` handle; the handle re-applies
  an edited definition (`applyDefinition`), binds its output to a mix bus
  (`bindToBus` → `Sound.fromSynth`, re-pointing on a later call), and disposes the
  `Sound` before the `Synth` (the leak-safe order). Whether an edit re-applies
  **live** or **rebuilds** the pool is the pure, shared
  `SynthMaterialisation.needsRematerialise` rule (kind / voice-count change, an FM
  bank swap, a sampler instrument swap → rebuild; VA panel and FM patch/override
  edits → live). `RealMaterialisedSynth` wraps the confirmed yse calls per kind —
  `addSineVoices` (on the allocated channel) / `addVaVoices` + the `setVa*` panel /
  `addFmVoices` + `Dx7Bank.load` + `setFmPatch` + `setFm*` overrides /
  `addSamplerVoices` over `SfzInstrument.load`/`fromSample` — behind a
  `MixBusResolver` (bus id → `Channel`) and an `AssetPathResolver` (relative ref →
  absolute path) the engine wires in #208. The session transport grew a connection
  surface — `MidiTransport.connectSynth`/`disconnectSynth` (broadcast to an
  internal voice, channel-filtered) and `connectMidiOut`/`disconnectMidiOut` (the
  external port; the issue-#101 lazy play-connect now routes through it). Assets are
  copied project-portable via `AssetImporter` / `FileAssetImporter`
  (`lib/domain/project/store/`): an import copies a `.syx`/`.sfz`/sample into the
  `.phi` folder's `assets/` and returns a POSIX relative ref, reusing byte-identical
  files and uniquifying basename collisions. Engine-bridge seam with no user-visible
  surface (the racks UI is #209–#212), so covered by unit tests via the fakes
  (`FakeSynthGateway`, every kind + re-application + bus binding + disposal + the
  transport connections) plus the real-FS asset-importer round-trip — no integration
  test, exactly as the earlier bridge seams (`RegistryMirror`, the clip transport).
  Every pool (sine, VA, FM, sampler) registers on its voice's allocated channel,
  never omni (issue #569), so a transport's broadcast reaches only that voice.
- **Gateway fx surface + parsed MIDI-in** (issue #207, epic #203, design
  `docs/design/racks-and-voices.md` §5, §7) — the engine-bridge fx half plus the
  input stream, same Real/Fake split. `FxGateway` (`lib/engine/bridge/`) has two
  primitives: `materialiseFx(definition)` mints a `MaterialisedFx` handle (one
  `DspObject`/`Compressor` per `FxKind`, its flat `params` map applied through
  click-free setters — a same-kind edit applies live, a kind change rebuilds), and
  `createChain(busChannelId:)` mints an `FxChain` that links a bus's `inserts`
  handles head-to-tail and places the head pre-fader via `Channel.dsp`.
  `FxChain.setInserts(ordered)` is build (first call) · reorder (new order) ·
  detach (empty list) in one, borrowing the handles (the owner disposes them).
  `RealMaterialisedFx` maps each kind to its factory + recognised param keys
  (`frequency`/`q`/`impact`/taps/`grain*`/compressor curve …); `patcherInsert` is
  **reserved** — it builds no object (`isPlaceable == false`) and a chain skips it
  until the patcher epic wires it. Reorder is cycle-safe **without** a wrapper
  unlink (the wrapper's `DspObject.link` can't clear a `next`; the native API can —
  filed **yvanvds/dart-yse#42**): `RealFxChain` keeps a permanent bypassed
  **terminator** `DspObject` as the tail, re-linking every real object to its
  successor (the next insert or the terminator) on each placement, so no stale edge
  survives and the walk always ends at the terminator. The **parsed MIDI-in stream**
  grows `MidiGateway` with `inputEvents` — a `Stream<MidiInputEvent>` (note on/off +
  velocity + 1-based channel + port) decoded from the bridge's `MidiInParsedMessage`
  by the pure, yse-free `MidiInputEvent.fromParsed` (velocity-0 note-on → note-off;
  non-note messages filtered); one `RealMidiGateway` subscription drives both the
  unchanged activity tick (design §6) and the new note stream (design §7). Nothing
  routes these events yet (arm/audition is #211) and the fx gateway has no UI
  consumer yet (#212), so — like #206 — this is a non-user-visible seam covered by
  unit tests via the fakes (`FakeFxGateway`'s chain build/reorder/detach faithfully
  simulates the terminator link-walk to prove reorder never cycles; `FakeMidiGateway`
  emit helpers) plus the pure `MidiInputEvent.fromParsed` decode; no integration test.
- **Engine voice/fx materialisation + session transport wiring** (issue #208,
  epic #203, design `docs/design/racks-and-voices.md` §3, §5, §6) — the engine
  layer that turns the #206/#207 gateway primitives into live sound, reconciled
  against the registry the way `mix.` channels are. A new `RackMaterialiser`
  (`lib/engine/state/`) runs at the tail of `PhiEngine._syncChannelsFromRegistry`
  (bus ids must exist first) and materialises, **keyed by address so live engine
  state survives a re-sync**: one engine synth + `Sound` per **internal `voice.`**
  (instantiated from the voice's `synth.` definition on the voice's allocated
  engine channel, bound to its `mix.` output bus — two voices sharing one
  definition each get their **own** synth, so a definition edit re-applies to
  every dependent voice; a `SynthMaterialisation.needsRematerialise` edit rebuilds
  a fresh handle while a live edit / bus re-point mutates in place; re-pointing a
  voice's synth swaps the sound behind its stable identity), and one linked
  `DspObject` chain per **`mix.` bus with `inserts`** (the ordered `fx.` instances
  materialised as handles, placed via the `FxChain`; reorder / remove / delete
  follows the registry). It owns an internal-voice `ChannelAllocation` and hands
  the fresh `VoiceChannelResolver` + voice→synth map to
  `EngineMidiController.bindVoices` on every re-sync. **Session transports connect
  by routed voice:** `ClipSession.pushEvents` now reconciles its transport's
  connections against the voices its clip routes to — `connectSynth` for every
  internal voice with a materialised synth (keyed by handle identity, so a
  re-materialised synth reconnects while a live-edited one stays), `connectMidiOut`
  when any routed voice is external, disconnecting on re-route and on stop /
  teardown (the `ClipSessionHost` seam grew `synthForVoice` / `isExternalVoice`).
  `RealMidiTransport.play` no longer force-connects MIDI-out (the #101 lazy
  connect) — the session drives it — so an internal-only clip no longer bleeds to
  the external port. Deferred-disposal ordering (retire handles only **after**
  `bindVoices` lets playing sessions disconnect them) keeps a live re-point
  leak-safe. An unknown / deleted voice in a playing clip still degrades
  gracefully (notes silent + surfaced via `unresolvedVoices`). `PhiEngine.production`
  wires `RealSynthGateway` / `RealFxGateway` with a `MixBusResolver` the real yse
  gateway builds over its live channels; asset refs resolve against the
  project folder (#576, below). Non-user-visible engine-bridge seam (the racks UI is
  #209–#212, real audio needs the DLL), so — like #206/#207 — covered by unit
  tests via the fakes: an engine-level `engine_racks_test` (materialisation
  lifecycles, live-vs-rebuild re-application reaching all dependent voices, bus /
  synth re-point, fx chain build/reorder/detach, graceful degradation) plus
  `clip_session_test` transport-connection cases; no integration test.
- **Racks surface shell** (issue #209, epic #203, design
  `docs/design/racks-and-voices.md` §8) — the first *user-visible* racks slice: a
  new **Racks** rail entry (between MIDI and Mix) opening a three-pane surface
  (`lib/surfaces/racks/`). A shell-owned `RackDefinitionsController`
  (`lib/engine/state/`, a `ChangeNotifier`) is the panel's single seam over the
  `synth.` / `fx.` / `voice.` registry namespaces and the journaled command layer
  — built whenever a project supplies the registry (no engine dependency), rebound
  on New / Open like the clip-library controller:
  - **Left — `DefinitionsPanel`**: the `synth.` and `fx.` namespaces as two
    independent trees (SYNTHS above, EFFECTS below), flattened into `RackTreeNode`s
    in registry order, each leaf tagged with its kind (`va`, `lowpass`, …). Full
    registry affordances: a per-kind **add** menu (sine · va · fm · sampler for
    synths; one entry per real `FxKind` — the reserved `patcherInsert` is not
    offered — for effects) on each section header and group row, **new group**,
    drag-**reorder** within a section, drag-**regroup** into / out of a group
    (cross-kind drops rejected), **duplicate** (leaf), **rename** (= refactor via
    `MoveEntityCommand`), and **delete** through the `ConfirmDialog` /
    `DeleteImpactDialog` (a synth stranding a `voice.`, an fx an inserting `mix.`
    bus). Every create/move/delete is a `CreateEntityCommand` /
    `CreateGroupCommand` / `MoveEntityCommand` / `ReorderChildCommand` /
    `RemoveEntityCommand` applied + recorded through `ProjectController.recordCommand`.
  - **Center — `DefinitionEditorPane`**: selection (tap a definition) drives it;
    it renders a titled header (`name` + `namespace · kind`) and dispatches the
    body to the per-kind editor (issue #210, `lib/surfaces/racks/editors/`):
    `SineSynthEditor` (voice count), the full sectioned `VaSynthEditor`
    (oscillator stack with add/remove, wavetable, filter, amp + filter envelopes,
    LFO, gain, voice count), `FmSynthEditor` (bank picker, a patch browser listing
    the bank's `patchName`s, algorithm/feedback/transpose, the 6-operator grid),
    `SamplerSynthEditor` (SFZ *or* single-sample recipe + range fields), and
    `FxEditor` (one labelled row per param — universal `impact`/`bypass` plus the
    kind's params from `fxParamsFor`). Rows are shared token-built controls
    (`EditorSection`, `EditorSliderRow`, `EditorNumberRow`, `EditorChoiceRow` over
    `PhiSelect`, `EditorToggleRow` over `PhiToggle`). **Every edit is a journaled
    payload command** through `RackDefinitionsController.updateSynth`/`updateFx`
    (one `UpdateEntityPayloadCommand` recorded via `ProjectController.recordCommand`);
    **continuous sliders gesture-coalesce** — `EditorSliderRow` holds a transient
    value while dragging and commits **once** on pointer-up, so a slider sweep is
    one undoable edit. Two injected seams feed the asset-backed editors: a
    `FmBankReader` (`lib/domain/synth/`, production `Dx7FmBankReader` in
    `lib/engine/bridge/` over `Dx7Bank`) browses a bank's patch names, and a
    `RackAssetSource` (`lib/surfaces/racks/`, production
    `FileSelectorRackAssetSource` = `file_selector` + a `FileAssetImporter` bound
    to the live project location) imports a picked `.syx` / `.sfz` / sample into
    the project's `assets/` folder and hands back the project-relative ref — both
    fakeable, both wired from the shell.
  - **Right — `VoicesPane`**: one **editable** card per `voice.` (issue #211) —
    colour swatch + name + **arm** toggle, an internal / external **kind** toggle,
    the **synth** picker (internal) or **channel** picker (external), the **bus**
    picker (`mix.master` + user buses), and six **colour** quick-picks; a header `+`
    adds a voice, a row `⋯` menu renames (= refactor) / deletes (with impact). Every
    edit threads through `RackDefinitionsController.updateVoice` / `newVoice` (a
    journaled payload command; a re-point also refreshes the back-reference index).
    Below the cards a one-octave **test strip** auditions the armed voice from the
    mouse. See the voices-pane / audition entry below.
  The definitions controller / view-models are unit-tested (`rack_definitions_controller_test`
  — trees, per-kind create, duplicate, rename-refactor, delete-impact, regroup,
  reorder, voices, rebind, **synth/fx decode + `updateSynth`/`updateFx` journaling**),
  the panes + editors widget-tested (`racks_surface_test` — tree + chips render,
  selection → editor routing, per-kind add menus, group, duplicate, rename, delete +
  delete-impact, drag reorder/regroup, null-controller hint; `definition_editors_test`
  — VA slider drag coalesces to one command, wave select, sine voice count, FM patch
  browser populating from a fake bank + patch select + bank import, sampler sample
  import, fx param slider + bypass toggle), and end-to-end `racks_surface` +
  `racks_editors` integration tests drive the real shell (open Racks → select the
  seeded `synth.sine` → edit its voice count → add a VA synth → a real detune-slider
  drag mutates the payload and dirties the project).
- **Voices pane: bind / colour / kind, arm-for-input, test strip, roll audition**
  (issue #211, epic #203, design `docs/design/racks-and-voices.md` §7, §8) — the
  last user-visible racks slice, turning #209's read-only voices scaffold into a
  full editor plus the audition path. **Editing** grows `RackDefinitionsController`
  with `voiceAt` / `updateVoice` (journaled `UpdateEntityPayloadCommand`) /
  `newVoice` / `synthDefinitions` / `mixBuses`; `VoicesPane` renders each voice as
  an editable card (kind toggle, synth ↔ channel picker, bus picker, six colour
  quick-picks, arm toggle, `⋯` rename/delete) with a one-octave test strip.
  **Audition** (design §7) is an *immediate* path, bypassing the transport: the
  engine bridge grows `MaterialisedSynth.noteOn`/`noteOff` (internal voices → the
  `Synth` on its channel) and `MidiGateway.sendNoteOn`/`sendNoteOff` (external voices
  → the open MIDI-out), and `EngineMidiController` exposes `auditionNoteOn`/`Off`
  (internal vs external dispatch), `auditionPreview` (a note-on + timed note-off for
  the roll), and an `inputEvents` passthrough. A shell-owned
  `VoiceAuditionController` (`lib/engine/state/`, a `ChangeNotifier`, built only with
  a MIDI subsystem) holds the **single armed voice** (arming another disarms + releases
  the first), subscribes to the parsed MIDI-in stream and plays the armed voice on
  every incoming note (channel ignored — arm overrides routing), and backs the test
  strip's press/release. **Roll audition** (design §7, closing #191's caret-sound
  deferral): `PianoRollEditor` gains an `onAuditionNote` callback fired when a note is
  clicked (selected or added) or stepped in with the caret; `MidiSurface` wires it to
  `EngineMidiController.auditionPreview(note.voice, …)` so a clicked note previews
  through its **routed voice**. Unit-tested (`rack_definitions_controller_test` voice
  editing; `voice_audition_controller_test` single-arm + MIDI-in + strip + release;
  `engine_midi_controller_audition_test` internal/external/preview), widget-tested
  (`voices_pane_test` row editing, kind switch, single-arm, strip; `piano_roll_audition_test`
  the three preview triggers), and an end-to-end `voices_pane` integration test (arm →
  test strip sounds the materialised synth; kind switch to external; a roll click
  previews through the routed voice).
- **Mix INSERTS area: fx placement, reorder, move-with-impact** (issue #212, epic
  #203, design `docs/design/racks-and-voices.md` §5) — the last racks slice, the
  user-visible home for the `mix.inserts` schema (#204) + fx gateway/engine
  (#207/#208) + fx editors (#210). Each leaf strip and group-bus header in the Mix
  surface (`lib/surfaces/mix/mix_surface.dart`) gains an **INSERTS** area beneath
  the strip (mirroring the SENDS area): the bus's ordered `fx.` chain as one row
  per placed effect (name + kind), a `+ insert` `PhiSelect` picker over the fx not
  already on this bus, drag-to-reorder by a per-row grip (`Draggable`/`DragTarget`,
  drop places the dragged insert before the target — the strip-reorder idiom), and
  a per-row `×` remove; hidden entirely when the project defines no fx. Placement
  is a **journaled `mix.` payload edit** the engine's `RackMaterialiser` (#208)
  turns into a live `DspObject` chain on the ensuing re-sync — the surface only
  edits the ordered `inserts` list. The **one-bus invariant** (racks §5): the
  picker annotates an fx already on another bus (`big_delay · on drums`), and
  choosing it **moves** it — a `ConfirmDialog` names the losing bus, then the
  engine removes it there and appends here (each its own journaled command). New
  `PhiEngine` surface (all reading/writing the strip payload through the shared
  `_persistStripPayload` de-dupe): `channelInserts` / `availableFxFor` /
  `busHoldingInsert` / `fxKindOf` (reads) and `addChannelInsert` (append + move) /
  `removeChannelInsert` / `moveChannelInsertBefore` (edits). Live-code addressing
  is already satisfied — fx params reach by entity address through the registry
  (`fx.big_delay`), so no new seam here. Reverb stays engine-default (no UI, §9);
  the master strip and returns carry no inserts (no backing `mix.` strip / out of
  the issue's "strip + group-bus header" scope). Covered by unit tests
  (`engine_mix_inserts_test` — read surface, add/remove, move-with-impact,
  reorder, journaling), widget tests (`mix_inserts_test` — place from the picker,
  drag reorder, remove, the move confirm + its cancel), and an end-to-end
  `mix_inserts` integration test (place three, reorder, move across strips → save
  → reload restores each bus's chain in order).
- **Patcher domain foundation** (issue #218, patcher epic, design
  `docs/design/patcher.md` §3) — the pure-Dart entities the patcher epic binds on,
  a new `patch.` registry kind (`RegistryKinds.patch` + `defaultEntityCodecs()`),
  TDD, no user-visible surface. **The payload is the engine dump.** `PatchPayload`
  (`lib/domain/patcher/`) wraps the engine `dumpJson` (graph *and* layout — node
  positions ride in the object GUI properties the shipped gateway writes) under a
  `dump` key; there is **no parallel Phi-side graph model**. It compares by value
  (a deep, order-independent JSON compare over the dump) so a round-trip
  asserts identity. It is stored **typed** (`PatchCodec`, one of the
  `typedPayloadCodecs`) and is a `ReferenceSource`: its references are the
  abstractions its boxes name, the only thing Phi reads inside a dump (`PatchDump`,
  issue #725). So a rename rewrites the box names in the payload, also in a crash
  recovery. **Edits are journaled gesture commands.**
  A pure-domain `PatchEditGateway` seam names the incremental patcher operations
  (create / restore / remove / connect / disconnect / move / setParam, plus the
  reads a reversible delete captures) that the engine's per-entity gateway will
  implement (epic issue 2); six `ProjectCommand`s in `lib/domain/patcher/commands/`
  forward one gesture each and `revert` its inverse — `AddObjectCommand`,
  `DeleteObjectCommand` (captures the object spec + its cables so undo restores
  both), `ConnectCommand`, `DisconnectCommand`, `MoveNodeCommand`,
  `ParamChangeCommand` — each `entitiesTouched` = the `patch.` address (so save
  re-dumps it) and `toJson`-serialisable for the journal. `restoreObject` recreates
  a deleted object under its **same id** so cables and later gestures stay valid
  across an undo/redo cycle. Value types `PatchPoint` / `PatchConnection` /
  `PatchObjectSpec` (`lib/domain/patcher/`, pure Dart — no `dart:ui`) are the
  gesture vocabulary; the old Flutter-coupled `PatchGraph`/`PatchNode` demo-canvas
  model is untouched (the surface rework is a later epic issue). The **back-reference
  seam** rides the registry's existing generic index: a future `fx.` placement of
  kind `patcherInsert` wrapping a `patch.` reference registers, so delete-impact
  lists it. Pure-domain issue (no surface, no gateway wiring), so — like #204 —
  covered by unit tests via a `FakePatchEditGateway` test double (payload/codec/
  value-type round-trips, every command apply/revert incl. LIFO undo of a mixed
  stack) plus a `patch_round_trip` acceptance test (store save/load identity +
  delete-impact surfaces the placement referent, in memory and after reload); no
  integration test. Gateway generalisation, entity↔instance reconciliation, and the
  surface are the following epic issues.
- **Patcher engine reconciliation + source placement** (issue #220, patcher epic,
  design `docs/design/patcher.md` §3, §4, §8) — the engine-side counterpart of
  #218/#219 that materialises a live native patcher per open `patch.` entity. A new
  `PatchReconciler` (`lib/engine/state/`) is the patcher analogue of the `mix.`
  channel sync and the `RackMaterialiser`: it `sync`s one [PatcherGateway] instance
  per `patch.` entity — **parsing the payload dump on open**, keyed by address so a
  survivor keeps its live native graph across an unrelated re-sync — and tears the
  instance down on delete/close. **Source placement lifecycle:** `PatchPayload`
  grows a `placement` field (the `mix.` bus, a *soft* pointer — not one of its
  registry references); the reconciler mounts a placed patcher as a `Sound`
  (`mountAsSource`) on that bus, `start`ed/`stop`ped explicitly. **Every patch has
  two audio channels** (issue #710), tutorials included: `~dac` has a left and a
  right inlet, `~adc` a left and a right outlet. The `Sound` is mounted at
  `spread` 1, so the left inlet reaches the left output alone and the right the
  right, each at the pan law's √½. An inlet without a cord is silent, as a source
  and as an effect. Measured on every output, for a track, a Mix strip and the
  master, by `engine_patch_stereo_audio_engine_test.dart`. Placement persists;
  running state does **not**, so a loaded project starts silent (consistent with
  clips). A running source is kept mounted on its current bus across re-syncs; a
  placement naming a bus absent from the live mix **degrades gracefully** — the
  source is left unplaced and a `PatchPlacementNotice` surfaces through
  `PhiEngine.lastPatchNotice` (the `AudioDeviceNotice` shape). A patch whose
  dotted path exceeds `PatcherGateway.maxInstanceNameLength` (the engine's 55-char
  patcher-name cap) opens anonymous and raises the same notice with a `null` bus,
  so it is never silently unreachable on `patcher.<name>.<slot>` (issue #452).
  **Dump-to-payload on
  save:** the reconciler's `flushToPayloads` re-dumps each open patcher into its
  entity payload (via `UpdateEntityPayloadCommand`, only when the dump changed),
  wired to a new `ProjectController.onBeforeSave` hook the shell sets to
  `PhiEngine.flushPatchPayloads` — so save/autosave captures the *live* patch, not
  the last-loaded one, with dirty-tracking carried by the gesture commands (the
  surface epic applies them). `PhiEngine` exposes `patches` (an inspection handle —
  surfaces drive the reconciler through `PatchLibraryController.start` / `.stop`,
  issue #407), `flushPatchPayloads`, and `lastPatchNotice`;
  the reconciler is created on `start`, synced at the tail of the channel sync (bus
  ids resolve first), and torn down on project swap / stop. Covered by unit tests
  (`patch_reconciler_test` — open/edit/save round-trips, mount/unmount/start/stop,
  teardown on delete, graceful degradation; `patch_payload_test` placement cases),
  an engine wiring test (`engine_patch_reconciliation_test`), a `ProjectController`
  `onBeforeSave` hook test, and an end-to-end `patch_source_persistence` integration
  test (edit a live patcher → save → reload re-materialises the edited patch,
  placement intact). The surface + the gesture-command edit adapter are following
  epic issues.
- **Patcher palette + reference panel** (issue #221, patcher epic, design
  `docs/design/patcher.md` §5) — the epic's first UI slice, driven entirely by the
  gateway metadata. A left `PatcherPalette` (`lib/surfaces/patcher/palette/`) reads
  `PatcherController.objectTypes()` (the gateway's `PatchObjectDescriptor`
  passthrough), groups the catalogue into `PatchObjectCategory` sections, filters
  live on name + description, and draws DSP (`~`) entries in the cool accent vs
  control (`.`) grey; the subpatch type is already filtered upstream (§10 decision
  2). Each entry is a `Draggable<PatchObjectDescriptor>` — **drag-to-create**
  resolves the drop point to canvas-local coords through the live pan/zoom
  transform and creates the object there via a new `PatcherController.addObject`
  (documented default args from the descriptor's params, ports read back from
  `inspect`, box sized to fit — reusing a hand-authored body's `defaultSize` when
  the type has one). A right `PatchReferencePanel` (`lib/surfaces/patcher/reference/`)
  renders the engine's own documentation for the selected palette entry **or a
  tapped canvas node** — description, per-inlet accepted-kinds + range, per-outlet
  data type + range, creation params + defaults; no hardcoded catalogue.
  `PatcherNodeView` now headers from the node's own title and renders a
  hand-authored body only when the type has one (else empty), so any dropped engine
  object lands as a real node rather than an error placeholder. Covered by palette +
  reference-panel widget tests (sections, search on name/description, subpatch
  absent, DSP accent, full-metadata render, empty state), surface widget tests
  (drag-create landing a node at the drop point; tap-a-node → reference), and an
  end-to-end `patcher_palette` integration test (summon → sections → tap-to-document
  → drag-create). Per-node live GUI bodies / params dialog are a following epic issue.
- **Patcher canvas interactions** (issue #222, patcher epic, design
  `docs/design/patcher.md` §6) — the canvas rework that makes the surface editable.
  **Body dragging** replaces the old select-an-outlet-first move: a drag anywhere on
  a node moves it (and the rest of the selection) live, committing one
  `MovePatchNodesCommand` on release. Since issue #352 the drag — like select,
  double-click and the marquee — is driven from the canvas's own raw `Listener`
  rather than recognisers on the nodes: a `GestureDetector.onPan` only accepts after
  ~18px and then discards that distance, so the node lagged the pointer and short
  drags did nothing. The canvas measures **scene-space** deltas from the press point
  (so the zoom scale is already divided out), starts the drag at its own 4px click
  slop, and only counts *movement-free* presses towards a double-click. Since issue
  #378 whether a live GUI body (fader, number field, message box) answers a press at
  all is the canvas's **mode**, not the node's type: in edit mode every body is inert
  and a press anywhere on a node drags it; in run mode the bodies own every press and
  nothing moves. `PatchGraph` re-broadcasts each `PatchNode`'s own notifications, so
  a move (drag preview, undo, redo) actually repaints the canvas and its cables.
  **Typed cables:** the ghost dragged from an outlet and the finished cable (#674)
  are both coloured by the outlet's `OutType` (`patchOutletColor`,
  `lib/surfaces/patcher/`; port dots keep the node's voice),
  compatible inlets light up, and an incompatible drop is refused with a visible
  reject banner — compatibility is a pure `patchPinsCompatible`
  (`lib/engine/bridge/patch_pin_compatibility.dart`, buffer→DSP inlet, float/int
  interchangeable, etc.) over the catalogue's `accepts` mask + `isDspInput`, exposed
  on the controller as `outletTypeOf` / `inletAcceptsOf` / `canConnect` (the low-level
  `connect` stays permissive for the seed). Since yse 0.3.0 (#565) the engine sums
  several signal cables into one inlet, so `canConnect` allows fan-in. The
  engine has the last word on a cable (#484): `PatcherGateway.connect` returns a
  `PatchConnectResult` (`lib/engine/bridge/`, yse's `PatcherConnectResult` plus
  Phi's own `incompatible`), `addCablePrimitive` mirrors only a cable the engine
  holds (`isWired`: made, or a duplicate), and the gestures journal a connect or re-route only after
  the engine took it (`UndoScope.record`). So a signal loop, a `~tapin` link
  into anything but a `~tapout`, or a cord across a `~poly` / `~pfft` boundary is
  never drawn. `PatcherController.checkConnect` predicts the engine's answer from
  the mirror (#666), and `canConnect` is its `ok`, so a drag lights up only what a
  drop will take; only the `~poly` / `~pfft` boundaries are left to the engine.
  A link is a kind of its own, `PatchPortKind.link` on the port and cable and
  `PatchOutletType.link` in the catalogue. It fits only an inlet with
  `PatchInletAccept.link` (a `~tapout`'s left one), and `closesSignalLoop` (a walk
  over the signal cables) skips it, as feedback through a delay line is legal.
  `patchRejectText` puts the result in the banner, and `PatchCableStroke`
  (`lib/design/widgets/patcher/`) draws cable and ghost alike: solid audio, dashed
  messages, a neutral double line for a link.
  Pinned on the real engine by `integration_test/patcher_signal_cables_test.dart`.
  `PatcherGateway.parseJson` returns how many saved cables the engine dropped
  on load. The `PatchReconciler` raises a `PatchPlacementNotice` for a project
  patch that lost any (`integration_test/patch_dropped_cables_notice_test.dart`). Clicking a cable selects it (bezier
  hit-test via `PatchCableGeometry`); `Delete` removes it. **Selection** rides the
  `PatchGraph` (a node set + an optional cable): click / shift-click / marquee over
  empty canvas; `Delete` removes selected nodes with their cables; `Ctrl+D`
  duplicates the selection (objects + intra-selection cables, offset one grid step).
  Every mutation is a `ProjectCommand` on the controller's per-surface `undoScope`
  (`lib/engine/state/patcher_commands/` — move / connect / delete-cable /
  delete-nodes / duplicate / set-params / reroute-cable / create-object /
  retype-object), so `Ctrl+Z/Y` walk them; a delete's undo restores each
  object under its **same logical id** (the controller decouples `PatchNodeId` from
  the churning native handle via an id map), keeping cables and lower undo commands
  valid. The canvas hosts the scene in a plain pan/zoom `Transform` (not an
  `InteractiveViewer`, whose scale recogniser swallowed node/cable drags): middle-drag
  pans, the wheel zooms, two fingers on a touchpad pan and a pinch zooms about the
  pointer (a trackpad-only scale recogniser, so a body that scrolls, like a long
  `~playlist`, wins the fingers in the gesture arena; issue #735), a left-drag over
  empty canvas marquees, and the surface takes
  keyboard focus on release (after the pane's own grab) so the editor keys land.
  The `Transform` is laid out at the scene's full size (#650): a viewport-sized box
  under it left run-mode bodies beyond the first screenful deaf after a pan or
  zoom-out. Integration tests reach off-screen objects the same way a user does,
  through `bringIntoView` (`test/surfaces/patcher/test_support/`), which middle-drags
  the canvas from empty space; every tutorial test's tap helper goes through it,
  proven by `integration_test/patcher_canvas_reach_test.dart`.
  Covered by unit tests (compat, graph selection, and every gesture command's
  apply/undo/redo incl. logical-id stability across a delete), canvas widget tests
  (body drag, compatible/incompatible cable drops, cable delete, marquee + shift-click,
  delete-with-cables, duplicate — each with undo/redo, plus the #352 drag regressions:
  1:1 tracking on screen under the touch slop and while zoomed, select-then-drag,
  a press beside an outlet, and a GUI body keeping its own press), and an end-to-end
  `patcher_canvas` integration test (drag · delete-with-cables · duplicate, all undo,
  with the dragged node's rendered header asserted to travel exactly as far as the
  pointer).
- **Patcher node internals** (issue #223, patcher epic, design
  `docs/design/patcher.md` §7, §10 decision 3) — **live GUI bodies** + a
  **metadata params dialog**. The gateway grows two calls consumed FFI-free by the
  surface: `guiValue` (yse's live display value) and `setParams` (reconfigure an
  object's creation args); the controller wraps them as `guiValueOf` / `argsOf` /
  `setNodeParams` plus the undoable `applyParams`. Five control objects are now
  **operable directly on the canvas** (bodies under `lib/surfaces/patcher/nodes/`,
  registered in `patcher_node_types.dart`): the generalised `.slider` (a `PhiFader`,
  its readout the object's `guiValue`), `.t` toggle (`PhiToggle` → `sendFloat` 1/0),
  `.b` button (a bang → `sendBang`), `.i`/`.f` number (an editable readout that pushes
  `sendFloat` then re-reads `guiValue`, so it shows the authoritative engine value —
  a cable into its inlet would set the same), and `.m` message (its args, fired as a
  bang on tap; since #520 the message the engine holds). Non-GUI nodes got a **double-click params dialog** — one field per
  documented `PatchParamDescriptor` (name · doc · default · range), seeded from the
  node's current args, joined back into a positional arg string and applied through
  `setParams` as a single `SetPatchParamsCommand` on the surface `undoScope` (so the
  whole edit round-trips under one Ctrl+Z). Double-click is detected from raw pointer
  timing in the canvas (a nested `GestureDetector.onDoubleTap` would delay the node's
  single-tap select). *(The dialog is **retired** since #382: the same double-click
  now opens the object box itself for typing, through the same journaled
  `applyParams`. `PatchParamsDialog` and its folder are deleted.)* Covered by unit
  tests (controller `guiValueOf` / `setControlBang` / `applyParams` undo/redo +
  unknown-handle tolerance), widget tests (each body's interaction reaching the fake
  gateway, the number body's `guiValue` display refresh), and an end-to-end
  `patcher_node_gui` integration test (operate the seeded slider → `sendFloat`;
  double-click `~sine` → retype the frequency → `setParams` into the live patch).
- **Patcher entity strip + source-on-bus placement** (issue #224, patcher epic,
  design `docs/design/patcher.md` §3, §4, §8) — the slice that joins the surface
  (which until now edited a single hardwired demo patcher) to the per-entity world
  #218–#220 built. A new `PatchLibraryController` (`lib/engine/state/`, the patcher
  analogue of `ClipLibraryController`) drives an **entity strip**
  (`lib/surfaces/patcher/library/patch_entity_strip.dart`) over the `patch.`
  namespace: a collapsible tree (groups + ordering) with the standard affordances —
  new / duplicate / rename (= refactor) / delete (impact dialog) / new group /
  drag-regroup / reorder — each a journaled registry command via a pure-domain
  `PatchLibrary` (`lib/domain/patcher/`, `newPatch` / `duplicate`) or the shared
  registry commands, recorded through the project controller like every other edit.
  **Opening** a patch (one at a time in v1) binds a cached `PatcherController.bound`
  editor to the [PatchReconciler]'s **live native instance** for that entity
  (`instanceIdOf`) — the surface edits the *same* patcher the reconciler mounts, so
  the editor never owns the instance and switching leaks nothing (cached editors are
  disposed only on delete / project swap, never touching the reconciler's native
  patcher). `PhiEngine.patcher` is now the *open* editor; the engine seeds a default
  `patch.` entity when a patcher-enabled project carries none (the entity-strip
  analogue of the demo clip seed) and opens it, so existing surface flows keep a
  patch to edit. The first patch in strip order opens, in a group or not; whether
  the patcher runs is `PhiEngine.patchLibraryOrNull`, not `patcherOrNull`, which is
  also null with no patch open (issue #732). **Source placement:** a `PatchPlacementBar`
  (`lib/surfaces/patcher/placement/`) pairs a `PhiSelect` over the placeable mix
  buses (`PhiEngine.patchBusOptions` → master + strips + group buses + returns as
  `PatchBusOption`s) with a start / stop toggle; picking a bus records the placement
  in the payload (`UpdateEntityPayloadCommand`, so it persists + journals) and
  re-syncs the reconciler, start / stop mount / unmount the source through the
  reconciler. Placement persists; running state does not (a loaded project starts
  silent); unplaced patches stay editable silently. Covered by unit tests
  (`patch_library_test`, `patch_library_controller_test` — tree, open/switch with no
  instance leaks, every affordance, placement + start/stop + persistence), widget
  tests (`patch_entity_strip_test`, `patch_placement_bar_test` — each affordance and
  the placement UI against the fake gateway), and an end-to-end
  `patcher_entity_strip` integration test (switch patches → place on master →
  start/stop; a placement round-trips a save/reload). **v1 limitation, resolved in
  #308:** opening a patch loaded from disk (or renaming the open one) showed an
  empty canvas until edited — the editor's node mirror wasn't rebuilt from the
  reloaded engine dump; the audio (reconciler-materialised graph) was unaffected
  either way.
- **Patcher as an insert effect** (issue #225, patcher epic, design
  `docs/design/patcher.md` §4 role 2, §11; the last slice of the epic) — the
  reserved `fx.` kind `patcherInsert` (racks §5) becomes real, wiring a patcher
  into a mix bus's insert chain through the existing racks seam. `FxDefinition`
  (`lib/domain/fx/`) gains an optional `patch` reference and is now a
  `ReferenceSource`: a `patcherInsert` fx wraps a `patch.` entity by address, so
  `fx → patch` is a back-reference edge (delete-impact on the patch lists its
  insert wrappers). `fx.` payloads are stored typed (`FxCodec`, one of the
  `typedPayloadCodecs`), so a patch rename or move rewrites the address inside the
  wrapper, and the live insert plays on (issue #734). The engine materialises
  it as a `DspObject.patcherInsert` that **borrows** the patch's live native
  patcher — so the same graph the editor edits is heard live through the insert.
  The patch processes the first two outputs of its bus; libYSE passes any further
  ones through dry (issue #710). A
  new bridge `PatcherInsertSource` seam (`lib/engine/bridge/`, implemented by
  `RealPatcherGateway`) hands the fx gateway that native `Patcher` by instance id;
  `FxGateway.materialiseFx` gained a `patchInstanceId`, and a patcher-insert handle
  is placeable only while its patcher resolves (else the chain skips it, like the
  old reserved stub). The `RackMaterialiser` resolves the wrapped patch's instance
  through a seam and rebuilds the handle when it appears / vanishes. To keep the
  live chain safe, `PhiEngine._syncChannelsFromRegistry` now runs the patcher
  subsystem in **two phases** around the rack sync — `PatchReconciler.materialise`
  (create patchers so a chain can borrow one), then `_racks.sync`, then
  `PatchReconciler.teardownRemoved` (free a deleted patch's native patcher only
  after the chains that borrowed it have been detached), so no wrapper ever links a
  freed patcher. **Placement UI:** the mix INSERTS picker (#212) additionally
  offers each patch with no wrapper yet as `patcher · {name}` — picking it creates
  the wrapping `fx.` entity (`PhiEngine.addPatchInsert` / `availablePatchesToInsert`)
  and places it, after which it obeys the same one-bus move-with-impact + reorder
  as any other insert (a placed patch's wrapper then flows through `availableFxFor`,
  not the patch list, so the two are never double-offered). Deleting an inserted
  wrapper lists the bus, strip or group. Covered by unit tests
  (`fx_definition_test` patch reference / references / refactor round-trips;
  `engine_patcher_insert_test` — create + place, materialisation into the chain
  borrowing the live instance, delete-impact both directions, removing the patch
  drops the insert, reorder / move), a widget test (`mix_patcher_insert_test` — the
  picker offers a patch, picking creates + places the wrapper, a wrapped patch drops
  off the offer), and an end-to-end `mix_patcher_insert` integration test (pick a
  patcher insert in the real app → both-direction delete-impact → save → reload
  restores the insert and its `fx → patch` reference).
- **Patcher: rebuild the editor canvas from a reloaded dump** (issue #308, patcher
  epic follow-up to #224) — closes the v1 gap where opening a patch **loaded from
  disk**, or **renaming** the open one, showed an empty canvas until edited: the
  reconciler had parsed the dump into the live native instance, but the editor's
  Dart-side mirror started empty. The `PatcherGateway` gains an **object-enumeration**
  seam — `enumerate(instanceId)` returns a `PatcherGraphSnapshot` (every object's
  handle id · type · args · stored position · port topology, plus every connection
  in native handle-id terms). The capability was already in the `dart-yse` wrapper
  (`PHandle.type` / `.params`, `Patcher.objects` / `getHandleAt`, and the
  `connectionCount` / `connectionTargetId` / `connectionTargetInlet` introspection),
  so `RealPatcherGateway` builds it FFI-side with no new `dart-yse` call. A new
  `PatcherController.rebuildFromInstance()` reconstructs the `PatchGraph` +
  `_nativeByNode` / `_argsByNode` from that snapshot — cables wired straight into
  the mirror (the native connections already exist, so no `connect` is re-issued),
  node voice defaulting to 1 (not carried in the dump). `PatchLibraryController.open`
  calls it when it first binds an editor to a reconciler instance, so opening a
  loaded patch — or the rename path (flush → move → re-open) —
  shows the graph at once; the surface's demo-seed stays `initState`-only, so a
  reopened non-first patch is never re-seeded over its loaded graph. The
  `FakePatcherGateway`'s `dumpJson` / `parseJson` were upgraded to a **structured,
  re-parseable** round-trip (was a bare `{objects:N,cables:M}` summary) so the fake
  faithfully models a reload; `enumerate` reads the live instance the same way the
  real one does. Covered by gateway unit tests (`enumerate` objects / connections /
  scoping / empty; dump→parse→enumerate round-trip), `PatcherController` rebuild
  tests (nodes · ports · args · positions · cables · idempotency · no re-issued
  connects · id-map wiring), `PatchLibraryController` tests (open a loaded dump
  rebuilds the canvas; rename keeps it), and an end-to-end
  `patcher_reload_canvas` integration test (duplicate the seeded patch → the copy
  opens with its three-node graph rebuilt, not a blank canvas).
- **The `phi` live-coding library core** (issue #230, live-coding epic, design
  `docs/design/live-coding.md` §3–§4) — the friendly object layer the Code
  surface will run, shipped as **plain Python source** in the repo under
  `python/phi/` (review decision 4; not Dart, not under `lib/`). Dot-access
  namespaces (`voice` · `clip` · `mix` · `fx` · `patch` · `domain` · `var` ·
  `state`) are `__getattr__` proxies over a name table; group proxies nest
  (`clip.drums.intro_fill`), iterate, and carry group verbs, and `dir()`
  reflects the table for completion parity. A proxy references a mutable table
  **entry**, never an address string, so a bound proxy (`pad = voice.bells`)
  **follows a rename** when `_sync` mutates the entry in place ("resolve once,
  bind the object"). The host-facing `_sync` protocol is full-table replace plus
  incremental create / rename / regroup / delete (issue #231 will drive it from
  the `RegistryMirror`). The verb skeleton is verb-first —
  `play`/`stop`/`pause`/`loop` (clips, groups), `note`/`off` (voices),
  `set`/`fade` (mix, fx, patcher slots), `fire` (state), `every`/`after` (sugar
  over `yse.schedule`) — each emitting on one of the two planes (design §4),
  invisible at the call site: **engine-direct** for mix/patch
  (`channel.<addr>.volume` / `patcher.<addr>.<slot>`) and **host-mediated**
  `phi.ctl.*` for everything structural (clip/voice/state/var/domain/fx), which
  the bus tap (#229) and control plane (#233) will dispatch. The module
  `install`s its namespaces into a script's global scope and registers under
  `sys.modules['phi']` so `import phi` works; the actual boot exec over
  `LiveCoding.run` lands with the real evaluator (#232). No Dart `lib/` code and
  no user-visible surface yet. Covered by a pure-Python `unittest` suite under
  `python/tests/` (a fake `yse` bus records every publish, so each test submits
  verbs and asserts the exact emitted address/value) — table sync,
  rename-following bound proxies, group iteration, every verb shape, and the
  bootstrap — driven inside `flutter test` by a Dart harness
  (`test/engine/python/phi_library_test.dart`) that runs the suite through the
  system Python (skipped only if no interpreter is on PATH; CI's Ubuntu runner
  always has `python3`).
- **`RegistryMirror` becomes real** (issue #231, live-coding epic, design
  `docs/design/live-coding.md` §3) — the no-op seam #125 shipped gains a live
  implementation. `lib/engine/bridge/real_registry_mirror.dart` turns each
  registry lifecycle change into a `phi._sync_*(...)` script and pushes it
  through the shared `CodeEvaluator`: `onCreate`/`onDelete`/`onRename`/`onRegroup`
  map 1:1 onto the library's incremental sync functions (#230), and a new
  `RegistryMirror.syncAll(addresses)` pushes a full `phi._sync_replace([...])`.
  Pushes are submitted synchronously in event order onto the same evaluator queue
  the Code surface runs user blocks on, so a script run right after a rename sees
  the renamed table. Every kind is forwarded verbatim; the `phi` library now
  ignores kinds it does not model (`synth.`, …) in its incremental ops too — the
  same tolerance `_sync_replace` already applied — so the mirror needs no per-kind
  knowledge. `RegistryMirrorBinder` gains `resync()` (a pre-order snapshot of every
  node across kinds → `syncAll`), and `PhiEngine` drives it at the **boot** full
  sync (end of `start`, and again after a `stop → start` re-inits the `System`,
  blanking the embedded Python — the **re-init re-sync**) and on every
  `bindProject` swap. Production still wires the `NoOpRegistryMirror`; hanging the
  real mirror on the shell's live evaluator lands with the real evaluator (#232).
  Covered by unit tests (the real mirror's emitted script for each op + ordering +
  a swallowed rejected push; the binder's `resync` traversal), engine wiring tests
  (boot / re-init / project-swap full syncs, and the real mirror over a fake
  evaluator emitting the actual `_sync_*` scripts end-to-end), and a Python module
  (`python/tests/test_mirror_scripts.py`, run by the same Dart harness) that
  `exec`s the literal mirror-emitted strings — bound-proxy rename-following, the
  blank-interpreter `_sync_replace` re-sync, and unmodelled-kind tolerance.
- **The `phi.ctl` control plane** (issue #233, live-coding epic, design
  `docs/design/live-coding.md` §4) — the host-side counterpart to the mirror:
  where `RealRegistryMirror` pushes host→interpreter, `ControlPlaneDispatcher`
  (`lib/engine/bridge/control_plane_dispatcher.dart`) routes interpreter→host.
  It subscribes to the `BusTap` (#229) `phi.ctl` prefix, decodes each tapped
  `(address, value)` frame, and dispatches to the owning controller: clip
  play/stop/pause/loop + group verbs + namespace-wide stop-all, voice note/off
  (the immediate audition path), `var.x = v` assignment, `state[.<machine>].fire`,
  `domain.<d>.tempo`, and (since #316) host-mediated `fx.<addr>.<param>` param
  sets. Each controller is reached through a small **port** interface
  (`ClipControlPort` · `VoiceControlPort` · `VariableControlPort` ·
  `StateControlPort` · `TempoControlPort` · `FxControlPort`), so the dispatcher is
  testable standalone against fakes. Malformed frames, unknown namespaces, unknown
  verbs, and wrong-typed values **degrade gracefully** — a `ControlPlaneNotice`
  (logged via `debugPrint` by default), never a throw, guarded so a bad frame
  never tears down the subscription. Covered by `control_plane_dispatcher_test.dart`
  — every verb's dispatch to a fake controller, the graceful-degradation paths, and
  an end-to-end fake flow. The Python emission side is unchanged (already shipped +
  tested by #230's `test_verbs.py`).
  **Production activation** (issue #334): `PhiEngine.start` now constructs the
  dispatcher over the engine's own injected `BusTap` with the **real** ports — `state`
  via `StateMachineControlPort(stateTriggers)`, `var` via
  `RuntimeVariableControlPort` over the runtime registry, `domain tempo` via
  `DomainTempoControlPort` (the same live-override seam a fired state's tempos
  slice applies through, `_applyDomainTempo` — sessions re-pace, a bound metronome
  click re-paces), `clip` via `SessionClipControlPort` over the session manager
  (play/stop/pause/loop/stop-all, with the **open-from-registry** step for a clip
  with no open session yet), and `voice` via `AuditionVoiceControlPort` over the
  racks audition path (tracking held notes so a bare `off()` releases them all).
  The adapters live in `lib/engine/state/`, tolerate an absent MIDI subsystem, and
  no-op gracefully on unknown targets. The `fx` leg (issue #348) goes through
  `LiveFxControlPort` → `PhiEngine._applyLiveFxParam` →
  `RackMaterialiser.setLiveFxParam`, which writes the param onto the live
  `MaterialisedFx` handle via `MaterialisedFx.setLiveParam` — the same click-free
  setter a definition edit uses, but **unjournaled** and leaving the handle's
  authored `definition` untouched, so an unrelated re-sync keeps the live value
  while a journaled edit of the effect re-applies over it (performance, not
  authorship, like `applyLiveBusLevel`). **Live in production since #480**: the
  engine's tap defaults to the gateway's session-bound `YseGateway.busTap` —
  `RealBusTap` (`lib/engine/bridge/real_bus_tap.dart`) over dart-yse 0.2.0's
  `Bus.tap`, whose native callback is a `NativeCallable.isolateLocal` fired on the
  control (main) isolate, inline for a control-thread publish or during
  `System.update()` otherwise — never the audio thread, nothing polled. The adapter
  attaches the native tap only on listen and only inside a session (the #421
  session flag), filters the byte-wise native prefix down to `BusTap`'s
  segment-aware one, drops valueless bangs, and lets `System.close()` end the
  stream; the dispatcher is rebuilt on every `start` and after an audio-session
  restart (#448), so it re-taps each new session. `FakeYseGateway.busTap` is a
  session-bound `FakeBusTap` with the same lifecycle; an injected `FakeBusTap` /
  `NoOpBusTap` still overrides it for tests. Covered by
  `test/engine/bridge/real_bus_tap_engine_test.dart` (real engine, offline session:
  every value type, segment filtering, cancel, the closed-engine gate, re-tap after
  close/init) and `integration_test/control_plane_real_bus_tap_test.dart` (a
  `RealYseGateway` engine with no injected tap: `Bus.publish` on `phi.ctl.*` moves
  the live state, a runtime variable and a live fx param, again after stop →
  start). The dispatcher is
  torn down first on `stop`, cancelling its subscription before the controllers it
  routes to. Covered by unit tests for each adapter (`lib/engine/state/*_control_port`)
  and an end-to-end `control_plane_activation_test.dart` that drives a fake tap
  through the *engine-constructed* dispatcher — no test scaffolding — to each real
  port (state fire, var move, domain override, clip play, voice note/off);
  `control_plane_fx_dispatch_test.dart` does the same for an fx param set onto a
  live insert placed on a bus.
- **The diagnostics log domain** (issue #268, epic #267, design
  `docs/design/diagnostics.md` §2, §6) — the pure-Dart foundation for the unified
  log, seams + fakes, no UI yet (the panel is #270, source wiring #269). A
  `LogEntry` (`lib/domain/log/`) tags each line with its `LogSource`
  (engine / python / app) + `LogLevel` (debug → error) + injected time + text,
  and `format()`s to one plain readable file line. A `LogStore` (ChangeNotifier)
  is the ~2000-entry ring buffer the panel will watch, dropping the oldest when
  full. `SessionLog` mirrors the store to `%APPDATA%/phi/logs/phi-<timestamp>.log`
  (Linux: `$XDG_STATE_HOME/phi/logs/`, default `~/.local/state/phi/logs/`)
  over a `LogFileStore` seam (`RealLogFileStore` on `dart:io`, faked in tests):
  `boot` opens the session file, prunes to the newest 20 sessions, and turns the
  **clean-shutdown marker** into crash detection — a marker *present* at boot means
  the last session exited cleanly (it is consumed), *absent* means it crashed, so
  `boot` returns a `CrashReport` pointing at the previous session's log (design §6);
  `close` writes the marker at orderly shutdown. Time comes from a new `Clock`
  seam (`lib/core/`, `SystemClock` in production) — no `DateTime.now()` in the
  domain. Covered by unit tests (entry format/equality, ring-buffer eviction +
  notification, marker lifecycle + crash detection + retention against a fake
  filesystem) and a real-filesystem round-trip test of the `dart:io` store and a
  full boot/append/close cycle.
- **Log sources + the notice channel** (issue #269, epic #267, design
  `docs/design/diagnostics.md` §2, §3, §8 decision 3) — wires the three sources
  into the #268 store and adds the shared "surfaced notice" home. A pure-Dart
  `LogRecorder` (`lib/domain/log/`) is the single write path: it stamps each entry
  off the injected `Clock`, appends to the `LogStore`, and — once booted — mirrors
  it to the `SessionLog` file (fire-and-forget; entries predating boot stay in the
  ring buffer only). Sources: the **engine** stream rides a new bridge seam
  (`EngineLogSource` — `RealEngineLogSource` forwards yse's `Log.messages`,
  subscribing replaces yse's own file sink; `NoOpEngineLogSource` for a bare
  engine), exposed as `PhiEngine.engineLogMessages`. A message logged
  while nobody listens still goes to that file, relative to the working
  directory, so the app's composition root
  first runs `EngineLogFile.production().pin()` (bridge, #594): `Log.logfile`
  becomes `yse-engine.log` in the per-user logs folder (created only when such
  a message comes, since yse 0.4.0); the **Python** interpreter's
  tracebacks are read off the Code evaluator's `EvalStderr` frames (the same stream
  the Code strip renders — two consumers). A shell `LogCoordinator`
  (`lib/shell/diagnostics/`) subscribes both into the recorder, classifying
  level-less engine lines via a pure `engineLogLevel` heuristic. The **notice
  channel** is `NoticeCenter.notice(message, {level})` — one call shows a transient
  toast (`ToastController` + `PhiToastOverlay`/`PhiToast`, bottom-centre,
  non-interactive) *and* writes an app-sourced log entry, the single home for every
  design's "surfaced notice". The **retrofit sweep** points the shipped ad-hoc
  notice sites at it: the `Workstation` listens to the engine's `lastAudioNotice`
  (device fallback — `noAudioDevice` at error, else warning) / `lastStateNotice` /
  `lastPatchNotice` degradation notifiers and surfaces each through the channel
  — all three are `NoticeNotifier`s, which notify on every notice, also one equal
  to the last (issues #720, #726) —
  (a grep-assert test keeps `lib/` free of direct `SnackBar` / `ScaffoldMessenger`
  sites). The production entry point (`PhiApp`) boots a `SessionLog` over
  `RealLogFileStore` so entries land on disk, closing it with the clean-shutdown
  marker on exit (crash *surfacing* of that file is #272). Covered by unit tests
  (recorder stamping + source/level + guarded file mirror, level heuristic, log
  coordinator, toast controller, notice-center toast+log pairing), a
  `PhiToastOverlay` widget test (render, auto-dismiss, click-through), the sweep
  grep-assert, and an end-to-end `notice_channel` integration test (a device
  fallback toasts *and* logs through the real app; a Python traceback lands at
  error level).
- **The log panel drawer** (issue #270, epic #267, design
  `docs/design/diagnostics.md` §4, §5) — the bottom-drawer log built on the #268
  store, above the status bar. A pure-Dart `LogFilter` (`lib/domain/log/`) is the
  combinable query — a minimum level (this level and above), an included-source
  set, and a case-insensitive text search, all AND-ed in one `apply` pass — and
  `LogTranscript.of` renders a run of entries to paste-ready text (the session-file
  line shape; reusable by #272's report bundle). A shell `LogPanelController`
  (`lib/shell/diagnostics/`, ChangeNotifier over the shared `LogStore`) owns the
  open state, the live filter, copy (through an injectable clipboard seam), and the
  **status-bar error badge** — the count of error entries recorded *while the drawer
  was closed* since it was last open, accrued by diffing the store's tail (a ring
  rollover can only under-count, never invent). `LogPanel` is the drawer: entries
  render newest-*last* with **auto-follow** (a `ScrollNotification`-driven follow
  flag pinned to the bottom; a user drag up pauses it and reveals a jump-to-newest
  pill; a drag back or the pill resumes), a `LogFilterBar` of level/source chips +
  a search field, a `SelectionArea`-wrapped list for drag-select copy, and header
  copy / clear-filters / close. `LogPanelToggle` sits in the `BottomStatus`: it
  toggles the drawer, lights while open, and badges the unseen-error count —
  tapping it *with* a badge opens filtered to errors and clears (design §5). A
  `view.log` command (Ctrl+J, a layout-named logical key) shares the plain-toggle
  path with the toggle and palette. Covered by unit tests (`LogFilter` predicates +
  equality, `LogTranscript`, `LogPanelController` badge accrual/clear/rebase +
  filter mutations + copy), widget tests (`LogPanel` follow/pause/jump, every
  filter combination, search, copy output, empty state, close; `LogPanelToggle`
  badge display + tap-opens-to-errors), the `shell_commands` Ctrl+J assertion, and
  an end-to-end `log_panel` integration test (toggle + Ctrl+J open, filter/search
  narrow, copy writes the visible set, the error badge opens filtered to errors and
  clears).
- **The status-bar audio-device chip** (issue #271, epic #267, design
  `docs/design/diagnostics.md` §5) — a glanceable health chip in the `BottomStatus`
  showing ok · reconnecting · lost. An `AudioDeviceHealth` enum
  (`lib/shell/diagnostics/`) plus an `AudioHealthMonitor` (same folder) derive the
  state on the engine's existing telemetry tick: a live device (`activeAudioState()`
  reads `sampleRate > 0`) is ok, a drop with a standing `noAudioDevice` notice is
  lost, and a drop otherwise (the 1 s auto-reconnect window) is reconnecting —
  reaching ok clears the tracked cause so a later drop reads as a fresh reconnect,
  not a stale loss. The monitor is built from existing engine API only
  (`telemetry` + `activeAudioState()` + `lastAudioNotice`, no engine change) and
  logs every *transition* through the notice channel (design §5): dropping to
  reconnecting/lost raises a notice (toast + log at warning/error), recovery to ok
  logs at info without a toast. `AudioDeviceChip` (`lib/shell/bottom_status/`)
  watches the monitor's `ValueListenable<AudioDeviceHealth>` — calm/muted while ok,
  amber reconnecting, red lost — and clicks through to the settings dialog's AUDIO
  section (a new `initialSection` on `SettingsDialog.show`). The `Workstation` owns
  the monitor and wires the chip + click-through; `BottomStatus` gains optional
  `audioHealth` + `onAudioSettings` params (omitted in the bare widget tests, so the
  chip is only shown when wired). Covered by `AudioHealthMonitor` unit tests
  (ok→reconnecting→lost→ok derivation + paired log entries + toast/no-toast), an
  `AudioDeviceChip` widget test (per-state look + click-through), and an end-to-end
  `audio_device_chip` integration test (the real app walks the four states via the
  fake gateway, each transition logs, and the chip clicks through to settings AUDIO).
- **The status-bar `SYS` chip** (issue #24) — per-*thread* CPU of the whole
  Phi process beside `CPU` (which stays the audio-callback budget). Threads,
  not cores: the scheduler bounces threads across cores (more so on P/E-core
  parts), so per-core figures show churn while a thread has a role. Three
  layers: `lib/platform/thread_cpu/` holds the `ThreadCpuSampler` interface
  (a `ThreadCpuSnapshot` of cumulative per-thread `ThreadCpuReading`s on the
  sampler's own monotonic clock) and the OS implementations —
  `LinuxThreadCpuSampler` reads `/proc/self/task/*/stat` (`utime + stime`,
  parsed after the last `)`, ticks via `sysconf(_SC_CLK_TCK)`) and `comm`
  through a `ProcTaskReader` seam; `WindowsThreadCpuSampler` goes through a
  `Win32ThreadApi` seam whose FFI implementation `Kernel32ThreadApi` walks
  `CreateToolhelp32Snapshot` / `Thread32First` / `Thread32Next`, reads
  `GetThreadTimes` and `GetThreadDescription` (resolved lazily, Win10 1607+);
  `HostThreadCpuSampler.create()` picks one (or `null` elsewhere). The pure
  `SystemLoadTracker` (`lib/domain/system_load/`) diffs two snapshots into
  `ThreadCpuUsage` rows (percent of *one* core, clamped; a thread born in the
  window counts in full, a reused id restarts from zero) and a `SystemLoad`
  whose `SystemLoadLevel` is the busiest thread's — ok < 60 % ≤ busy < 85 % ≤
  saturated — plus the whole-process figure over all logical cores as context.
  The shell's `SystemLoadMonitor` (`lib/shell/diagnostics/`) polls once a
  second on its own timer (not the 16 ms telemetry tick) and goes
  `unavailable` for good if the sampler throws. `SystemLoadChip` +
  `SystemLoadPopover` (`lib/shell/bottom_status/`) show the dot and, on click,
  the top eight threads opening upward. `PhiApp` wires the host sampler on the
  production path; with an injected engine it stays off unless a test injects
  one (`ScriptedThreadCpuSampler` in `test/platform/thread_cpu/test_doubles/`).
  PortAudio's callback thread is unnamed (on Linux it inherits its creator's
  `comm`, on Windows it reads `thread <id>`) until libYSE names its threads
  (yvanvds/yse-soundengine#1259). Covered by unit
  tests (stat parsing, Win32 conversion through a fake API, the tracker, the
  monitor under fake time), widget tests (chip colours, tooltip, popover), and
  the `system_load_chip` integration test (a scripted saturated thread turns
  the dot red at a 7 % process average; the host sampler measures the test's
  own threads).
- **The report bundle + crash surfacing** (issue #272, epic #267, design
  `docs/design/diagnostics.md` §6) — closes the diagnostics epic. A pure-Dart
  `DiagnosticsBundle` (`lib/domain/log/`) renders one paste-ready, **stable-ordered**
  block from already-resolved primitives — app + libYSE versions, the resolved
  `YSE_DLL_PATH`, the active device + live audio state (rate/buffer/latency/layout),
  the audio-stall counters, the open project path, and the last 200 log lines
  (reusing `LogTranscript`) — so two reports taken days apart diff cleanly; nothing
  is redacted (single-user, local machine). A shell `DiagnosticsReport`
  (`lib/shell/diagnostics/`) is the single seam that gathers those facts off the
  engine façade, the shared `LogStore`, and the open project location, and it backs
  **both** the new `Copy Diagnostics` palette command (`app.copyDiagnostics`, no
  chord) and the settings DIAGNOSTICS copy button (the section gained an optional
  `report` builder; without it, the bare read-only block is still copied). The app
  version is a plain `phiAppVersion` constant (`lib/core/app_version.dart`), kept in
  step with `pubspec.yaml` — no `package_info_plus` plugin for a local instrument.
  Crash surfacing rides on the #268 marker/`CrashReport`: `SessionLog.boot`'s verdict
  (a missing clean-shutdown marker ⇒ the previous session crashed) is now captured in
  `PhiApp` and handed to the `Workstation` as a `Future<CrashReport?>`; on first frame
  a non-null report raises a warning notice (toast + log) naming the previous session's
  log file — **alongside**, not replacing, the journal's recovery dialog. Covered by
  `DiagnosticsBundle` unit tests (complete + stable order + log tail + empty/no-device/
  no-project fallbacks), a `DiagnosticsReport` test over the real engine + log, a
  `DiagnosticsSettingsSection` widget test (the supplied bundle wins over the read-only
  rows), and an end-to-end `diagnostics_bundle` integration test (the `Copy Diagnostics`
  command writes the bundle to the clipboard; an injected crash report surfaces the
  linking notice + log entry).
- **What `DROPS` actually counts** (issue #350) — the chip used to render the
  engine's `missedCallbacks` raw, which is neither cumulative nor a tally of
  callbacks that missed a deadline: `system::update` bumps it on every control
  tick that saw **zero** audio callbacks and clears it on the next one that saw
  any, so it is a *device-stall gauge*. Phi drives that tick every 16 ms — faster
  than the callback period at buffers of ~768 frames and up — so a perfectly
  healthy device pushed it to `1` about once a second and the chip flickered.
  A pure-Dart `AudioStallTracker` (`lib/engine/state/`) now interprets it: a run
  only counts once it covers **twice the device's callback period**
  (`ceil(2 · bufferSize / sampleRate / tick)`, floored at 3 ticks so plain timer
  jitter at small buffers can't trip it), and it counts **stall events** — latched
  on the `quiet → stalled` edge — cumulatively over the session, mirroring the
  engine's own `Demo22_MissedCallbacks` harness (transitions + peak). The gateway
  getter is renamed `deviceStallTicks` with the real semantics documented,
  `EngineTelemetry` carries `audioStalls` / `deviceStallTicks` / `peakStallTicks`,
  and `PhiEngine` exposes the same three (the tracker resets on every `start`, so
  the count is session-scoped). Covered by `AudioStallTracker` unit tests
  (threshold derivation per buffer/rate/tick, isolated blips ignored, a sustained
  run counted once, recovery re-arming, device swap re-deriving), `PhiEngine`
  telemetry tests, a `BottomStatus` widget test, and an end-to-end
  `drops_indicator` integration test (the real app: an idle flicker leaves the chip
  at `0`, a genuine stall counts once and stays once).
- **Object parameters on the node body + discoverable editing** (issue #356,
  patcher epic) — an object's arguments were invisible: a drag-created engine
  object rendered an **empty** body, and the only way to see or change its params
  was knowing to double-click. Four legs. (1) A **default args body** — every
  node with no hand-authored GUI body now prints `type args` the way a Max object
  box does (`~sine 440`, `.metro 250`), read from `argsOf` on each build so it
  follows an apply and its undo/redo through the existing `markParamsChanged`
  wake-up. *(Since #379 that line is the whole node: `PatchArgsBody` became
  `PatchObjectBox`, fed by `PatcherController.objectLineOf`.)*
  (2) The **reference panel shows current values**: with a canvas node selected
  the surface passes its live argument string to `PatchReferencePanel`, which
  renders `= <value>` beside each documented `PatchParamDescriptor` (positional,
  split by the shared `splitPatchArgs` in `lib/domain/patcher/patch_args.dart`,
  also used by the dialog); the panel is bound to the graph, so selection alone
  answers "what is this set to" and keeps answering it across an edit. A param
  the node carries no argument for shows no value rather than claiming the
  documented default. (3) A **node context menu** — `edit parameters…` (gated to
  the same non-GUI/has-params rule the double-click uses; *dropped in #382 with the
  dialog it opened*) · duplicate · delete,
  styled like the state canvas's menus. The secondary button is read from the
  canvas's own raw `Listener` (a `GestureDetector` there would re-enter the arena
  issue #352 emptied): it selects the node it landed on unless that node is
  already inside a multi-selection, and never counts towards a double-click.
  (4) **Port topology follows the arguments** — an object's arity is decided by
  its creation args, so `setNodeParams` now re-`inspect`s the native object and
  `PatchNode.reshapePorts` swaps in the new ports (growing the box to seat them);
  cables left hanging off a removed port are dropped from the mirror *and* the
  native patcher, returned to `SetPatchParamsCommand`, and re-wired on undo, so
  the edit round-trips without costing a connection. Covered by controller unit
  tests (grow / shrink-with-cable-drop-and-undo / unchanged-topology no-op),
  widget tests (the args body's render + refresh + hand-authored-body precedence,
  the panel's current values, right-click selection semantics, the canvas
  redrawing port dots after a reshape, the menu duplicating/deleting), and an
  end-to-end integration test (drop `.metro` → body reads `.metro 250` → edit it
  → body *and* panel follow → Ctrl+Z/Y round-trip both) — renamed
  `patcher_edit_object_box` when #382 made the edit an in-place one.
- **GUI bodies follow the engine** (issue #357, patcher epic) — the live bodies
  only ever re-read `guiValue` *after their own push*, so a value arriving over
  a **cable** moved the native object and repainted nothing: the seeded
  `slider → ~sine` patch is exactly that shape, and driving it from a script or
  a second editor left the canvas showing stale numbers. The Dart side gets no
  change notification from yse, so the fix is a **gated poll**.
  `PatcherController.refreshGuiValues` re-reads the display value of every node
  whose registered body renders one and raises the new
  `PatchNode.markGuiValueChanged` — heard on `PatchNode.guiReadings` alone since
  issue #755 — for the ones whose value actually changed, so an
  idle patch does no repaint work however long the poll runs. A new
  `NodeDescriptor.readsGuiValue` marks the pollable set (`.slider` · `.t` ·
  `.i`/`.f` · `~sine`); it is deliberately narrower than "the body is a live
  control", whose set only overlaps — `~sine` displays a value but takes no
  gesture, `.m` is operable but displays nothing that can change from
  underneath. (`.b` joined the set in #519: its destructive `on`/`off` read is
  how a cabled bang, e.g. a `.metro` tick, flashes it; on the real engine since
  yse 0.3.0, whose single-call read (dart-yse #106) no longer eats the press. `.m`
  joined in #520: `MessageNodeBody` shows the message the engine holds, which a
  list or word message on its inlet replaces, through a `GuiValueLink`, falling
  back to its args only when that read is empty. The replacement is runtime
  state: the dump keeps the creation text, so a reload or a `setParams` puts
  it back.) (The companion `interactiveBody` flag it was contrasted with is
  gone since #378 — press ownership is the canvas's mode now.) A new
  `PatchGuiPoller` (`lib/surfaces/patcher/`) wraps the canvas and runs the ask at
  30 Hz behind three gates: the surface is the **visible tab** (the shell now
  hands `active` down to `PatcherSurface`, the milder cousin of the Scene
  renderer's park — Patcher stays mounted offstage so its canvas state survives),
  a patch is **open**, and the patch **holds a pollable node** (re-checked on
  every graph change, so the timer starts with the first live body dropped and
  stops with the last one deleted). Bodies subscribe through a shared
  `GuiValueLink` (`lib/surfaces/patcher/nodes/`) that listens to
  `PatchNode.guiReadings`, and each decides what to do while the user has
  hold of it: a slider ignores inbound values from the first `onChanged` to the
  new `PhiFader.onChangeEnd` and re-reads once on release, a focused number box
  keeps what is being typed. Covered by controller unit tests (a cable-driven
  value wakes exactly the node it landed on, an unchanged value wakes nothing,
  non-pollable and unregistered types are never read, the gate follows the
  graph), widget tests for the bodies (thumb / toggle / number box / rendered
  `~sine` all follow; a held thumb and a half-typed field are not clobbered),
  `PatchGuiPoller` gate tests (counting the asks: offstage polls nothing, the
  poll starts and stops with the tab and with the first/last live body, an
  unmounted poller leaves no timer), and an end-to-end
  `patcher_live_value_refresh` integration test (drive the seeded objects from
  the gateway → the canvas follows → park the Patcher behind Mix → it goes quiet
  → bring it back → it catches up).
- **Inline object creation** (issue #358, patcher epic) — dragging from the
  palette was the only way to make an object, which mid-performance means
  menu-diving. The Max speed path now sits beside it: **double-click empty
  canvas → an object box appears there → type the name (+ args) → Enter**. The
  double-click reuses the canvas's own raw-pointer pairing (issue #352) rather
  than putting a recogniser back into the arena that issue emptied; an
  empty-canvas pair has no node identity to match on, so it pairs by proximity
  (`kDoubleTapSlop`, measured in **viewport** pixels — the only space whose
  meaning survives a zoom) and is invalidated by anything that is not half of a
  click: a marquee, a pan, a cable drag, a cable click, a cancelled press.
  `PatchInlineObjectBox` (`lib/surfaces/patcher/create/`) completes against
  `PatcherController.objectTypes()` — the palette's own source — matching the
  type id, the id *without* its `~`/`.` prefix (so `sine` reaches `~sine`) and
  the one-line description, prefix hits ranked ahead of substring ones; arrows
  move the highlight, Tab inserts it, and Enter instantiates the typed name when
  it is already an exact id, the highlight when it isn't. Everything after the
  first token is the creation-arg string, checked by a new pure
  `PatchCreationArgs` (`lib/engine/bridge/`) against the type's documented
  `PatchParamDescriptor`s *before* anything is minted — the engine crashes on
  arguments an object never declared (`.slider`) and is silently misconfigured by
  an out-of-range one — with the untyped tail resolved from the documented
  defaults so arguments stay positional. (Since #633 a last parameter the
  engine documents as several words — `.pack`'s `elements`, `.prepend`'s
  `message` — is marked `PatchParamDescriptor.takesRest` by the bridge's
  `PatchParamRest`, which reads the documented wording (since yse 0.4.0
  `PatcherParam.variadic` says it too); it takes every
  remaining word, and `PatchCreationArgs.valuesOf` gives the reference panel the
  same split. `patch_param_rest_engine_test.dart` pins the set on the real
  catalogue.) A refusal keeps the box open with the
  reason under it, so a typo costs a keystroke rather than the gesture; Escape
  (or a press elsewhere) dismisses and leaves the canvas untouched. Keys are
  owned by the box, between its field and the canvas, so they beat both the
  canvas shortcuts (which since issue #353 bail without primary focus) and
  Flutter's text-editing and traversal defaults — and the box takes the keyboard
  **explicitly** on open, since the canvas grabs focus on the very release that
  opens it and an `autofocus` is skipped whenever its scope already has a focused
  child. Creation also became **undoable**: it was the one canvas verb still off
  the stack, which a gesture that mints objects a keystroke at a time makes
  impossible to live with. A new `CreatePatchObjectCommand`
  (`lib/engine/state/patcher_commands/`) journals it — `addObject` stays the
  direct primitive, `createObject` is the authoring gesture both the palette drop
  and the box now come through, and a redo restores the object under its **same
  logical id** so cables and lower undo commands that named it stay valid.
  Covered by `PatchCreationArgs` unit tests, controller create/undo/redo tests,
  box widget tests (completion, keys, refusals, one Enter = one object), canvas
  widget tests (which clicks pair and which never do, where the box lands, that
  it opens holding the keyboard, Escape / click-away, Ctrl+Z), and an end-to-end
  `patcher_inline_create` integration test that makes an object by keyboard
  alone, corrects a typo in place, and undoes the result.
- **`N` inserts an object** (issue #468) — a plain `N` on the focused canvas in
  edit mode opens the same inline object box as a double-click on empty canvas,
  placed under the mouse (`_hoverLocal`, now cleared when the pointer leaves the
  viewport) or at the viewport centre. Matched logically like `Ctrl+Z/C/V`,
  declined with Alt/Meta, in run mode, without a catalogue, and on key repeat.
  Covered by `patcher_canvas_test.dart` ("N inserts an object") and the
  `patcher_insert_object_key` integration test.
- **Patcher canvas interaction polish** (issue #359, patcher epic #217, design
  `docs/design/patcher.md` §6–7): the three gaps that made the canvas feel
  unlearnable next to Max, all riding the existing raw-pointer pipeline rather
  than new recognisers. (1) **Cursors and hover** — one `MouseRegion` over the
  whole viewport, fed by the *same* scene-space hit-tests the presses use, so
  what the cursor promises and what a press does cannot drift: move over
  draggable node chrome, crosshair plus a hover ring over a port (8px dots that
  previously advertised nothing), pointer over a cable, grab where one would
  detach. Committed only when the resolved target *changes*, so a pointer
  crossing empty canvas rebuilds nothing. (2) **Cables from either end** — a
  press on an inlet drags backwards and the compatible **outlets** light up;
  a press just off a port along an existing cable arms a **re-route**, detaching
  once the pointer clears the click slop (so a click near an endpoint still
  selects the cable). Every outcome is one journaled step: a new
  `RerouteCableCommand` (`lib/engine/state/patcher_commands/`) for a drop on
  another port, a plain cable delete for a drop on nothing, and nothing at all
  for a refusal or a cancel — `abortCableReroute` joins the `_resetGesture` path
  from #355 so a torn-away pointer can never make a cable vanish. (3) **Number
  scrub** — a vertical drag on a `.i`/`.f` readout carries its value (Shift
  scrubs finer, re-anchoring on the gear change so nothing jumps), read from a
  raw `Listener` so a press that never travels is still the field's click-to-edit
  from #353; the poll from #357 declines to clobber a value under the pointer,
  and the field gives up drag-to-select-text (which reports
  `SelectionChangedCause.drag` and would ask for the keyboard back on every
  scrub). Covered by canvas widget tests (cursor per zone via the mouse tracker,
  hover ring appearing and leaving, backwards connect + reject, re-route with a
  single undo, drop-on-nothing delete, click-near-end still selects, port dot
  still starts a new cable, cancelled re-route restores), number-body widget
  tests (coarse/fine/int steps, click still takes the caret, scrub leaves edit
  mode, a value arriving mid-scrub is declined), and an end-to-end
  `patcher_canvas_polish` integration test through the real app. Deferred to
  focused follow-ups: keyboard nudge, space-hold panning, and grid snap on drop.
- **Patcher keyboard nudge + optional grid snap on drop** (issue #368, split out
  of #359, patcher epic #217, design `docs/design/patcher.md` §6): the two
  grid-discipline conveniences left over, sharing one piece of machinery — the
  body drag's own capture / preview / commit cycle. **Nudge:** arrow keys move
  the selection one `PatchCanvasConstants.gridCell`, `Shift+arrow` one
  `gridMajor`, riding the canvas's existing `Focus.onKeyEvent` (so the guard
  from #353 keeps it quiet while a `.i`/`.f` box or the inline create box holds
  the keyboard) and read as **logical** arrows, which mean the same thing on a
  non-QWERTY layout. A held arrow arrives as a burst of `KeyRepeatEvent`s: each
  one previews live, but the *release* journals — one `MovePatchNodesCommand`
  per burst, not per repeat, which is what keeps `Ctrl+Z` usable. The burst is
  also closed by a pointer press (which would otherwise overwrite the origins it
  is measured from) and by losing focus, and its flag joins the `_resetGesture`
  path from #355. **Snap:** `PatcherController.endNodeDrag({snapToGrid})`
  quantises the *drop* — the anchor node onto the 16px lattice and the rest of
  the selection by that same offset, so a group keeps its arrangement; the
  snapped position is what is journaled and what reaches the gateway, so undo /
  redo replay it rather than re-snapping. Off by default, toggled from a new
  `PatchPlacementBar` control, with the flag held by the surface (a view
  preference, like the piano roll's snap picker — not persisted). Covered by
  controller tests (snap on a single node / a selection / a drag that snaps back
  to nothing, `beginSelectionMove` with and without a selection), canvas widget
  tests (single press, held burst = one undo step, Shift step, whole selection,
  silent while a number field is focused, silent with nothing selected, press
  mid-burst commits, snap on drop and on nudge), a placement-bar test, and an
  end-to-end `patcher_nudge_snap` integration test through the real app.
- **Patcher view navigation — space-hold pan + `Ctrl+0` frame** (issue #369,
  split out of #359, patcher epic #217, design `docs/design/patcher.md` §6):
  the last of the canvas conveniences, both riding the existing raw-pointer
  pipeline rather than adding a `GestureDetector` (#352). **Space-hold pan:**
  holding space arms a mode in which a left-press pans instead of hitting the
  scene, joining the middle-drag at the same `_panBy`; the cursor turns
  `grab` / `grabbing` through the one viewport `MouseRegion` from #359. The
  mode is armed only by a space this canvas received while it held the keyboard
  (so the #353 guard keeps it quiet under a `.i`/`.f` box or the inline create
  box) but *disarmed* by asking `HardwareKeyboard` whether the key is still
  down — because `WorkstationPane` grabs the keyboard on every pointer-down, so
  the release of a space held through a drag never arrives as a key event at
  all. That read is what stops a pan outliving its key, mid-drag or after. Its
  pointer half joins the `_resetGesture` path from #355. **`Ctrl+0` frames the
  patch:** fits the union of the node rects (plus padding) into the real
  viewport, never magnifying past 1:1, and reduces to the identity view on an
  empty canvas — chosen over a plain reset because the failure it rescues is
  being lost, which a reset only fixes when the patch happens to live at the
  origin. Matched on the **physical** digit-0 key as well as the logical one,
  since AZERTY's digit row is shifted. Covered by canvas widget tests (pan,
  pan over a node, plain drag still marquees, release mid-drag, release whose
  key-up went elsewhere, silent under a focused number field, cursor states,
  cancelled pan, fit at 1:1 / zoomed out / empty / silent under a number field)
  and an end-to-end `patcher_view_navigation` integration test through the real
  app. Follow-up filed: #373, the zoom clamp reading `getMaxScaleOnAxis`.
- **Patcher ports move to the horizontal edges** (issue #377, object-box epic
  #375, design `docs/design/patcher.md` §6 + §12.1) — **inlets on a node's top
  edge, outlets on its bottom one**, spread horizontally, Max-style. Not
  cosmetics: ports stacked down a vertical edge set a node's *height* from its
  port count (a two-inlet object could never be shorter than ~64px), so the
  one-line object box the epic is built on was impossible while that held. On
  the horizontal edges the count sets a **minimum width** instead, which a line
  of text absorbs. The spread is a fixed pitch from the left
  (`PatchCanvasConstants.firstPortOffset` + `portSpacing`, and the new
  `minWidthForPorts`) rather than an even distribution across the box, so a box
  that grows or shrinks while it is retyped in place (#382) does not drag its
  cables sideways with every keystroke. One helper,
  `patchPortOffsetAlongEdge` (`lib/surfaces/patcher/patcher_node_view.dart`),
  is what the frame's dots, `portPositionsFor`'s scene points and the width
  floor all read. `PatchNodeFrame` takes `inputPortXs` / `outputPortXs` and
  straddles the dots over the top and bottom edges; `PatcherController`'s
  port-driven sizing grows a box **wider** (`_sizeForPorts` / `_sizeSeating`)
  instead of taller, height falling back to `defaultNodeHeight`. The cable
  cubic's control points move to the **vertical** axis in
  `PatchCableGeometry`, `PatchCablePainter` and `PatcherGhostCable`, so a wire
  leaves an outlet downward and arrives at an inlet from above — and because
  the hit-test walks that same cubic, cable selection, endpoint detach-and-
  reroute (#359) and the hover cursor (#352/#359) all re-derive with no changes
  of their own. **No persistence migration:** ports are computed from the live
  topology the gateway reports and only node *positions* persist, so an
  existing patch loads with every connection intact. Covered by unit tests
  (`portPositionsFor` axis + width-independence + the `minWidthForPorts`
  formula, the cubic's vertical tangents, port count growing a box wider not
  taller), a `PatchNodeFrame` widget test (dots straddling the horizontal
  edges), and an end-to-end `patcher_port_edges` integration test through the
  real app (the seeded patch loads with both cables; the *rendered* dots sit on
  the composed box's top and bottom edges and a two-inlet object spreads them
  along the top; a cable is authored by dragging out of one box's underside
  into the next box's top, clicked on the painted curve, and undone).
- **Patcher edit / run mode** (issue #378, object-box epic #375, design
  `docs/design/patcher.md` §6 + §12.5) — **who owns a press on a live GUI body
  becomes a mode of the canvas instead of a property of the node type.** Dropping
  node headers takes away the one piece of neutral chrome a fader could be dragged
  by, and the old per-node arbitration (`NodeDescriptor.interactiveBody`: "a live
  body owns its own presses, drag such nodes by the header") then left a slider
  unmovable and un-marquee-able. A mode resolves it globally — and a
  live-performance surface wants the split regardless. **Edit mode:** every body is
  switched off by an `IgnorePointer` in `PatcherNodeView` (`bodyLive`), so a press
  anywhere on a node drags it, a marquee sweeps GUI nodes like any others, and
  `Delete` / `Ctrl+D` / the arrow nudges all live; the hover cursor says `move` over
  every node, GUI or not. **Run mode:** the canvas starts no gesture of its own — no
  cable, no drag, no marquee, no context menu, and the editing shortcuts (including
  undo/redo) are declined — while the bodies own every press; only navigation
  answers, because navigating is not editing, so middle/space pan, the wheel zoom
  and `Ctrl+0` all still work and the cursor promises nothing the mode cannot
  deliver. A press on *empty* canvas still takes the keyboard even in run mode, or
  `Ctrl+E` would have no way home. **`Ctrl+E` flips it**, matched on the *physical*
  `E` key as well as the logical one, the same AZERTY-proofing `Ctrl+0` uses (#369);
  the toggle also sits in `PatchPlacementBar` as a named indicator (`EDIT` / `RUN`,
  lit in `PhiColors.live` while running) since a mode that changes what every press
  does must be visible. The mode is **performance state**: a new `PatchCanvasMode`
  enum held by `_PatcherViewportState` beside the snap flag, never written to the
  payload, so a reopened project starts in edit — and entering run mode drops the
  selection, an editing state nothing in run mode can act on. `interactiveBody` is
  removed from `NodeDescriptor` with its documentation; `readsGuiValue` (the poll
  set, #357) is unaffected. Covered by canvas widget tests (edit-mode body drag +
  marquee, run-mode body press with the node pinned, run-mode marquee / ports /
  right-click all silent, run-mode `Delete`+`Ctrl+D`+arrows+undo declined, run-mode
  pan/wheel/`Ctrl+0` still answering, `Ctrl+E` by key position and by glyph, `Ctrl+E`
  unhandled with no host listening, the cursor tracking the mode), placement-bar
  tests (the toggle reports each flip and names the mode; hidden with no listener),
  surface tests (the bar's toggle reaches the canvas and drops the selection; a
  fresh surface starts in edit), and an end-to-end `patcher_edit_run_mode`
  integration test through the real app.
- **The patcher object box** (issue #379, object-box epic #375, design
  `docs/design/patcher.md` §7 + §12.2) — **an engine object is one bordered line
  of mono text, and the header is gone.** A node used to be a 22px uppercase
  title band (`OSC · SINE`, `OUT · L/R`) over a body printing roughly the same
  thing again with its arguments (`~sine 440`): two rows and ~70px of canvas for
  one line's worth of information. `PatchObjectBox`
  (`lib/design/widgets/patcher/`) replaces both — `bg1` fill, 1px `line1` border
  that goes voiced and glows while the node is armed, the #377 port dots
  straddling the top and bottom edges, and a single ellipsised line. **Which
  chrome a node gets is the descriptor's `buildBody`**: a type with a
  hand-authored GUI body is a `PatchNodeFrame` around it (headers there retire
  with #381 below, which deletes the frame), and every other engine object —
  including every unregistered one — is an object box. `NodeDescriptor.title`
  and `defaultSize` become nullable and belong to the framed kind only;
  `PatchNode.title` stays for now, because those frames still render it (it goes
  with them in #381). **The box is measured, not laid out**: a node's rectangle is
  model state the cable layer reads port centres off, so `PatchObjectBoxMetrics`
  sizes it up front from the line it will print — as wide as its text, floored by
  `minWidthForPorts` (the floor outranks the cap, or dots would hang off the
  edges), capped at `objectBoxMaxWidth` past which the line ellipsises, and one
  text line plus padding tall, whatever the port count. `PatcherController` gains
  `objectLineOf` (`type args`, the old `PatchArgsBody`'s text) and measures at
  creation, on a rebuild from a live instance, and on every `setParams` — so
  retyping `.metro 250` as `.metro 60000` re-measures rather than ellipsising the
  edit; a GUI node keeps its tuned size and still only grows wider. `~sine` and
  `~dac` lose their hand-authored bodies with this (`SineNodeBody`,
  `PatchArgsBody` deleted), so the `guiValue` poll set (#357) narrows to the
  bodies that actually display one. (The line rendered as `~sine 440` until
  #380 below dropped the prefix in favour of colour.) Covered by
  widget tests (`PatchObjectBox`: one line and no second `Text`, ellipsis, the
  neutral vs. armed border + glow, dots on the horizontal edges),
  `PatchObjectBoxMetrics` unit tests (intrinsic width, port floor, cap, floor
  beating cap, height independent of ports and of line length), node-view tests
  (unregistered type → box printing `type args`, no title rendered, created at the
  measured size, following an apply/undo/redo *and* re-measuring, a GUI body still
  framed at its tuned size), controller tests (an object box re-measuring both
  axes across a reshape and shrinking back), and an end-to-end
  `patcher_object_box` integration test through the real app with real fonts (the
  seeded `~sine`/`~dac` render as single lines with no title anywhere, sized to
  their own text and floored by their ports, and a params edit grows the box
  in place and round-trips under Ctrl+Z / Ctrl+Y).
- **Colour instead of glyphs** (issue #380, object-box epic #375, design
  `docs/design/patcher.md` §5 + §12.4) — **the `~` / `.` prefix is no longer
  drawn; the text colour says it.** DSP objects read in `PhiColors.cool` (the
  blue the cables and the overview already carry), control objects in `fg1`.
  Two new one-fact helpers keep it from being restated five times: pure-Dart
  `PatchTypeName` (`lib/domain/patcher/`, `bare` / `isDsp`) and
  `PatchTypeStyle` (`lib/design/widgets/patcher/`, `color(isDsp)`).
  The surfaces name engine type ids (node-body registrations, the seed patch)
  through `PatchObjectTypes` (`lib/domain/patcher/`, issue #483), a pure-Dart
  mirror of the `Obj.*` constants they need, so `package:yse` stays inside
  `lib/engine/bridge/`; a drift guard checks each id against `Obj.all`, and
  `test/engine/bridge/yse_import_boundary_test.dart` fails any `package:yse`
  import elsewhere under `lib/`.
  `PatcherController.objectLine` now bares the type it is handed, so the box is
  *measured* from the line it actually prints; `PatchObjectBox` takes an `isDsp`
  and colours its line with it. The palette and the inline create box's
  completion rows lose their leading DSP/control **dot** as well as the prefix
  (the dot said the same thing a third time) and stop brightening the selected
  row to `fg0` — with the glyphs gone, colour is the only thing left carrying
  the distinction, and selection is already shown by the row's fill and voiced
  border. The **canonical prefixed id is untouched** everywhere it is not
  *drawn*: the node's `type`, the `createObject` call, the payload, the palette
  search, the completion matcher, and the reference panel's heading (which
  keeps `~sine`, since that is where the exact name is looked up — it is now
  coloured like everything else instead of `fg0`). **Ambiguity rule:** four
  pairs share a bare name (`.+ ~+`, `.- ~-`, `.* ~*`, `./ ~/`), so an Enter on
  a bare name two objects answer to refuses with `pick one · .* or ~*` and
  leaves the completion list up in the two colours; an arrow moves the
  highlight and a second Enter takes it (a `_chosen` flag, cleared by the next
  keystroke, also set by Tab and by a row tap). Typing the id in full is exact
  and never asks; an unambiguous bare name resolves straight through. Covered
  by `PatchTypeName` unit tests, box + node-view widget tests (bare line, DSP
  blue vs control grey), palette tests (bare entries, one `Text` per row, the
  selected row keeping its colour), inline-box tests (bare coloured rows and
  the whole ambiguity path), controller tests (bare line, canonical node type
  and gateway call), a reference-panel test (canonical heading, coloured), and
  an end-to-end `patcher_type_colour` integration test through the real app
  (canvas, palette, reference panel and the typed pick, with no `~` rendered
  anywhere on canvas or palette).
- **GUI objects become bare controls** (issue #381, object-box epic #375, design
  `docs/design/patcher.md` §7 + §12.2) — **a GUI object is its own control and
  nothing else.** A bang was a `BUTTON` header over a 40px square captioned
  `bang` inside a 90×90 frame; a toggle a `TOGGLE` header over a pill; a slider a
  `SLIDER` header over a fader and a numeric readout. Each loses its frame,
  header, caption and body padding and becomes only itself. Five new widgets
  under `lib/design/widgets/patcher/`: `PatchGuiObject` (the counterpart of
  `PatchObjectBox` — draws *no* chrome at all beyond the #377 port dots on the
  top and bottom edges and the armed voice glow behind the control),
  `PatchBangSquare` (square + ring, voiced flash on fire), `PatchToggleSquare`
  (Max's square-with-a-cross, replacing `PhiToggle` on canvas — the pill belongs
  in panels, where a label fits beside it), `PatchNumberBox` (the **cut top-right
  corner** that says "number") and `PatchMessageBox` (the **notched right edge**
  that says "message"). With no captions left, the outline is what distinguishes
  the two boxes, so both expose a public `outlineFor(Size)` the painter draws and
  the tests assert with `Path.contains`. `PatchNodeFrame` is **deleted**, and
  with it the display title: `PatchNode.title`, `NodeDescriptor.title` and
  `PatchNodeSpec.title` all go, since nothing renders a caption any more.
  `defaultSize` shrinks to Max-like values — a `PatchCanvasConstants.guiControlMinSize`
  square (`2 * firstPortOffset`, the width below which a control would strand its
  own port dots) for the bang and toggle, and a one-line height *measured* from
  `PatchObjectBoxMetrics` for the two number boxes and the message box, so a row
  of mixed nodes sits on one baseline and the readout is guaranteed the height
  its font needs. `PatcherController._sizeFor` now runs a declared/tuned size
  through the same port-count floor an object box gets, rather than around it.
  **Presentation only:** every body keeps its engine wiring untouched —
  `sendFloat`/`sendBang`, the `guiValue` link and its 30 Hz gated poll (#357),
  the number box's scrub and focus/commit/revert (#353, #359), the fader's
  held-thumb suspension. The one behavioural consequence is that a GUI node is
  now dragged in **edit mode** (#378) from anywhere on the control, there being
  no chrome left to grab. Covered by widget tests for each new widget (port dots
  straddling the horizontal edges and the control filling the node with no
  caption; the bang's voiced flash; the toggle's mark only when on; both
  outlines' corners and notch, including the one point that tells a number box
  from a message box), node-view tests (a GUI body is a bare `PatchGuiObject`
  filling its rectangle, never an object box), surface + body tests adapted to
  the bare controls, and an end-to-end `patcher_bare_gui_controls` integration
  test through the real app with real fonts (five controls on the canvas with no
  caption between them, each filling its own shrunken node, the one-line boxes
  matching an object box's line height; in run mode each still bangs/pushes and
  still follows a value arriving from the graph; in edit mode the bang drags from
  the middle of its own square).
- **Edit an object box in place** (issue #382, object-box epic #375, design
  `docs/design/patcher.md` §7 + §12.3) — **the box is the editor.** Changing
  `~sine 440` to `~sine 300` meant double-clicking the node, reading a modal,
  editing a field and pressing *apply*; now a double-click on the box turns it
  into a text field seeded with its own line (`sine 440`, selected so typing
  replaces it) and Enter commits. **One widget, not a second one:**
  `PatchInlineObjectBox` (#358) grows an `editing` descriptor + `initialText`
  and is reused as-is, so the completion catalogue, the ranking, the arrows, Tab,
  the `PatchCreationArgs` check and the inline refusal are literally the same
  code the create path runs. Two answers change when `editing` is set. The
  **object's own name is never ambiguous** — a bare `*` over a `~*` is not the
  #380 collision asking to be settled, it is this object's name unchanged, so it
  resolves straight back to the object (moving the highlight makes it a question
  again). And **a different type was refused inline** with a reason that said
  so, retyping being issue #383 — *that single refusal was the whole seam, and
  #383 has since replaced it with the retype path (below).* Enter
  applies through the existing journaled `PatcherController.applyParams`, so the
  edit is one `setParams` under one `Ctrl+Z` and the box reprints and re-measures
  through `markParamsChanged` / `_resyncShape`; an unchanged line journals
  nothing. Escape (or a press elsewhere) leaves the object exactly as it was, and
  a refusal keeps the field open on the typo. The canvas owns the gesture: its
  raw-pointer double-click pairing (#352) now routes to `_openInlineEdit` instead
  of an `onNodeDoubleTap` callback — that parameter is **gone** — gated to nodes
  that *are* object boxes via a now-public `PatcherController.isObjectBox`, so a
  GUI control (#381) is operated rather than typed. **The params dialog retires**:
  `PatchParamsDialog`, `showPatchParamsDialog`, the surface's double-click route
  and the context menu's `edit parameters…` verb are all deleted — the reference
  panel (#356) already renders every parameter's doc, default, range and current
  value beside the box being typed into. Covered by widget tests on the box
  (opens holding its line selected; commits new args against the same type; its
  own bare name never asks; an out-of-range value refused in place; a different
  type commits that type (#383); arrowing onto the other candidate retypes to
  it; Escape commits nothing), on the canvas (Enter → `applyParams` + one
  Ctrl+Z; unchanged line journals nothing; Escape and a press elsewhere change
  nothing; a refusal keeps the box open; a GUI object opens nothing; run mode
  opens nothing) and on the surface (double-click reaches the editor, no
  `edit parameters…` in the menu), plus the end-to-end
  `patcher_edit_object_box` integration test through the real app.
- **Retype an object in place** (issue #383, object-box epic #375 — its **final
  slice**, design `docs/design/patcher.md` §7 + §12.3) — typing `saw 300` over a
  `sine 300` now *replaces the object*, the way Max does, instead of being
  refused. The engine has no verb that turns one object into another, so the
  native object is deleted and a new one minted; what makes it an **edit** rather
  than a delete-and-create is everything carried across.
  `PatcherController.retypeNodePrimitive` keeps the node's **logical
  `PatchNodeId`**, its position, its voice and its **selection** (the node is
  *replaced* in the `PatchGraph` rather than removed and re-added, so the
  selection set is never touched), and re-wires every cable whose endpoint still
  exists on the new object — asked through the very same `canConnect` the
  authoring gesture uses (index still in range on the same side, `accepts` mask /
  `isDspInput` still compatible), each carried cable **rebuilt** so it takes the
  new outlet's kind. `RetypePatchObjectCommand` (`patcher_commands/`) journals it
  as one step: `revert` retypes back — which carries the survivors home by itself
  — and re-wires only the cables the apply had to drop, so one `Ctrl+Z` restores
  the old object, its arguments *and* every lost connection. The box's #382 seam
  is **gone**: `PatchInlineObjectBox` checks the typed arguments against the
  *typed* type and commits, so an unknown name or a failing argument is still
  refused inline with the object untouched, and the canvas routes the commit
  through the single `PatcherController.applyBoxEdit` (same type → `applyParams`;
  different type → the retype command), re-points the reference panel at the new
  type via `onNodeTap`, and **says what was lost**: the transient banner is now a
  `_NoticeBanner` carrying either the cable rejection or `retyped · N cables
  dropped`, keyed `PatcherCanvas.retypeNoticeKey` for the latter. Covered by
  controller unit tests (id/position/selection survive, the native object really
  is swapped, cables carried, a carried cable takes the new outlet kind, dropped
  cables counted, one undo restores object + args + cables, an unchanged type is
  an argument edit, an unchanged line records nothing, unknown-node tolerance),
  canvas widget tests (retype keeps the cables and undoes whole; a stranding
  retype raises the banner and undo brings the cables back; the panel is
  re-pointed; an unknown name changes nothing) and the end-to-end
  `patcher_retype_object` integration test through the real app (`sine 440` →
  `saw 300` keeps both cables and the reference panel follows; retyping to a
  `.slider` drops both and names them; `Ctrl+Z` puts it all back).
- **GUI value protocol in the patcher gateway** (issue #469, prerequisite for
  the libYSE 3.x control bodies #470–#473) — every new GUI control keeps its
  state as a list of **cells**, so `PatcherGateway` (real + fake) grows
  `guiValueCount` / `guiValueAt` / `guiValueIsSettable`, `restoreGuiValue` /
  `setGuiValueAt` (both return whether they were sent: an unsettable object, an
  out-of-range cell or an unknown handle sends nothing instead of throwing), and
  `sendList` / `sendMessage` (a selector such as `inc` or `store 3`, the same
  native list call). The engine's **one read form per object per frame** rule
  is a `NodeDescriptor.guiValueRead` (`GuiValueRead.whole` | `.cells`,
  `lib/engine/state/gui_value_read.dart`): `PatcherController.refreshGuiValues`
  polls a `cells` node by count + cells only, limited to the window a large
  control repaints (`setGuiCellWindow`), and `guiValueOf` answers such a node
  from those cells rather than reading the whole state a second time. Controller
  wrappers: `guiValueCellsOf` / `guiValueCountOf` / `guiValueCellOf`,
  `guiValueIsSettableOf`, `restoreGuiValueOf`, `setGuiValueCell`,
  `setControlList`, `sendControlMessage`. No UI yet. Covered by one shared
  contract (`test/engine/bridge/gui_value_protocol_contract.dart`) run against
  both the real engine and `FakePatcherGateway` (an `.rslider` round-trips
  `setGuiValueAt` → `guiValueAt`, a list resizes a `.multislider`, `.b` refuses
  writes, ...), an engine-only selector test (`.incdec` `inc`/`dec`), and
  controller unit tests for the per-cell poll, the window and the wrappers.
- **Patch file folder** (issue #566, after yse 0.3.0 confined patch writes to
  the working directory) — `RealPatcherGateway` installs a
  `Patcher.pathResolver` on every instance it creates, so every file a patch
  reads or writes resolves into one folder: `PatcherGateway.fileFolder` (the
  open project's `<name>.phi/files/`, set by `PhiEngine.setProjectFolder`, which
  the workstation calls whenever `ProjectController.location` changes) for a
  `PatchFileScope.project` instance, or the gateway's `scratchFileFolder`
  (system temp `phi-tutorial-files`) for a `PatchFileScope.scratch` one — the
  tutorial session's. The pure name rules live in `PatchFilePath`
  (`lib/domain/patcher/`): relative only, `/` and `\` both separate, an
  absolute or `..` name is refused and the refusal logged to the engine log,
  except the full path inside the folder that a `~playlist` saved under yse
  0.3.0 asks for (#668); a write creates the folders it needs. No project
  folder (an unsaved project)
  removes the resolver: the engine's own working-directory rules apply. Since
  `System.close()` drops resolvers and the audio-session restart disposes and
  recreates every instance, the restart re-installs them through
  `createInstance`. `ProjectSerializer.filesDir` keeps `files/` out of the
  entity tree (never loaded, never pruned). Covered by `patch_file_path_test`,
  `real_patcher_gateway_files_engine_test` (real engine: write + read back,
  subfolders, refusals, scratch scope, restart), a `RealProjectStore` test and
  the `patch_file_folder` integration test (save → write → restart from another
  working directory → read back). `PatcherGateway.fileFolderOf(instance)`
  answers the folder of one instance's scope, and `PatcherController` exposes
  it as `fileFolder` and, for files from elsewhere, `fileImporter`: a
  `PatchFileImporter` (interface, `lib/domain/patcher/`; production
  `FilePatchFileImporter`, injectable through the controller's `fileImporter`
  factory for tests) that names a file already in the folder by its path from
  there and copies any other in, reusing a byte-identical copy, `stem-N.ext`
  on a clash and `_` for white space, since a message splits on it (issue
  #654).
- **Closing a patch that is still writing a file** (issue #611): a file request
  waits for the path resolver, and `Patcher.dispose()` and `System.close()`
  refuse the ones still waiting. So `PatcherGateway.disposeInstance` stops the
  sound and drops the id at once, but lets the native patcher finish its
  requests first (`Patcher.close()`, at most 5 s), in the background and
  without its bus name, so a patch reopened under that name shares none of its
  slots and named stores. With nothing in flight it is all done in the call. `closeAll()` does the
  same for every instance and returns the future to wait for; `disposeAll()`
  does not wait and logs what it lost. Two callers close the engine session:
  `PhiEngine.stop()` tears the Phi side down synchronously and closes the
  session once `closeAll()` is done, so it returns a future, which `dispose()`
  and the app's exit path await; `switchAudioDevice` waits for
  `fileRequestsInFlight` to reach 0 *before* a session restart, with the engine
  running on as it was, so it returns one too. A project switch moves
  `fileFolder` before it closes the old patches, so an instance with requests
  in flight follows the folder one event-loop turn later, and only if it is
  still open. Covered by `real_patcher_gateway_close_engine_test` (real engine)
  and the `patch_close_writes_file` integration test (New and app exit).
- **Opening a patch right after a sounding one closed** (issue #675): the
  engine shares a `.coll`, `.dict`, `.array` or `.value` between the patches of
  one name, and a `~buffer` between all patches. It keeps a patch that was
  sounding until the audio thread has let go of it, and a new patch that joins
  what is still there takes over its contents. So `RealPatcherGateway` keeps
  such a patcher in `_closing` until `isMounted` is false, and
  `createInstance` first waits for that, blocking for about three audio
  callbacks (bounded for a stalled device). With no audio thread (an offline
  session, no device) there is nothing to wait for; the closed patch gives up
  its bus name instead, as does one that still has files to finish. That frees
  the stores shared by patch name, not the `~buffer`s (issue #677). Covered by
  `real_patcher_gateway_reopen_engine_test`, where `BackgroundRenderer` renders
  from its own isolate like a live device, and the `patch_switch_own_contents`
  integration test.
- **A renamed or moved patch plays on** (issue #731): it keeps its native patcher.
  `PatchLibraryController._move` makes the registry move inside
  `PatchReconciler.following`, so the reconciler re-keys the moved patches and
  calls `PatcherGateway.renameInstance` instead of closing and opening them; a
  patch used as an effect on a track stays the same insert. The engine gives a
  renamed patcher empty named stores, so `RealPatcherGateway` first opens the
  saved `.coll`, `.dict` and `.array` contents under the new name in a silent
  second patcher, which the renamed one joins. The editors of the moved patches
  are re-keyed with them (issue #738), so the undo history, the selection, the
  zoom and any subpatch windows stay; the windows' titles follow
  (`SubpatchWindows.renameRoots`). A move made outside `following` closes and
  opens, stopped. Covered by `real_patcher_gateway_rename_engine_test`,
  `patch_library_rename_undo_engine_test`,
  `engine_track_patches_audio_engine_test` and the `patch_rename_plays_on` and
  `native_windows/patcher_abstraction_window` integration tests.
- **Synth assets from the project folder** (issue #576) — a synth
  definition's project-relative asset refs (`assets/rhodes.syx`,
  `assets/piano.sfz`, a sample recipe's file) resolve against
  `SynthGateway.projectFolder`, which `PhiEngine.setProjectFolder` sets
  alongside the patcher's `fileFolder` from the same `location` listener.
  `RealSynthGateway` joins a relative ref onto it (absolute refs, and every ref
  of an unsaved project, pass through), read at materialisation time — the
  controller moves `location` before it hands the engine an opened registry, so
  the opened project's voices load from it. Before, the refs reached
  `Dx7Bank.load` / `SfzInstrument.load` bare and resolved against the process's
  working directory. Covered by `real_synth_gateway_assets_engine_test` (real
  engine from another working directory: SFZ, sample recipe, a silent DX7
  bank; the unsaved-project fallback), an `engine_racks_test` case and the
  `synth_asset_folder` integration test (save a sampler voice → restart from
  another working directory → its instrument loads).
- **Single-value control bodies** (issue #470, on the #469 protocol) — six
  libYSE 3.0 GUI objects stop rendering as object boxes and become their
  controls, operable in run mode and followed through the GUI poll: `.dial`
  (`PatchDialKnob`; a vertical drag `sendFloat`s the 0–1 position, the readout
  is the value it sends, mapped by the pure-Dart `DialMapping` mirror of the
  engine's `MapRange` because no read reports it), `.incdec`
  (`PatchIncdecStepper`; top half `inc`, bottom half `dec` via
  `sendControlMessage`), `.led` / `.textbutton` (one `LabelSwitchNodeBody`
  with `.led` / `.textButton` constructors over `PatchLedLamp` /
  `PatchTextButton`; `LabelSwitchArgs` reads `[momentary] label…`; latching
  clicks `sendInt` 1/0, momentary presses `sendInt` 1 while held), `.textedit`
  (`PatchTextEditBox`; the number box's focus rules, Enter commits through
  `restoreGuiValueOf`) and `.l` (`PatchListBox`; shows its live stored list, a
  tap bangs it; since #533 its width is the stored `PatchGuiProperty.width`
  via `sizeForGui`, set by the same right-edge drag as a note —
  `PatcherController.isWidthResizable` / `beginWidthResize` — and a cut-off
  list shows whole in a tooltip). **The pattern for every later control body (#471–#473):** a
  `PatchObjectTypes` id plus its drift-guard line, a visual-only `Patch…`
  widget in `lib/design/widgets/patcher/`, a `…NodeBody` in
  `lib/surfaces/patcher/nodes/` that writes through the controller and follows
  the engine with a `GuiValueLink`, and one `register(...)` block in
  `patcher_node_types.dart`. `FakePatcherGateway` now models `.incdec`
  `inc`/`dec`, a `.dial`'s clamp, a latching `.led`'s bang flip and a
  `.textedit`'s initial text, all pinned to the engine by the shared contract.
  Covered by domain unit tests, widget tests per body
  (`test/surfaces/patcher/nodes/single_value_control_bodies_test.dart`) and the
  `patcher_node_gui` integration test (all six render in the real app; a
  `.dial` and a `.led` operate in run mode, stay inert in edit mode, and follow
  values driven from the graph).
- **Selection control bodies** (issue #471) — `.umenu`, `.radiogroup` and
  `.tab`, one engine object (`gItemListBase`) drawn three ways, so one
  `ItemListNodeBody` (`.menu` / `.radioGroup` / `.tabs` constructors, an
  `ItemListFace`) over `PatchMenuBox` (a dense `PhiSelect`, which gained
  `dense`, `isSelected`, `keepOpenOnSelect` and `displayLabel` for it),
  `PatchRadioGroup` and `PatchTabStrip`. `ItemListArgs` (domain) mirrors the
  engine's `ShapeItems` — `[multi] items…` or a single count — and reads the
  GUI value (the index, or one flag per item with `multi`). A pick `sendInt`s
  the item number (selects it, or toggles it with `multi`) and re-reads the
  engine's answer. **`NodeDescriptor.sizeForArgs`** lets a GUI control's box
  follow its creation arguments: the controller sizes from it at creation and
  re-measures from it on every `setParams` (a radio group is a row per item, a
  tab strip a tab per item, a menu as wide as its longest name; since #567
  a `.m` message box too: 96 px, or as wide as its text needs, capped where
  an object box is, so a multi-word message reads in full).
  `FakePatcherGateway` models the item list (touch/toggle, names, `set`, whole
  state, rebuild on `setParams`, and the three outlets delivered down cables),
  pinned to the engine by the shared contract. Covered by `ItemListArgs` unit
  tests, `item_list_node_bodies_test.dart`, a `PhiSelect` test, and a
  `patcher_node_gui` integration case (all three render; picks in run mode, a
  `.umenu` pick reaches a connected `.i` through outlet 0; inert in edit mode;
  a cable-driven selection and a retype both show).
- **Multi-value slider bodies** (issue #472) — `.rslider`
  (`RangeSliderNodeBody` over `PatchRangeBar`, an upright range bar),
  `.xyslider` (`XySliderNodeBody` over `PatchXyPad`, a pad with a crosshair
  puck) and `.multislider` (`MultisliderNodeBody` over `PatchSliderBank`, a
  bank of upright bars). All three are polled **per cell**
  (`GuiValueRead.cells`) and read through the controller's cell cache; their
  cells are real values inside the object's bound parameters, which
  `SliderRange` (domain) maps to and from 0–1 positions. The drag maths are
  pure Dart: `RangeSliderGesture` (grab an end, or the middle to slide the
  range) and `MultisliderStroke` (a swipe writes every crossed cell along the
  line). The range and the pad send both values as one list
  (`setControlList`); the bank writes each cell with `set <i> <v>`
  (`setGuiValueCell`), and its bar count follows the live cell count, so a
  list of another length re-lays it. `MultisliderArgs` reads `size minimum
  maximum`; a `.multislider`'s box follows `size` through `sizeForArgs`.
  `FakePatcherGateway` models bounding, `.rslider`'s sorted ends, the cold
  inlet 1, the bank's hidden tail, `fetch`, and every outlet delivered down
  cables, pinned to the engine by the shared contract. Covered by domain unit
  tests, `multi_value_slider_bodies_test.dart`, and a `patcher_node_gui`
  integration case (a `.multislider` drawn in run mode sends its bank down
  outlet 0 into a `.l`; inert in edit mode; a cable-driven resize re-lays it).
- **Keyboard and staff bodies** (issue #473) — `.kslider`
  (`KsliderNodeBody` over `PatchKeyboard`, a horizontal piano keyboard) and
  `.nslider` (`NsliderNodeBody` over `PatchStaff`, a grand staff with one note
  head, its accidental, ledger lines and an ottava mark past the window). Both
  are polled **per cell**: the keyboard's 128 velocity cells only across the
  keys it shows (`setGuiCellWindow`), the staff's pitch and accidental. The
  keyboard's visible range and an optional fixed press velocity are decoration
  (`PatchGuiProperty.keyLow` / `keyHigh` / `keyVelocity`), not engine state. A
  press sends `set <pitch> <velocity>` (louder lower down the key), a slide
  releases and replays (`KeyboardGesture`), a lift sends velocity 0; held keys
  light from the cells, so cable-driven notes show. Dragging the staff sends
  the pitch as an int inside `minimum maximum` (`StaffDrag`, `NsliderArgs`).
  Geometry is pure Dart: `KeyboardLayout`, `StaffNote`, and
  `domain/midi/midi_pitch.dart` (`MidiPitch`: black keys, diatonic staff step).
  `FakePatcherGateway` models both objects (stored velocity, `set`, `clear`,
  the 128-number restore, spelling, bounds, velocity-before-pitch and
  accidental-before-pitch sends), pinned to the engine by the shared contract.
  Covered by domain unit tests, `keyboard_staff_bodies_test.dart`, and a
  `patcher_node_gui` integration case (a key pressed in run mode sends pitch
  and velocity into two `.i`; inert in edit mode; a staff drag reaches a `.i`;
  cable-driven notes show on both).
- **Grid body** (issue #474) — `.matrixctrl` (`MatrixctrlNodeBody` over
  `PatchMatrixGrid`, columns by rows of cells filled to their level). Sized
  from its `columns rows` args (`sizeForArgs`, 14 px a cell, capped at 384 px)
  and polled **per cell** — up to 65 536 of them, never as one string. The
  flat index is column-major, `column * rows + row` (`MatrixctrlArgs`). A click
  toggles a cell between minimum and maximum, a drag paints that value across
  the cells it crosses, and with a maximum above 1 a vertical drag steps one
  cell in whole units (`MatrixGesture`, pure Dart). Each write is
  `set <index> <value>`, answered by `<column> <row> <value>` on outlet 0.
  `FakePatcherGateway` models the object (bounds, triples, `set`, whole-grid
  lists, `clear`, bang, `getrow` / `getcolumn` on outlet 1), pinned to the
  engine by the shared contract. Covered by domain unit tests,
  `matrixctrl_node_body_test.dart`, and a `patcher_node_gui` integration case
  (a cell clicked in run mode reaches a `.l` as `2 1 1`; inert in edit mode; a
  painted row; a cable-driven change repaints).
- **Breakpoint editor** (issue #475) — `.function` (`FunctionNodeBody` over
  `PatchFunctionGraph`, the points joined by their curved segments). 200 by 100
  at creation, polled **per cell**, one `<x> <y> <curve>` cell per point in x
  order. The y axis is the `points minimum maximum` args' range
  (`FunctionArgs`), the x axis the domain the points span (0 to the last x,
  1000 while none lies past 0), and values snap to a power-of-ten step no finer
  than a pixel (`FunctionView`). In run mode a press on empty space adds a
  point (`<x> <y>`) and drags it on, a drag moves a point between its
  neighbours (`set <i> <x> <y>`, curve kept), an Alt-drag bends a segment
  (`setcurve <i> <c>`), and a double-click or Delete removes the taken point
  (`clear <i>`) — `FunctionGesture`, pure Dart. Edits are silent and not
  journaled (run-mode performance values); the object saves its points under
  its dump's `state`. `FakePatcherGateway` models the store (sorted, bounded,
  capacity, `set` / `setcurve` / `nth` / `clear` / `dump`, the x query on
  outlet 0, the ramp on outlet 1, `state` in the dump), pinned to the engine by
  the shared contract. Covered by domain unit tests,
  `function_node_body_test.dart`, and a `patcher_node_gui` integration case (a
  three-point envelope drawn, moved, bent and edited in run mode bangs
  `0 0 0.5 250 1 750` into a `.line`; inert in edit mode; Delete reaches the
  body through the canvas; the points survive a flush and reload).
- **Interpolation field** (issue #476) — `.nodes` (`NodesNodeBody` over
  `PatchNodesField`, numbered translucent circles in a square field, each
  filled by its weight, plus the cursor). 160 by 160 at creation, polled **per
  cell**, one `<x> <y> <radius>` cell per node; the node count follows the live
  cell count, not the `count` arg (`NodesArgs`). The field is the unit square,
  y up, fitted and snapped by `NodesView`. In run mode a press or drag sends
  the cursor (`<x> <y>`), answered by distances on outlet 1 and weights on
  outlet 0; an Alt-drag on a node moves it (`set <i> <x> <y>`, radius kept)
  and on its rim resizes it (`set <i> <x> <y> <radius>`) — `NodesGesture`,
  pure Dart. The body keeps only the cursor (no read reports it) and shades
  each node by `NodesField.weights`, the engine's sum. Writes are not
  journaled; since libYSE 3.2 the object saves its layout under `state.nodes`
  (upstream #1228), and `.preset` keeps it as control state too. `FakePatcherGateway` models the
  bank (64 slots, count bound, cursor vs. whole field vs. `set`, the send after
  every list / bang but no number, distances before weights), pinned to the
  engine by the shared contract. Covered by domain unit tests,
  `nodes_node_body_test.dart`, and a `patcher_node_gui` integration case (a
  cable-driven layout redraws; inert in edit mode; a node moved and widened
  with Alt-drags; the cursor dragged into it sends `0 1` into a `.l`).
- **Preset bank** (issue #477) — `.preset` (`PresetNodeBody` over
  `PatchPresetGrid`, one button per slot, row by row from slot 0: empty dim,
  stored ringed in the voice glow, active solid). Sized by its `slots` arg
  (`PresetArgs`, 1–1024, default 32) through `PresetGrid` — one row up to 8,
  eight wide, then square (32 is 8 × 4, 1024 is 32 × 32), 20 px slots capped at
  384. In run mode a click recalls (`recall <n>`), Shift+click stores
  (`store <n>`) and Alt+click clears (`clear <n>`) — `PresetAction`, also the
  grid's tooltip. The GUI value is polled **per cell** since libYSE 3.2
  (#565, upstream #1229): cell 0 is the **active** slot and cell `1 + n` is 1
  while slot `n` is **stored**, parsed by `PresetSlots.fromCells`, so a
  cable-driven `clear` shows at the next poll. (Before, occupancy came from the
  object's saved `state` through a whole-patch dump; `PatcherGateway.objectState`
  remains for reading what an object saves.) A recall writes the
  other controls through their own inlets and the ordinary poll repaints them.
  The engine captures every `GuiValueIsSettable` object with a non-empty value
  (not `.b`, `.l`, `.m` or another `.preset`) and saves the slots, the active
  marker and each entry by object rank; loading recalls nothing. Clicks are not
  journaled; the slots reach disk with the patch dump on save.
  `FakePatcherGateway` models the bank (capture rule, recall order and outlets,
  every spelling, out-of-range and empty slots, clears, `setParams` emptying it,
  the rank-based dump round trip), pinned to the engine by the shared contract.
  Covered by domain unit tests, `preset_node_body_test.dart`, and two
  `patcher_node_gui` integration cases (a slider stored into slot 1, moved,
  recalled back; a project opened with stored slots shows them and recalls).
- **Display-object bodies** (issue #571, on yse 0.3.0's typed readers) —
  `~meter`, `~levelmeter`, `~gridmeter`, `~number`, `~scope`,
  `~spectroscope`, `~plot` and `~waveform` stop rendering as object boxes and
  draw their displays. **A third read form**, `GuiValueRead.display`: the
  node's descriptor names one of `PatcherGateway`'s typed reads
  (`NodeDescriptor.displayRead`; `readMeter`, `readLevelMeter`,
  `readGridMeter`, `readSignalNumber`, `readScope`, `readSpectrum`, `readPlot`,
  `readWaveform`, each null for an unknown handle or another type, so the
  controller stays closed against the set). The reads answer **FFI-free value
  types** under `lib/domain/patcher/display/` (`PatchMeterReading`,
  `PatchGridMeterReading`, `PatchSignalNumberReading`, `PatchScopeTrace`,
  `PatchSpectrumFrame`, `PatchPlotFrame`/`Subplot`/`Axis`, `PatchWaveformView`,
  all `PatchDisplayState`), so design widgets draw them directly. The poll
  (`PatcherController.refreshGuiValues` → `_refreshDisplay`) keeps the last
  state per node and wakes it only when `PatchDisplayState.showsSameAs` says it
  is new — a trace / frame / change number compare for the counting objects,
  so an analyser between frames costs no repaint; `displayStateOf` answers the
  body from that read (and `guiValueOf` answers `''` without reading). The real
  `readWaveform` adds the samples of the part shown: `PatchWaveformView.columns`
  (256) min/max pairs from `SampleBuffer.findById(...).peaksMs`, re-read only
  when the buffer's version or write count (`SampleBuffer.writes`: `~record`,
  `~poke`, `~peek`, a drawn stroke, #599), channel or displayed span moved (a
  dragged selection reuses them). `PatchWaveformRescan` spaces the scans of a
  long buffer while it is being written, to about a tenth of the UI thread's
  time. The play line is converted to ms from the view's unit.
  Bodies (`lib/surfaces/patcher/nodes/`) share `DisplayStateBuilder<T>`
  (a `GuiValueLink` + `displayStateOf`, with a re-read after a write) over
  visual-only widgets on `PatchDisplayFrame` (`PatchLevelMeter`,
  `PatchGridMeter`, `PatchSignalNumberBox`, `PatchScopeScreen`,
  `PatchSpectrumGraph`, `PatchPlotGraph`, `PatchWaveformDisplay`); layout maths
  is pure Dart (`MeterScale`, `SpectrumScale`, `PatchPlotAxis.position`,
  `PatchWaveformView.positionOf` / `heightPositionOf` / `mouseY`). Run mode: a meter click
  sends `clear`, a grid cell click `mute <cell> <0|1>`, a `~number` click
  `mode 1|2` (when both are allowed: anywhere in monitor mode, on the `→` mark
  in output mode), a `~number` in output mode takes a typed or dragged float
  on inlet 0 through `NumberEntryField` — the type/Enter/Escape and drag-scrub
  readout it shares with the `.i` / `.f` `NumberNodeBody` (issue #578) — and
  a `~waveform` forwards the pointer as
  `mouse <x> <y> <state>` so the engine does the `setmode` gesture (`y` is
  the place up the view, 1 at the top to -1 at the bottom; the engine makes
  it an amplitude through `vzoom` and `voffset`, #647). Grid meter
  and plot boxes follow their inlet counts (`sizeForArgs`). The fake models
  each object in `FakeDisplayObject` (`test/engine/test_doubles/`): states
  before the first frame, `~number` set/mode/allow, grid mute/muteall/solo,
  waveform inlets and select-mode mouse, a `~plot`'s values and `define…`
  messages (at once; the engine takes them on its next block), the engine's
  pins; a test stands in for audio with `FakePatcherGateway.setDisplayState`.
  **`definefilter atodb` is the engine's conversion** (#643): libYSE publishes
  `AmpToDb` of every value, -999 (`PatchPlotSubplot.silenceDb`) for silence,
  so `PatchPlotSubplot.shown` returns the value as sent, silence as negative
  infinity, which `PatchPlotGraph` draws off the bottom of the range (it
  skips only NaN). Pinned by the shared
  `display_read_contract.dart` (real + fake; the real run renders blocks for
  the `~plot` cases), real-engine audio tests (a sine
  on a meter, scope traces, a spectrum peak, plot axes, waveform columns
  re-read on a buffer edit), controller tests
  (`patcher_controller_display_read_test.dart`), domain tests, widget tests
  (`display_node_bodies_test.dart`) and the `patcher_display_objects`
  integration test on the real engine.
- **Mixer fader** (issue #598) — `~gain` (`GainNodeBody` over
  `PatchGainFader`, an upright fader filled to a bordered thumb, with a unity
  tick beside the track): an audio object whose slider libYSE keeps and the
  host draws. A fader's throw tall (140) and two ports wide. Polled **whole**:
  the GUI value `<position> <size>` (`GainFaderState`, pure Dart, held the way
  `gainFader` holds them). The unity tick sits where the creation arguments'
  taper puts unity gain on the live size (`GainFaderArgs.unityAt`: `size -
  ln(scale) / ln(inc)`, 128 of 158 by default). In run mode a press or drag
  sends the whole position under the pointer to inlet 0 as an int
  (`setControlInt`), once per step, as Max's mouse does on `gain~`; the object
  ramps to it and sends it from its right outlet. Like `.slider` it follows
  cable-driven positions except while held and re-reads on release.
  `FakePatcherGateway` models the position and size. Covered by domain unit
  tests (`gain_fader_test.dart`), `gain_node_body_test.dart`, the
  `gain-normalize` asset test and the `patcher_dynamics_tutorials`
  integration test, which drags the fader and taps its unity tick.
- **Audio switch buttons** (issue #624) — `~ezdac` and `~ezadc`
  (`AudioSwitchNodeBody` over `PatchAudioSwitch`, a bordered button with a
  speaker or a microphone on it, lit in the voice colour while on): `~dac`
  and `~adc` whose GUI value, `on` or `off`, is the patch's one audio switch.
  Two ports wide and 40 tall; the engine's port count floors the width. Polled
  **whole**, so the button follows a `stop` or `start` sent to any `~dac`,
  `~adc`, `~ezdac` or `~ezadc` in the patch. The value is read-only: in run
  mode a click flips the button optimistically and sends the opposite as an
  int to inlet 0 (`setControlInt`: `0` while `on`, `1` while `off`).
  `FakePatcherGateway` models the switch per instance (`FakeInstance.audioOn`).
  Covered by `audio_switch_node_body_test.dart`, the `ezdac-dspstate` asset
  test and the `patcher_routing_dsp_tutorials` integration test, which clicks
  both buttons.
- **Playlist** (issue #637) — `~playlist` (`PlaylistNodeBody` over
  `PatchPlaylist`, a row per clip: a grip of dots, then the clip's file across
  the row with its name and length, its selection shaded in the voice glow
  when it plays only part of the file, and a playhead on the row that plays):
  the clip list libYSE keeps and the host draws, as Max's `playlist~`. 280 by
  five rows (`PatchPlaylist.rowHeight`); `sizeForArgs` floors the width by
  the engine's outlets (`channelcount` + 3). Polled **whole**: the GUI value
  `<serial> <clips> <playing> <paused> <where>` then `<name> <length ms>
  <start ms> <end ms>` per clip (`PlaylistState` / `PlaylistClip`, pure Dart;
  a name of several words runs on until three numbers follow, as the whole
  read cannot say otherwise — the per-cell read would, but copies the list
  per cell). In run mode a click plays the clip (`setControlInt`), a drag
  across a clip sends `selection <clip> <start> <end>` on release
  (`PlaylistSelectDrag`), and a drag on the grip `move <clip> <place>`
  (`PlaylistMoveDrag`); the dropped gesture stays drawn until the serial
  moves, or for `PlaylistNodeBody.holdFor` when the object refuses it. A list
  longer than the panel scrolls with the wheel: the body claims the notch
  through `GestureBinding.pointerSignalResolver`, which the canvas's wheel
  zoom now goes through too, so a scrolling run-mode body wins over the zoom
  (it is deeper on the hit path). Sound files dragged in from the desktop
  (issue #654) reach the body through a `desktop_drop` `DropTarget`; a file
  drop is no pointer event, so the body hit-tests the drop point itself and
  takes the files only when the hit path reaches it (run mode, nothing drawn
  over it). While files hover, `PatchPlaylist.dropAt` draws a line at the
  place they would go in; dropped, the sound files (`SoundFileName`, by
  extension) go through the controller's `fileImporter` and then out as
  `append <name> <place>` (`PlaylistAppend`: before the clip under the
  pointer, at the end below the last). No file folder (unsaved project), no
  sound file or a failed copy raise the patch's notice. Covered by domain
  tests (`playlist_state_test.dart`, `playlist_select_drag_test.dart`,
  `playlist_move_drag_test.dart`, `playlist_append_test.dart`,
  `sound_file_name_test.dart`, `file_patch_file_importer_test.dart`),
  `playlist_node_body_test.dart` (file drops through `DesktopFileDrag`, which
  drives the plugin's method channel), a canvas wheel test, the `playlist`
  asset test (the GUI value read and the body's messages on the real engine),
  a `real_patcher_gateway_files_engine_test` case (an imported file appends on
  the real engine) and the `patcher_sound_file_tutorials` integration test,
  which clicks clips, drags a selection, moves a clip by its grip and drops a
  file from outside the patch's folder.
- **Filter editors** (issue #485) — `~filtergraph` (`FilterGraphNodeBody`
  over `PatchFilterGraph`, the magnitude response of all its bands on a log
  frequency × ±24 dB plot with a numbered handle per filter band, and a
  `PatchFilterBandBar` strip: `‹ band n/N ›` and a `PhiSelect` of the ten
  `FilterBandMode`s) and `~zplane` (`ZPlaneNodeBody` over `PatchZPlane`, the
  unit circle with a ring per zero and a cross per pole, and a
  `PatchZPlaneBar` with the section count and a `stable` check). 280 by 160
  and 160 by 184 at creation. Both GUI values are read **whole** — the
  engine's consistent snapshot, a fixed count of numbers per cell — and
  parsed by pure-Dart types under `lib/domain/patcher/filter_editor/`
  (`FilterGraphState` of `FilterBand`s, `ZPlaneState` of `ZPlaneRoot`s);
  an empty read (the object busy) keeps the last state. Neither is settable,
  so every edit is the object's own message on inlet 0: a handle press
  `setfilter <i>`, each drag step `setparams <i> <f> <g> <q>` then a bang
  (the band's outlets, then the coefficients, as Max's drag sends), the strip
  `setfilter` and the mode word, a root drag `pole|zero <i> <re> <im>` (the
  engine mirrors the partner), the check `pconstrain 0|1`. Gestures are
  `FilterGraphGesture` (plain drag: frequency across, gain up for a band
  that reads one; Alt-drag or the wheel over a handle: Q) and
  `ZPlaneGesture` (snapped to a pixel's power of ten, onto the real axis
  within 4 px), laid out by `FilterGraphView` / `ZPlaneView`; the plane's
  extent grows with the farthest root and is frozen during a drag. The
  response curve is worked out Phi-side from the coefficients
  (`BiquadSection.magnitudeAt`) at `PatcherGateway.sampleRate`
  (`System.sessionSampleRate`, surfaced as `PatcherController.sampleRate`).
  Edits are not journaled; both objects save their state with the patch.
  Covered by domain tests (`test/domain/patcher/filter_editor/`),
  `filter_graph_node_body_test.dart`, `z_plane_node_body_test.dart`,
  `real_patcher_gateway_filter_editor_engine_test.dart` (the GUI values
  parsed, the body's messages, the drawn response against the engine's
  `query`, save and reload), the `filtergraph-zplane` asset test, the
  `patcher_filter_tutorials` integration test (the bell's handle and a pole
  dragged, the peak heard moving) and `patcher_filter_editors` (edit mode
  inert, strip, drags and Alt-drag on the real engine, the coefficient list
  reaching the `~zplane`, both kept through a reload).
- **Keyboard range and velocity editing** (issue #515) — a selected `.kslider`
  gets a KEYBOARD section in the reference panel (`PatchKeyboardSettings`,
  `lib/surfaces/patcher/reference/`): the range shown as `C3 – C6`
  (`MidiPitch.name`), shifted, or its low / high end moved, an octave at a
  time (`KeyboardLayout.shifted` / `movedLow` / `movedHigh`, held inside MIDI
  and to at least an octave), and a depth / fixed velocity switch with ±1 / ±10
  steps. The controller journals them (`setKeyboardRange` through the new
  multi-key `SetPatchGuiPropertiesCommand`, so a shift is one undo;
  `setKeyboardVelocity`); the default range is stored as none. Focus goes back
  to the canvas after each step. **`NodeDescriptor.sizeForGui`** sizes a GUI
  control from its decoration ahead of `sizeForArgs`, on reload and on every
  decoration change: a keyboard stays 12 px per white key. Covered by domain
  unit tests, `patcher_controller_keyboard_test.dart`, reference-panel widget
  tests, and a `patcher_node_gui` integration case (select, shift and widen,
  the box follows, undo / redo, a fixed velocity played in run mode).
- **Patcher tutorials — infrastructure** (issue #489; content is #490–#510) —
  bundled tutorial patches under **`assets/tutorials/patcher/`** (the app's
  first `flutter: assets:` entry): `index.json` maps a canonical type id
  (`.metro`, `~sine`, `.!=`) to a slug, and `<slug>.phitut.json` holds
  `{title, covers, summary, payload}` with `payload` an ordinary
  `PatchPayload` (engine dump + placement). Pure-Dart `PatchTutorial`,
  `TutorialCatalog` (`hasTutorial` / `tutorialFor`) and the `TutorialSlug`
  file-name rule (bare name, operators spelled out, `sig-` for a `~` type
  clashing with a control type) live in `lib/domain/patcher/tutorial/`;
  `PatchLibrary.fromTutorial` mints the `patch.tutorials.<slug>` copy. The
  engine reads assets through a `PatchTutorialSource` seam
  (`lib/engine/state/tutorial/`: `BundlePatchTutorialSource` in production,
  `MemoryPatchTutorialSource` in tests, injected as
  `PhiEngine(patchTutorialSource:)`); `PatchLibraryController` loads the index
  on start and opens a tutorial as a `PatchTutorialSession` — a **transient
  native patcher that is not a registry entity** (never journaled or saved),
  mounted on master while open (every tutorial, a silent one too: #528),
  whose editor `openEditor`
  answers while it is open; opening a project patch, a rebind, a session
  restart and dispose close it. UI (`lib/surfaces/patcher/tutorial/`): the
  reference panel's **Open tutorial** button (only when the type has one), a
  **Tutorials** tab in the patcher palette (`PatchTutorialBrowser`, grouped by
  category, searchable), and the read-only `PatchTutorialBar` banner
  ("Tutorial — read-only", copy to project, close) in place of the placement
  bar — the surface forces run mode, refuses `Ctrl+E`, and offers no drop
  target. Shell commands **Open Patcher Tutorial…** (summons the patcher on
  the Tutorials tab) and the dev-facing **Export Patch as Tutorial…** (writes
  the open patch in the file format via `PatchTutorialExport`). Shipped
  tutorials: `metro` (#489) and the GUI basics (#490: `b`, `t`, `slider`,
  `number-boxes` for `.i` + `.f`, `m`, `text`) and the single-value controls
  (#491: `dial`, `incdec`, `led`, `textbutton`, `textedit`, `l`) and the
  selection and slider controls (#492: `menus` for `.umenu` + `.radiogroup` +
  `.tab`, `rslider`, `xyslider`, `multislider`) and the structured controls
  (#493: `matrixctrl`, `function`, `nodes`, `preset`, `kslider`, `nslider`;
  `function` and `preset` ship their points and slots as saved object state
  in the dump) and the audio basics (#494: `sine`, `saw`, `noise`, `sig-line`,
  `adc-dac` for `~adc` + `~dac`, `signal-math` for `~+ ~- ~* ~/ ~clip`,
  `lp-hp`, `bp-vcf`) and control math (#495: `arithmetic`, `comparison`,
  `logic`, `range`, `math-functions`, `expr`, `conversions`, each shared by
  its group of types), stateful math (#496: `counter`, `accum`,
  `change-togedge`, `extremes`, `statistics`, `slide-linedrive`,
  `div-swap-pong`, `cartopol-poltocar`), time (#497: `metro`, `delay`,
  `pipe`, `line-bline`, `speedlim-qlim`, `timer-clocker`,
  `thresh-quickthresh`), domain clocks (#498: `transport`, `tempo`,
  `timepoint`, `setclock`, `when`, `translate`), control flow (#499:
  `trigger`, `bangbang`, `uzi`, `if`, `loadbang-loadmess`, `onebang`,
  `buddy-bondo`, `next-match`), routing (#500: `route-routepass`, `sel`,
  `gate-switch`, `router-matrix`, `split`, `spray-funnel-cycle`,
  `bucket-decode`), randomness (#501: `random`, `drunk`, `urn`, `prob`,
  `decide`; checked by range and distribution, and exactly only through a
  seed, `.random`'s too since libYSE 3.2),
  lists (#502: `pack-pak`, `unpack`, `iter`, `join-unjoin`,
  `append-prepend`, `zl`, `listfunnel-substitute`; lists are typed into
  multi-word message boxes, which libYSE 3.2 sends whole (3.1 kept only the
  first word, so they were built with `.prepend` or `.pack` until #567 and #575;
  a constant list is a message box too, not a button into a `.pack`, #591)) and strings (#503: `sprintf`, `regexp`,
  `tosymbol-fromsymbol`, `atoi-itoa`, `combine`, `spell`,
  `tolower-toupper`; typed text comes from `.textedit`; every list a string
  tutorial reads must fit its `.l` uncut, which a stored `w` now allows, #533)
  and I/O, messaging and values (#504: `s-r`, `forward`, `value`, `print`;
  one `.r` per name, from when libYSE 3.1 delivered an `.s` to only one `.r`
  of a name in a patch; every `.r` hears it since 3.2; the `s-r` copy is reached at
  `patcher.tutorials.s_r.<slot>`; `.print` lines reach the log panel through
  `RealEngineLogSource`), the subpatch (#536: `subpatch`, after #481: a gain
  `patcher` box whose `~inlet 0` / `.inlet 1` / `~outlet 0` / `.outlet 1` are
  its pins; contained objects carry `"container"` in the dump, and the inside
  has a note of its own for the subpatch window; a message box wired into the
  `~inlet` shows a message being dropped)
  and data stores and sequencers (#505: `coll`, `table`, `funbuff`, `bag`,
  `capture`, `textfile`, `seq`, `qlist`, `mtr`; stored contents ship in each
  object's saved `state`; a `.l` drops a bare int, so stores that send one
  number at a time are gathered with `.trigger b … <word>` + `.zl group`; file
  round trips use a relative name; this test drives a gateway with no project
  folder, so no `Patcher.pathResolver` is installed and libYSE resolves the
  name against the process working directory (on Windows too since libYSE 3.2;
  3.1 used the executable's folder, #541), which is why the tests look in
  `engineFileDir()`. In the app, project patches resolve into
  `<project>.phi/files/` and tutorials into a scratch folder, #566; `.seq`,
  `.qlist` and `.mtr` count time in audio blocks, so their rhythms are
  checked block by block)
  and dictionaries (#506: `dict`, `dict-pack-unpack`, `dict-route-compare`,
  `dict-iter-slice-strip`, `dict-join-group`, `dict-serialize`; each `.dict`'s
  contents ship in its saved `state` as `contents`, and libYSE 3.2 reloads them
  in the order they were written (3.1 sorted them); the `dict` commands are
  message boxes (`get freq`, `delete chord`, #567); a dictionary is shown with
  `.dict.serialize` into a `.l`; `.dict.deserialize` parses on a worker thread,
  so the tests render with real pauses until its reference arrives)
  and arrays (#507: `array`, `array-edit`, `array-slice-combine`,
  `array-functional`, `array-order-random`, `array-stats`,
  `array-sets-compare`, `array-convert`; each array's contents ship in the
  saved `state` of an `.array` holder, and only the object that creates a
  named array restores its contents, in stored-ID order, so the holders take
  the lowest IDs after the title note (on libYSE 3.1 a saved patch with a
  binder placed first reloaded the array empty; 3.2 loads it); an array is shown with
  `.array.tolist`/`.array.tostring` into a `.l`, or through `.prepend` when a
  result can be a single int; the seeded `.array.shuffle` is checked by
  reopening the tutorial)
  and MIDI input (#508: `midiin-midiparse`, `notein`, `ctlin`,
  `bendin-touchin`, `pgmin-rtin-sysexin`, `rpnin-nrpnin`, `midiinfo`; the
  objects listen on port 0, and the tests play them with `MidiIn.inject`
  (libYSE 3.2, yse-soundengine#1247; #570), which hands a message to the
  objects on a port as if a device had sent it, so they run everywhere, CI
  included. `test/engine/test_support/midi_keyboard.dart` (`MidiKeyboard`)
  wraps it. libYSE refuses to inject on a port it holds open on a real
  device (an object on port `n` opens device `n` when there is one), so the
  engine test points its copy of each tutorial at the last port, 7, when
  no device is behind it (`MidiKeyboard.free()`), and the integration test, which
  opens the real tutorials on port 0, injects there when port 0 is free and
  otherwise falls back to ALSA's `Midi Through` loopback
  (`test/engine/test_support/midi_loopback.dart`, `MidiLoopback`) when that
  is the device on port 0 (`MidiKeyboard.on(0)`); only a real keyboard on
  port 0 skips the keyboard steps. At most 64 MIDI input
  objects in all open patches can listen to one port (8 before libYSE 3.2),
  and a closed patch gives its slots back only once libYSE destroys it, a
  moment later (yse-soundengine#1246). So the integration test renders with real pauses
  after closing each tutorial. `.preset` recalls on the timer thread)
  and MIDI output (#509: `noteon-noteoff`, `controlchange`,
  `programchange-pressure`, `bendout`, `rpnout-nrpnout`,
  `midiout-midiformat-sxformat`, `midiflush-flush`; each sends through one
  `.midiout 0`, which a `.loadbang` -> `allnotesoff` opens as the tutorial
  opens because `.midiout` drops the message that opens its port, and shows
  what comes back on input port 0 with `.xmidiin 0` into a list box and a
  `.print`. The tests point both at the loopback, and
  `MidiLoopback.capture()` (`test/engine/test_support/midi_capture.dart`,
  `MidiCapture`) reads every byte that reaches the wire. The loopback, and
  the device list a port number depends on, belong to the whole machine, so
  `MidiLoopback` and `MidiKeyboard` hold a machine-wide lock
  (`test/engine/test_support/midi_machine_lock.dart`, `MidiMachineLock`, an
  exclusive lock on `/tmp/phi-test-midi.lock`) from open to close, and test
  runs in other checkouts wait their turn instead of reading each other's
  bytes (#626). So does every other test that opens a real MIDI port (#645):
  a test opening a patch with MIDI port objects, the tutorial walks
  included, holds it through `test_support/midi_port_hold.dart`
  (`MidiPortHold`), which waits for a closed patch's ports to go (by the
  device counts) before it lets the lock go, and a test running a
  `RealYseGateway` session, which opens every MIDI input, holds it too.
  The tutorial walks set the driver error below apart once any tutorial
  holding a port has opened, since a `.midiout`'s line lands late (#649).
  The builders' binary
  messages never go into a `.l`: the wrapper's `guiValue` cannot decode them
  (dart-yse#109). `test_support/midi_driver_unavailable.dart` sets RtMidi's
  "no MIDI system" error apart for a tutorial holding a `.midiout` as well
  as a MIDI input object)
  and MIDI processing (#510: `makenote`, `stripnote`, `poly`, `sustain`,
  `borax`, `offer`, `mpeconfig-mpeparse-mpeformat`; these objects need no
  port, so the tutorials play them from `.kslider`s and message boxes on a
  saw on master, and the tests press keys through `setGuiValueAt`, the
  canvas's path. The MPE one alone sends through `.midiout 0`, opened by
  the same `allnotesoff` loadbang, and reads input port 0 with `.midiin 0`
  into `.mpeparse`; its byte lists are numeric, so they may go into a `.l`)
  and the first of the libYSE 3.2 families, delay (#568: `tapin-tapout`,
  `sig-delay`, `comb-teeth`, `pitchshift-retune`; the `~tapout` back into
  `~tapin` cord is the one signal loop the engine allows, and the asset
  test times echoes and decays by the master meter's per-block peak at
  48 kHz, 128-sample blocks), and the oscillators and envelopes (#579:
  `cycle-phasor`, `tri-rect`, `triangle-trapezoid`, `kink-shape`,
  `pink-rand`, `click-train`, `sig`, `oscbank-ioscbank`, `adsr`,
  `curve-ramp`, `zigzag`, `snowfall`; several feed a `~scope` or `~number`,
  and the asset test reads shapes off them through `readScope` and
  `readSignalNumber`, and allows for the √½ each side of a patch plays at on
  master; `~ramp` takes `reset 1` so it is silent before its first trigger),
  and the phasor rhythm and signal sequencing objects (#580: `rate`,
  `subdiv`, `swing-twist`, `stepdiv-stepfun`, `updown`, `sync`, `count`,
  `sig-seq`, `techno`; most turn each ramp into a note through
  `~triangle 0.01 0 1`, silent at a held 0 or 1, so the asset test hears a
  rhythm as onsets on the master meter's per-block peak; `sync` follows the
  domain clock `groove` of its own `.transport`, and `techno`'s steps, which
  messages set and the patch does not save, come from a `.loadbang`),
  and the filters (#581: `onepole-lores`, `reson-svf`, `biquad-filtercoeff`,
  `cascade-filterdesign`, `filtergraph-zplane`, `allpass-phaseshift`,
  `hilbert-freqshift`, `rampsmooth-slide-deltaclip`, `sah-sash`, `stash`,
  `cross-fffb`; most draw their output on a `~spectroscope`, and the asset
  test reads spectra through `readSpectrum`, the mean of several frames so
  noise settles, `.filterdetail`'s magnitude through `readPlot` and list
  boxes through `guiValue`. The `filtergraph-zplane` asset test makes the
  edits the editors' drags send (#485). The `cascade`
  tutorial sends `clear` before each new design, so the design applies at
  once; `~sah` uses `triggermode 6` to latch at every wrap of a `~phasor`
  (#1356)),
  and the dynamics objects (#582: `comp`, `limi-peaklim`, `gain-normalize`,
  `multiband`; the compressors' and `~peaklim`'s gain reduction outlets feed
  `.f` boxes the asset test reads through `guiValue`, the deepest over half a
  second; a kick's peak is read off the tutorial's `~scope`, which keeps
  every sample's extreme, as the master meter's per-block peak of a few-ms
  transient varies, and the kick's `~cycle 0` takes its phase from the
  `~phasor` times 40 so every hit is the same. Since #598 `~gain` is drawn
  as its fader, which the tutorial's integration test drags),
  and the sampling objects that work in memory (#583: `buffer-info`, `play`,
  `record`, `groove-phasegroove`, `peek-index-poke`, `wave-2d-wave`,
  `lookup`; each names a buffer of its own, filled at load by a `.loadbang`
  through a `.trigger`, so tutorials never share samples. The asset test
  opens them in the scratch folder, which its gateway puts in a temp folder
  of its own and deletes, and reads a buffer through the tutorial's
  `~waveform` (`readWaveform`), or straight from the engine with
  `SampleBuffer.find`; `record` checks both, the view following the recording
  as it is made (#599). The master meter reads the largest magnitude,
  so the sign of a wave is read off a `~scope`. A buffer message runs in the
  background, so the tests wait for its answer. The sound file objects follow
  in #601, below),
  and the spectral objects that work outside a `~pfft` (#584: `fft-ifft`,
  `vectral`, `frameaverage-framesmooth`, `frame-framesnap`; a `~fft 512`
  frame is drawn on a `~scope 2 256`, two bins a point, which starts its
  traces on a frame's first bin as both start with the patch, and the asset
  test reads frames off those traces (`readScope`). Outside a `~pfft` a
  `~frame` and a `~framesnap` work a block at a time, so `~ifft 128` reads a
  `~frame` as a spectrum of 375 Hz harmonics. #652 adds a `~pfft` section to
  `frameaverage-framesmooth` (`smooth`: `~frameaverage 8` on the magnitudes;
  `envelope 4096 4`: `~framesmooth 9`, centred, so each harmonic keeps its
  bin with sidebands 46.875 Hz either side; the bins it fills in have no
  phase of their own and sound on multiples of the hop rate) and to
  `frame-framesnap` (`draw 1024 4 0 1`: a `~frame` into `~fftout`, half
  level until `mirror 1`, 384 a cosine of 1, and only bins on multiples of
  the overlap sound as themselves since every frame restarts its cosines a
  hop later; `freeze`: a `~framesnap` → `~frame` pair each for the real and
  the imaginary parts, as the real parts alone change the frozen tone with the
  moment it was taken). The replay reads both off a `~spectroscope`, and
  `patcher_spectral_tutorials_test` opens each box's window by
  double-click),
  and the spectral objects that work inside a `~pfft` (#609: `pfft`,
  `gizmo-fbinshift`, `framedelta-frameaccum`. A tutorial carries a `~pfft`'s
  contents the way a saved patch does, each object inside naming the box's
  ID as its `container` in the dump, so `PatchTutorialSession` needs nothing
  more; the asset test checks every such object is where
  `PatchContainers.placementProblem` would let the editor make it and stays
  in its box once the engine has parsed it, a general guard the `~poly`
  tutorials (#623) lean on too, and that the opened editor sees each box as a
  container with its contents inside and its pins from its arguments. Each
  tutorial draws the `~pfft`'s output on a `~spectroscope` (4096 points,
  11.7 Hz a bin), and the replay reads harmonics off `readSpectrum`; the
  controls reach inside by `.s` / `.r`. `~framedelta` → `~* ratio` →
  `~frameaccum` scales raw phase steps without moving the bins, so only 1
  (the frames back) and 0 (a robot voice on 48000 / 512 Hz) are clean; 2 and
  0.5 smear, and a ratio changed and set back to 1 may leave the bins of a
  harmonic out of line until `clear`. The integration test
  `patcher_pfft_tutorials_test` opens each `~pfft` window from the tutorial
  by double-click and closes it with the tutorial),
  and the analysis objects that turn a signal into numbers or a level (#585:
  `snapshot-number`, `peakamp-meter`, `avg-average`, `minmax`,
  `levelmeter-loudness`; the asset test reads them off their number boxes and
  the typed display reads, `readSignalNumber`, `readMeter`,
  `readLevelMeter`, `readScope`. A `.metro` runs on wall-clock time, so the
  `~avg` replay presses the button instead. The event objects
  and `~capture` follow in #612, the phasor clock objects in #613, and the
  scope, spectroscope, grid meter and plot in #614),
  and the analysis objects that turn a signal into events, and `~capture`
  (#612: `fzero`, `zerox`, `edge-spike`, `sig-thresh`, `sig-change`,
  `sig-capture`; `.change`, `.thresh` and `.capture` exist, so those three
  take the `sig-` slug. The asset test reads them off their number boxes,
  counters, list boxes, signal number boxes and a `~scope`, and the
  `~capture` replay waits on the wall clock for `write capture.txt` to land
  in the scratch folder, as Phi's path resolver answers on the event loop.
  A `.b` takes no list, so with `onsetlist 1` the `~fzero` onset counter
  stands still),
  and the analysis objects that read a phasor clock (#613: `what`, `where`,
  `stepcounter`; `~what` and `~stepcounter` pluck a `~comb` with each
  impulse, so the asset test hears a rhythm as onsets on the master meter's
  per-block peak, lined up with a jump of the `~phasor`'s phase inlet and
  timed with `blocksPer`, and `~what`'s rhythm is also counted in spikes on
  its `~scope`. `~where`'s elapsed, remaining and their sum, and
  `~stepcounter`'s count and step, are read off `~number`s, which show a
  sample every 100 ms. `triggermode 3` fires on an equal sample, so the
  tutorial only names it, for stepped signals),
  and the display objects of the analysis family (#614: `scope`,
  `spectroscope`, `gridmeter`, `plot`; each draws as its #571 node body, and
  the asset test reads what it holds with the typed display reads,
  `readScope`, `readSpectrum`, `readGridMeter`, `readPlot`: a trace's points
  and zero crossings, X against Y as a line or a circle, a sine's amplitude
  in its bin and two sines parted or merged by the FFT size, cell levels and
  mute states with the master meter hearing the mutes, a fall in dB over a
  second for the release. A `~scope` waits out a `delay` under way before a
  new one takes over. A `~buffer` message runs in the background, so the
  `~plot` replay waits on the wall clock for a `refer` to show the buffer.
  The engine sends an `atodb` subplot's values already in dB (#643), and the
  integration test checks the line Phi draws for it on a -60..0 range: the
  peaks at the top, the notches off the bottom),
  and the signal arithmetic, comparison and range objects (#586:
  `signal-arithmetic`, `signal-comparison`, `signal-rounding`,
  `signal-ranges`; the asset test reads them off their signal number boxes
  and scopes, a pulse width as the share of a scope's points that are high,
  averaged over ten traces, and a fold as the zero crossings in a trace. A
  `~scope`'s default trace is 256 * 128 samples, 0.68 s, so a replay waits
  1.5 s for one that starts after a click),
  and the signal math functions (#618: `signal-trig`, `signal-inverse-trig`,
  `signal-hyperbolic`, `signal-powers`; the asset test checks every signal
  number box against `dart:math`, the clamped edges included, and reads the
  shapes off `~scope 4 256` traces of 1024 samples: a cosine's rising zero
  crossings against an octave up, a half-turn cosine's jump back up once a
  cycle, a triangle or a clipped sine by the share of its points above 0.9
  or 0.99. A curved envelope is the mean of the master meter's block peaks
  over its top, 1 / (exponent + 1)),
  and the signal conversions (#619: `sig-mtof-ftom`, `sig-dbtoa-atodb`,
  `mstosamps-sampstoms`, `sig-cartopol-poltocar`; the asset test checks the
  signal number boxes against equal temperament, decibels from full scale
  and 48 samples a millisecond, the right outlets' float and message boxes
  before a block is rendered, a fade's dB and its RMS read back by
  `~average` and `~atodb`, and a spectrum through `~cartopol` and
  `~poltocar` off a `~scope`: a sawtooth's share of rising points, gone when
  the phases are turned around, and peaks three times as high when they are
  zeroed. A `~number` updates every 100 ms, so a 6 Hz vibrato is read at
  five phases and a replay allows a reading 100 ms late),
  and the signal bit and lo-fi objects (#620: `signal-bitwise`, `bitshift`,
  `bitsafe`, `degrade-downsamp`, `overdrive`; the asset test checks the bit
  objects' signal number boxes in mode 1 against whole-number arithmetic and
  in mode 0 against the float's own bits, and reads the rest off
  `~scope 2 256` traces: the levels a crushed or masked sine sits at, steps
  of 2 ^ (1 - bits) for `~degrade` and two shifts, 2 ^ bits steps an octave
  for a `~bitand` mask, a power of two each for a mask of the sign and
  exponent; how many points in a row hold one value for a lower rate or a
  period; jumps of more than 0.1 between points for a glitch; and the share
  of an overdriven sine's points above 0.9, averaged over ten traces, which
  is 0.5 - asin(1 - 0.1 ^ (1 / drive)) / pi. Most engine objects keep a
  signal finite, filters and `~average` included, but `~*` and `~+`
  overflow to infinity and `~dac` passes it to master, whose peak then reads
  infinity; a `~number` shows infinity and NaN as 0, so `bitsafe` tells
  them apart with `~> 3.4e38` and a `~!=` of a signal with itself),
  and the signal routing, subpatch switching and DSP I/O objects (#587:
  `signal-gate-selector`, `sig-matrix`, `signal-send-receive`, `typeroute`,
  `mute-pass`, `ezdac-dspstate`; the asset test reads them off the master
  meter, a `~scope` (a saw told from a triangle by its one-point drop), the
  `~meter`s on a `~matrix`'s outputs and the tutorials' number boxes. A
  muted subpatch mutes its own `~outlet`, so a nested subpatch is heard to
  stay muted only after a plain `0` unmutes its parent. Since #624 the
  `ezdac-dspstate` tutorial has the user click the `~ezdac` button),
  and the `~poly` voice objects (#623: `poly-voices`, `thispoly`,
  `poly-in-out`, `polymidiin`. Each carries its `~poly`'s voice as the
  `~pfft` tutorials carry their contents, under the same placement guard, and
  the asset test checks the opened editor sees the box as a container with
  its pins from its arguments. A `~tri` or `~sine` per voice puts 0.36 to
  0.38 on its fundamental on a `~spectroscope`, so the replay and the
  integration test `patcher_poly_tutorials_test` read which notes sound off
  `readSpectrum`, and what the `~poly` reports off the `.out` number boxes
  and a message box that `busymap` / `mutemap` lists replace. Only
  `poly-voices` holds a MIDI port object: its `.notein` plays the voices from
  a `MidiKeyboard` (the replay on a free port, the integration test on port
  0, both under the machine's MIDI lock); the others play from message
  boxes. The filter voices use `~reson`),
  and the other in-memory sampling objects (#600: `sig-table`, `buffir`,
  `stretch`, `stutter`, `polybuffer`, `waveform`; each fills its buffers at
  load or by message, and `sig-table` writes its four entries with `~peek`
  only once the answer to `getsamps` says the resize is done, a buffer
  message's answer coming after the messages sent before it. The asset test
  reads the buffers straight from the engine (`SampleBuffer.copyOut`),
  counts a pitch in zero crossings, drives a `~waveform` with the `mouse`
  messages its node body sends, and renders the `~stutter` metro section at
  the pace of the wall clock, as a `.metro` keeps real time. `~stretch`
  replaces the buffer, so its `~waveform` redraws. Since #635 the `waveform`
  tutorial draws too (`setmode 4`): a stroke shows on the next poll (#629),
  and the replay and the integration test check the buffer, the view's
  columns and the loop falling silent; since #647 it draws at `vzoom 0.5`
  and with `clipdraw 1` too (the node body sends the mouse's `y` as the
  place up the view, -1 to 1, and the engine maps it through `vzoom` and
  `voffset`)),
  and the sound file objects (#601: `sfplay`, `sflist`, `sfrecord`,
  `sfinfo`, `playlist`, `sfizz`; each fills a `~buffer` at load and saves it
  as the sound file it plays when its `write` message is clicked, under a
  buffer and file name no other tutorial uses, as buffer names are
  process-wide and the tutorials share one scratch folder. `sfizz` makes its
  SFZ instrument too: a `.textfile` collects the opcodes on one line at load,
  and a click on `write sine.sfz` saves it, so no instrument ships in the
  bundle. No tutorial writes a file at load (#641): a write still waiting
  when its patcher is destroyed is refused, and the asset tests open and dispose every
  tutorial at once. The asset test checks that nothing fired at load reaches
  a `write` message, and that its run leaves no tutorial file in the working
  directory. Every file goes through Phi's path
  resolver, a Dart callback, so the asset test renders at the pace of the
  wall clock with the event loop running, waits for a written file by its
  contents (`test/engine/test_support/sound_file_frames.dart`: a WAV's RIFF
  and `data` sizes, a FLAC's STREAMINFO frames), and times a play from its
  first sound, as a transport message waits for the open before it. The
  `sflist` tutorial names the file in every `preload`. The `playlist` tutorial plays its
  clips by click on the `~playlist` body (#637), which the asset test stands
  in for with the int the body sends).
  The domain clock six reach a libYSE
  domain clock by name; their clocks advance with the audio blocks whether or
  not the patch is mounted, and are never destroyed by a patch object. A
  patch follows a Phi time domain by its address (#529): `PhiEngine` publishes
  one engine clock per `domain.` entity through a `DomainClockPublisher`
  (`lib/engine/state/`), named `domain.<name>` and minted by
  `PatcherGateway.publishClock` (a bridge `PatchClock`, `RealPatchClock` over
  `DomainClock`). It is synced at the head of every channel sync — before the
  reconciler creates any patch, so a patch object naming `domain.drum` binds
  Phi's clock rather than making its own — and whenever a played tempo moves
  (a state's tempo override, the tempo fader). It runs at the domain's played
  tempo (override over authored, bent by the fader), counts beats from when
  it was published (START neither starts nor resets it), lives exactly as long
  as the domain, and is released around an audio-session restart and on stop.
  Phi owns its tempo: the clock is created host-owned (#681), so the engine
  ignores a patch's write to it and logs a warning. The `transport` and
  `setclock` tutorials show `when domain.drum` and a metro on `clock domain.drum`. Clip sessions, the
  count-in and the click keep their own `phi.midi.*` and `phi.metronome`
  clocks. On libYSE 3.1.0
  `.line`, `.delay`, `.pipe`, `.thresh`, `.quickthresh`, `.speedlim`, `.qlim`
  and `.makenote`'s note-off run
  on the audio clock, only in a mounted, rendered patch (`.metro`, `.clocker`
  and `.timer` run on wall-clock time), which is why every tutorial is mounted
  (#528); the tutorial is its own session and never mounts the user's patch
  (#523). Covered by domain unit tests, a `patch_library_tutorial_test`, a real-engine
  `patcher_tutorial_assets_engine_test` (every index entry has a file, every
  type exists in the engine, every payload parses, a report of uncovered
  types), surface/reference-panel widget tests, and an end-to-end
  `patcher_tutorial` integration test on the real patcher engine and asset
  bundle; `patcher_control_ramp_tutorial` proves a control-only tutorial's
  `.line` glides on the canvas (#528). Content issues add per-tutorial cases to the asset test that
  replay what each tutorial's notes promise on the real engine (objects found
  by type + canvas position), plus an end-to-end run per batch
  (`patcher_gui_basics_tutorials`, `patcher_single_value_controls_tutorials`,
  `patcher_selection_slider_controls_tutorials`,
  `patcher_structured_controls_tutorials`,
  `patcher_audio_basics_tutorials`,
  `patcher_control_math_tutorials`,
  `patcher_stateful_math_tutorials`,
  `patcher_time_tutorials`,
  `patcher_clock_domain_tutorials`,
  `patcher_control_flow_tutorials`,
  `patcher_routing_tutorials`,
  `patcher_randomness_tutorials`,
  `patcher_list_tutorials`,
  `patcher_string_tutorials`,
  `patcher_messaging_tutorials`,
  `patcher_data_sequencer_tutorials`,
  `patcher_dictionary_tutorials`,
  `patcher_array_tutorials`,
  `patcher_midi_input_tutorials`,
  `patcher_midi_output_tutorials`,
  `patcher_midi_processing_tutorials`,
  `patcher_subpatch_tutorial` (also double-clicks the box open in its own
  window): each opens its tutorials
  from the Tutorials tab, plays their controls with real taps, and checks
  that no note or object overlaps another). Every one of them opens a
  tutorial through the shared `openTutorialBySearch(tester, type)` helper in
  `test/surfaces/patcher/test_support/open_tutorial_by_search.dart` (#527),
  which gives an inactive window a moment (1 s, #542) to come back before it
  types into the browser's search field, re-asks for the keyboard and
  checks the field got the text, typing again if it did not; new
  tutorial tests use it too. The tests that type into number boxes go
  through `typeIntoField(tester, field, text, what: ...)` in
  `test_support/type_into_field.dart` (#544), which survives the window
  going inactive mid-typing without committing the value twice; both share
  `untilWindowActive` (`test_support/until_window_active.dart`). The audio cases mount the
  tutorial on master and read the offline session's master meter
  (`renderOffline` + `Channel.master.peakLinearPost`) to check what is
  heard.
- **Subpatches in their own window** (issue #481, design `docs/design/patcher.md`
  §10 decision 2 revisited) — the first use of Flutter's windowing API (#478).
  A `patcher` box holds objects of the **same** native patcher marked as inside
  it: `PatcherGateway.setContainer` (yse 0.2.0 `Patcher.setContainer`),
  `PatcherObjectSnapshot.container` for the rebuild, and `inspect` of a box
  answering the pins its `.inlet` / `~inlet` / `.outlet` / `~outlet` objects
  claim (`subpatcherInlets`/`Outlets`, kinds per boundary type); the tree rides
  inline in the one `dumpJson`. Vocabulary in `PatchBoundary`
  (`lib/domain/patcher/`, pure Dart: `isSubpatch`, `boxSideOf`, `indexOf`,
  `isParentFacing`). The editor mirror stays **one flat `PatchGraph` per
  patch**: `PatchNode.container` / `PatchNodeSpec.container` say where a node
  sits, and a cable the parent wires to a box pin is stored — exactly as the
  engine records it — on the boundary object's parent-facing pin
  (`PatcherController.resolvePin` box pin → boundary, `displayPort` back), so
  renumbering, deleting or retyping a boundary object carries its cables with
  no special case and the box only re-inspects (`_resyncBoxAfter`). Delete,
  duplicate, copy/paste and undo work on `subtreeOf` (containers first;
  `PatchClipboardData.containers`); a box with contents cannot be retyped
  (`canRetype`). **One controller, many windows:** `PatcherCanvas.scope` shows
  one box's contents (`nodesIn`), hides parent-facing pins, draws parent cables
  at the box pin (`_cablePositions`), keeps a pan/zoom per scope
  (`transformFor`) and keeps the editor's single selection in the focused
  window (`focusScope`). `lib/surfaces/patcher/subpatch/`: `SubpatchWindows`
  (registry: open or focus, close on box gone / patch switch / dispose, titles
  from `scopeTitle`; a closing window is destroyed only after its widgets
  have left the tree and a round trip on the text input channel, because the
  Windows embedder fails text input calls for a view already destroyed, and
  destroying is a synchronous FFI call that overtakes those queued messages;
  then `RasterBarrier` waits for a 1x1 `Picture.toImage`, so the raster thread
  has presented the window's last frame: on Linux, destroying a window while
  it composites one aborts the app, flutter/flutter#196679, #638),
  `SubpatchWindowsHost` (a `ViewAnchor` of `Window`s under
  the patcher surface, so the windows inherit theme and engine),
  `SubpatchWindowView` (its own `Navigator` for menus, a path/mode bar, the
  scoped canvas). Opened by a run-mode double-click, the node menu's
  `open subpatch`, or the reference panel's SUBPATCH section (name, pin
  counts). `PatchCreationArgs` passes a subpatch name through as free text.
  Covered by `patcher_controller_subpatch_test.dart`,
  `real_patcher_gateway_subpatch_engine_test.dart`,
  `subpatch_window_test.dart` and the
  `native_windows/patcher_subpatch_window` integration test (real engine: built
  by keyboard and drag, heard through the box, undo from the other window, save
  → reopen, a window closed under a half-typed box). The second window there is
  a real native window (#557), and text input goes to the real plugin. The
  keyboard is real on both platforms (`NativeKeyboard` over a `RealKeyboard`):
  `LinuxXTestKeyboard` presses keys through XTEST and moves the X focus with
  `gtk_window_present`, since Xvfb has no window manager, and
  `Win32SendInputKeyboard` presses them through `SendInput` on the window
  `SetForegroundWindow` brought forward (#558). `TextInputViewRuleCheck`
  forwards every call and enforces the Windows plugin's rule (a call naming a
  view must find it alive) on any OS, because the
  Linux plugin does not check.
- **Containers beyond `patcher`: `~pfft`** (issue #608) — a `~pfft` holds
  objects like a `patcher` (opened in its window, `setContainer`, delete /
  copy / paste / undo with its contents, carried by the abstraction
  materialiser), but its pins are its own arguments. `PatchContainers`
  (`lib/domain/patcher/`, pure Dart) is the set of container types:
  `isContainer` (what opens and holds; `PatcherController.isContainer`),
  `pinsFromInside` (only `patcher`: `PatchBoundary.isSubpatch` and
  `PatcherController.isSubpatch` stay `patcher`-only, so pin resolution, box
  resync, abstractions, de-encapsulate and the free-text name skip a
  `~pfft`), `nameOf` (a `~pfft`'s first argument) and `placementProblem`
  (no boundary object directly in a `~pfft`, no `~poly` at any depth in one,
  as the engine refuses). `PatcherController.placementProblem` checks it for
  `createObject`, a retype and a paste (refused with `announce`), and the
  inline object box refuses such a line in place (`placementProblem`
  callback). `RealPatcherGateway.deleteObject` drops a `~pfft`'s contents from
  the handle table too. Covered by
  `patch_containers_test.dart`, `patcher_controller_pfft_test.dart`,
  `patcher_controller_pfft_engine_test.dart` (real engine, heard through
  `~fftin 0` → `~fftout 0`), `patch_instance_materialiser_test.dart`,
  `subpatch_window_test.dart` and the `native_windows/patcher_pfft_window`
  integration test.
- **`~poly` as a container** (issue #622) — one more entry in
  `PatchContainers.types`: a `~poly`'s contents are one voice, which the
  engine copies per voice and rebuilds on every edit inside. Its pins are its
  arguments (`<name> <voices> <inlets> <outlets> <messages> <steal>`: inlets,
  then signal outlets, message outlets and the voice-number outlet), and
  `nameOf` reads its first argument. `placementProblem` adds: no boundary
  object directly in it (the refusal points at `~in / ~out / .in / .out`), no
  `~poly` in a `~poly` or a `~pfft` at any depth, and no `~dac` / `~adc` at
  any depth in a `~poly` or a `~pfft` (the engine makes them do nothing
  there; `PatchObjectTypes.dAdc` mirrors `Obj.dAdc`). No cord crosses a
  `~poly`; the editor never offers one, since a window holds only its own
  scope and only a `patcher` resolves pins through boundary objects.
  `FakePatcherGateway` knows a `~poly`'s pins (`polyTopology`) and the voice
  objects' shapes. Covered by `patch_containers_test.dart`,
  `patcher_controller_poly_test.dart`, `patcher_controller_poly_engine_test.dart`
  (real engine: notes injected with `MidiIn.inject` through `.notein` →
  `.pack` → `.prepend midinote` take voices of their own, each note-off
  silences its own voice, an edit inside rebuilds them),
  `patch_instance_materialiser_test.dart`, `subpatch_window_test.dart` and the
  `native_windows/patcher_poly_window` integration test (a voice typed and
  wired in the `~poly`'s window, played from MIDI and heard).
- **Encapsulate / de-encapsulate** (issue #552) — Max's *Encapsulate*:
  `Ctrl+Shift+E` (or the node menu's `encapsulate`) moves the selection into a
  new unnamed `patcher` box at its top-left corner; `Ctrl+Shift+D` (or
  `de-encapsulate` on a box) is the reverse. Both are one journaled step:
  `EncapsulatePatchSelectionCommand` and `DeencapsulatePatchSubpatchesCommand`
  (`lib/engine/state/patcher_commands/`). Objects move between containers live
  (`PatcherController.setContainerPrimitive` → `PatcherGateway.setContainer`,
  mirrored by the now-mutable `PatchNode.container` / `moveInto`), keeping
  their logical ids, handles and inner cables. Encapsulate classifies cables
  by their **displayed** ends, routes each cut one through a new boundary
  object (`~` for audio, `.` for control; one pin per real source pin, so a
  fan-out shares a pin), numbers pins by the outside end's x, and lays the
  contents out from the window's top left with inlet/outlet rows. A selection
  with a boundary object is refused, and so is one whose edge cuts a
  `~tapin` → `~tapout` link, which no pin can carry (#673):
  `PatcherController.checkEncapsulate` returns a `PatchEncapsulateResult`, and
  `patchEncapsulateRejectText` puts it in the canvas banner.
  De-encapsulate follows every path through the box's pins (pin-to-pin
  pass-throughs included) and wires source to target directly. The first
  apply records the plan; redo replays it under the same ids. `Ctrl+E`
  ignores Shift now so the chords don't collide. Covered by
  `patcher_controller_encapsulate_test.dart`,
  `patcher_controller_encapsulate_engine_test.dart` (real engine: dump →
  parse → rebuild after each step, renders), `patcher_canvas_test.dart` and
  the `patcher_encapsulate` integration test.
- **Abstractions** (issue #553, design `docs/design/patcher.md` §13) — one
  `patch.` entity used as the definition of any number of subpatch boxes, in any
  number of patches. A box is an **instance** when its name is that entity's
  address, `patcher patch.gain` (`PatchAbstraction`, `lib/domain/patcher/`, pure
  Dart; `PatcherController.abstractionOf`, `isWithinInstance`,
  `outermostInstances`). Its contents are a copy in the parent's flat graph and
  dump. `PatchInstanceMaterialiser` (`lib/engine/state/`) reconciles one window
  of a patch with another through direct primitives: objects pair up by type,
  arguments and position so an edit keeps state and logical ids, cables are
  compared afterwards, and the parent's cables on a boundary object that goes are
  re-wired to whatever now claims the pin or counted as dropped.
  `PatchAbstractionSync` (`lib/engine/state/`, owned by `PatchLibraryController`)
  runs it over the whole project, definitions before their users, off every
  editor's undo scope and off registry changes; it also publishes each patch's
  registry references (`PatchPayload.withUses`, as the live patch is ahead of the
  dump until the next save; so delete-impact lists users), refuses loops with a canvas
  notice (`PatcherController.notice` → `PatcherCanvas.patchNoticeKey`), and
  rewrites box names in the live patches when a definition moves, as the registry
  does in the payloads. The library binds an editor to any
  patch involved (`editorFor`), offers definitions as extra catalogue entries
  (`abstractionTypes`; `PatcherController` turns such a type id into a `patcher`
  box) and creates them from a box (`makeAbstraction`). `SubpatchWindows` entries
  now have an `owner` and may show a whole patch (`box` null, `root` naming it):
  *open definition* edits the patch in its own window over its own editor, while
  an instance's own window is held in run mode. `detachInstance` renames the box.
  Covered by `patch_abstraction_test.dart`,
  `patch_instance_materialiser_test.dart`, `patch_abstraction_sync_test.dart`,
  `patch_abstraction_engine_test.dart` (real engine), `subpatch_window_test.dart`
  and the `native_windows/patcher_abstraction_window` integration test.
  `#0` in a definition reads as `#<number>` in each copy (issue #561, §13): the number
  is a GUI property on the box (`PatchGuiProperty.instanceNumber`), unique per patch,
  given by `PatcherController.numberInstances` at the start of the sync's pass;
  `PatchInstanceMaterialiser` translates the source's arguments per window
  (`PatchAbstraction.renumbered`) and compares the result, so a copy that reads right
  gets no write. Covered by `patch_instance_number_test.dart` and the
  `native_windows/patcher_instance_number_window` integration test.
- **Track domain** (issue #682, epic #680, design `docs/design/tracks.md` §3–§5) —
  the pure-Dart `track.` and `preset.` kinds in `lib/domain/tracks/`. No surface
  yet; the old `voice`/`synth`/`fx`/`mix` kinds run next to it until #697.
  - `TrackPayload` is a `Track`, `ReturnTrack` or `TrackGroup` (a registry group's
    payload): strip, sends and effects, and on a track also the domain, MIDI effects,
    instrument and `TrackSlot`s (`null` = empty row).
  - `TrackDevice` (`devices/`) is a `MidiTransformDevice`, `MidiRackDevice` (parallel
    `MidiRackChain`s, each with an `EdgeCondition`; racks nest), `InstrumentDevice`
    (a `SynthDefinition` or an external MIDI channel) or `EffectDevice` (an
    `FxDefinition`). `DeviceNames` holds the naming rules; its reserved names go for
    tracks too, where `TrackCommands` numbers them (#707).
  - `DevicePreset` saves one device; `createDevice` copies it out.
  - `TrackTree` reads a registry's tracks and checks what one payload cannot:
    return-only sends, top-level-only returns, group device vs child track names.
    The registry does not enforce these, so an edit asks `TrackTree` first.
  - Unlike the older kinds these payloads are stored **typed**, not as JSON maps. They
    are `ReferenceSource`s, so a rename rewrites the addresses inside them. Kinds like
    this, `domain.` (#705), `state.` (#719), `patch.` (#725), `fx.` (#734), `mix.` and
    `voice.` (#743) are in `typedPayloadCodecs` (`registry_codecs.dart`), which crash recovery
    (`RegistryCommandCodec`) also decodes through.
  - A saved live-coded transform with no live definition loads as an
    `UnboundCustomTransform`, so saving again keeps it.
  - `ClipInterpreter` (#684) turns a clip, its slot and the track's MIDI effects into
    the notes to play: offset, transpose, then the devices. It is memoised, so keep one
    per slot. `MidiDeviceLine` runs the devices, for a clip (`run`) or one live note
    (`runLive`, which skips devices whose `worksOnSingleNotes` is false).
    `ClipInterpreter.spawns` are the scene agents of its agent-spawn devices.
  - `seedDefaultProject` adds `track.lead`: a sine, with the demo clip in slot `s1`.
- **Track commands** (issue #683, design §3–§5) — `lib/domain/tracks/edit/`. Pure
  factories: each method returns one undo step, or `null` when nothing would change.
  The caller runs it through its `UndoScope`, which records it.
  - `SlotCommands`: create, place, move, copy, ghost, make unique, empty and change a
    slot, and delete the unused clips. `ClipUsage` counts the slots on each clip;
    *unused* means nothing points at the clip, states included.
  - `SlotReferences` is what names slots by id: the ids a new slot may not take, and
    the commands that follow a slot to another track. `StateSlotReferences`, the
    default, answers for the states (**States and tracks**, #695).
  - `DeviceCommands`: add, remove, move, rename, switch and change a device, and save
    or insert a preset. `DeviceLine` holds the edits on one payload, devices inside
    MIDI racks (`RackChainLocation`) included, and which section fits where.
  - `BatchCommand` (`lib/domain/project/commands/`) makes several registry commands one
    undo step and one journal line (`"type": "batch"`).
  - `TrackTree.updateCommand` builds the payload update and checks the placement rules.
- **Live tracks** (issue #686, epic #680, design `docs/design/tracks.md` §3–§4) —
  `PhiEngine.tracks` is a `LiveTracks` (`lib/engine/state/tracks/`): the `track.`
  entities as engine objects. It follows the registry and never writes to it.
  - `TrackBuses` gives each track, group and return a channel named by its address,
    with 16 send slots (`YseGateway.createChannel` takes `sendSlots` now). A group is
    the parent of its tracks, a return has none. A send that would close a loop
    between returns is left out until the loop is gone.
  - `TrackStrip` is what a mixer strip shows: the stored payload, the live fader and
    send levels, and the meter on its own listenable. `tree` and `returns` list them
    and notify only when the structure changes.
  - `setLiveVolume` / `setLiveMuted` / `setLiveSendLevel` are heard but not saved. A
    live value holds until that same value changes in the project, so a drag needs no begin or end:
    set it on every step, then run one command.
  - `TrackInstruments.at(track)` is a `TrackInstrument`: the track's own synth, or
    hardware on the MIDI output. It notifies *before* an old instrument is disposed,
    so a player can disconnect. There is no channel table; every synth is on
    channel 1, since a transport reaches only its own track.
  - `TrackEffects` keeps each live effect through an edit, reorder, rename or on/off
    (the engine's bypass). `InsertChain` and `BusAudibility` are shared with the old
    racks and mix.
  - `SubtreeMove` recognises a rename or regroup, so everything above, sounding notes
    included, survives it. An audio restart frees the engine side
    (`LiveTracks.release`) and keeps the strips.
  - The channel sync runs `syncBuses`, then the patches and racks, then `syncDevices`.
    Covered by `engine_tracks_test.dart` (fakes) and the offline
    `live_tracks_engine_test.dart` (twenty sounding tracks).
- **Track playback** (issue #687, design §6) — `LiveTracks.players` is a
  `TrackPlayers`: `launch`, `stop`, `cancel`, `stopAll` and `play`. Anything that
  starts a clip on a track goes through it: the slots of the Tracks surface (#689) and
  states, through `match` (#695), and live code, through `playClip` (#696).
  - `TrackPlayers.at(track)` is a `TrackPlayer`: what plays, what is queued, whether it
    is stopping, and the position in the clip. That is on two listenables of its own:
    `position` moves on every tick, `coarsePosition` along with the meters (**Frames
    while clips play**, #747). It outlives a rename or a move.
  - A `TrackDeck` is one transport on the domain's published clock
    (`DomainClockPublisher.clockOf`). A track switches between two: the old one stops
    on the beat where the new one starts. `BarGrid` finds that beat. The first launch
    in a silent domain sets the origin of its bars, and the grid is gone when
    everything in the domain has stopped.
  - The audio thread runs behind the clock's reading by up to a device buffer, so
    everything is scheduled at least that (plus 5 ms) ahead, and a start closer than
    that is not taken back. Several slots in one `launch` call start together.
  - Two domains have no beat in common, so a track that changes domain gets its stop
    beat worked out from both tempos, again on every frame.
  - The frame ticker is the `EngineMidiController`'s, which plays the old clips next to
    this until #697. `LiveTracks` is its `FrameClient`, and the players see it as a
    `PlaybackStage`: the scene, the MIDI output, the live state and variables. On a frame each deck takes
    over edits (`ClipInterpreter` hands back the same list while nothing changed) and
    places its scene agents (`DeckAgents`).
  - A change of the MIDI output port takes effect at once (#715): every
    `MidiOutputUser` (the players and each `ClipSession`) lets go of the old port
    before it closes, and then connects to the new one.
  - `ShellTransport` (`lib/shell/`) is Play and Stop for the toolbar and the palette. It
    drives the tracks and the old session transport. Play launches what the last
    `stopAll` ended (a panic too), or else `TracksController.selectedSlot`.
  - An audio restart launches what played again. Tests: `track_players_test.dart` and
    `track_players_project_test.dart` on fake clocks (`TrackPlayersRig`), the offline
    `engine_tracks_playback_engine_test.dart` for the sound, and the
    `tracks_playback` integration test.
- **Frames while clips play** (issue #747) — each frame costs interface time, whatever
  is in it, so what moves draws one only when it can be seen.
  - The engine follows the 16 ms ticker of the `EngineMidiController`. What it shows
    moves less often: the meters and `TrackPlayer.coarsePosition`, the line in a slot,
    on the telemetry timer (50 ms). While the ticker runs, that timer waits for its
    next tick (`atNextTick`), so the meters and a playhead share a frame.
  - `lib/design/listenable/` has what a widget listens through. `SteppedListenable`
    passes on a change of pixel or beat only, and `VisibleListenableBuilder` rests in
    a hidden tab, which stays mounted. Use both for anything that moves by itself.
  - `test/shell/playback_frames_test.dart` counts the frames of the whole app
    (`PlayingApp`) on a clock that the test moves.
- **What moves is only painted** (issue #748) — while clips play, the semantics tree is
  updated on a beat, for the position texts, and not for each meter reading.
  - Any layout marks the semantics around it as changed, also when no text or action
    is different. So does a build inside a `LayoutBuilder`, which lays out again, and a
    new `CustomPainter`, unless its `shouldRebuildSemantics` is `false`.
  - So what moves by itself is a `CustomPaint` that gets the listenable as `repaint`:
    the meters and the readout of a `ChannelStrip`, `SlotProgress`, the playhead in
    `PianoRollPainter`. The strip takes its levels as listenables, and
    `MixerChannel.peak` and `outputPeaks` have their own listeners, like
    `TrackStrip.peak`.
  - The readout in dB is not in the semantics tree. The fader is, with its volume.
    `CpuChip` tells whole percents and shows tenths.
  - A text that has to stay a `Text` goes in a `SteadyText`: another text of the same
    size lays out nothing around it.
  - The displays of the patcher (`~meter`, `~scope`, `~waveform` and the rest, issue
    #750) are built again for each reading. Their painters return `false` from
    `shouldRebuildSemantics`, and their bodies have no `LayoutBuilder`. A `~number`
    does update the tree: its number is read out.
  - `test/shell/playback_semantics_test.dart` names the widgets that mark semantics
    between two beats. There should be none.
- **A moving display draws only itself** (issue #755) — a reading of a `~meter` or
  `~scope`, 30 times per second, does not build the patcher canvas and does not paint
  its grid or cables.
  - A reading is not a change of the graph. It notifies `PatchNode.guiReadings`, which
    only the body hears, through its `GuiValueLink`. `PatchGraph` re-broadcasts the
    node's other changes, as before.
  - `PatcherNodeView` puts a `RepaintBoundary` round each GUI body.
  - `PatchGridPainter` paints in the viewport, behind the scene, and listens to the
    pan and zoom. It draws the dots in view as two `drawRawPoints`, one per colour. The
    raster thread draws the picture again in each frame, so the number of commands
    counts there too. The State canvas and the clip's transform graph use it as well.
  - The whole scene sits in a `RepaintBoundary` under the `Transform`, so a pan or a
    zoom only draws the grid. Impeller has no raster cache, so a boundary keeps drawing
    commands and not pixels: there is no texture the size of the scene, and a zoom
    stays sharp.
  - Tests: `FrameWork` (`test/design/test_support/`) lists what a frame builds and
    paints, for `patcher_canvas_frame_work_test.dart` and
    `playback_patcher_frame_work_test.dart`. `patcher_moving_display_test.dart`
    (integration) reads the dots off the pixels.
- **A fader for a screen reader** (issue #749) — `FaderSemantics`
  (`lib/design/widgets/fader/`) gives a fader its label, its value and the actions
  `increase` and `decrease`. `ChannelStrip`, `PhiFader`, `PhiLevelBar` and the send
  fader of the Mix surface use it.
  - A step of 5 % is one whole edit: start, change, end, so one undo step.
  - The `GestureDetector` inside has `excludeFromSemantics: true`. Without it, Flutter
    offers its drag and tap as actions, at a position that means nothing.
  - `FaderSemantics` is a `SliderSemantics` in percents. `EditorSliderRow` (issue
    #752) uses `SliderSemantics` with its own range, step and unit. The units of the
    effects are in `FxParamSpec.unit`; they are spoken, not shown.
  - Of the patcher nodes, `~gain`, `.dial`, `.nslider` and `.kslider` use it too (issue
    #753). `.multislider`, `.rslider`, `.xyslider`, `.matrixctrl` and `~playlist` only
    leave their gestures out: they have no single value to step.
  - `SliderSemantics` is made of `StepperSemantics`, which passes on every step without
    knowing where it leads. `.incdec` uses that one directly (issue #754): its object
    does the step, and a cable can change the step size. The value it reads out for the
    next step is a guess from the arguments (`IncdecArgs`).
  - `StepperSemantics` marks the semantics as changed only when it reads out something
    else. The bodies of these nodes, except `~playlist`, have no `LayoutBuilder` and their
    painters no semantics, so a value from a cable costs an update only then.
    `test/surfaces/patcher/nodes/node_semantics_test.dart` guards both.
  - A step first leaves the text field being typed in (`FieldInUse.leave`,
    `lib/design/gestures/`), or it would join what was typed as one undo step.
- **States and tracks** (issue #695, design §9) — a state's `slots` slice
  (`SlotSliceEntry`: a track, and a slot id or `null` for stopped) says what each
  captured track plays. The old `clips` slice stays next to it until #697.
  - Entering a state calls `TrackPlayers.match` after the clips slice. A track that
    already plays its slot plays on; `match` returns the slots it skipped, and the
    state notice names them.
  - `FollowSlotCommand` renames a moved slot in the states, as part of the move's undo
    step. Its undo changes only those entries, because edits to a state are in no undo
    history.
  - The mix slice also holds `track.` addresses. `applyLiveBusLevel` sends those to
    `LiveTracks`.
  - `StateTree` reads the states of a registry without the controller. Tests:
    `state_slot_references_test.dart` and the `state_slots` integration test.
- **Tracks from live code** (issue #696, design §10) — the `track` namespace of
  `python/phi/`.
  - `phi.ctl.track.…` goes through `ControlPlaneDispatcher` to a `TrackControlPort`
    (`LiveTrackControlPort` over `LiveTracks`). It never writes to the project.
  - A volume goes straight to `channel.track.<name>.volume`. `TrackBuses` gives a
    channel that name (`YseGateway.setChannelBusName`) only while it sounds, so code
    cannot open a muted track. The dispatcher taps the same address for the fader.
  - `TrackPlayers.playClip` plays a clip that is in no slot from a slot of the
    `TrackPlayer`'s own, on the same decks. `playing.clip` names it and
    `TrackPlayer.isInSlot` is false for it. Look a slot up with
    `TrackPlayer.slotById`, not on the track.
  - `DeviceParams` (`lib/domain/tracks/devices/`) names the numbers of each kind of
    device, for code and completion. `LiveDeviceValues` lays what code has set over the
    project's payloads, until that same parameter changes there.
  - `TrackNotes` plays `note` and `off` through the live MIDI effects.
  - `RegistryMirror.onTrack` tells Python what is on a track (`TrackOutline`). An edit is
    no registry event, so `RegistryMirrorBinder` compares. `DeviceRenames` recognises a
    renamed device by its kind and values: nothing else identifies one.
  - `RegistryMirror.onTrackVolume` tells it where a fader is when the project does not say
    so (issue #722). `PhiEngine` offers every fader to the binder on its telemetry tick,
    and at once when a state recalls one, before the state's script. The binder passes on
    what is news to Python. A volume that came from code is not: Python may be further on
    in a fade.
  - Completion: `PhiTrackCompletion`. `phi_track_members_drift_test.dart` compares its
    tables, the library's and `DeviceNames.reserved`.
  - `python/tests/test_track.py` checks what the library sends, and the
    `track_live_code` integration test publishes the same over the real bus.
- **Loading the `phi` library** (issue #718) — `python/phi/__init__.py` is an asset of
  the app. The bundled engine has no Python yet, so for now the app loads nothing.
  - `PhiEngine` calls `LiveCodeLibrary.load` on each new interpreter: in `start` and in
    `_restartAudioSession`, before the first sync. `LibraryCodeEvaluator` does it, around
    the `RealCodeEvaluator`. What is evaluated while the asset is read waits and runs
    after it, in order.
  - `PhiLibraryScript` (`lib/domain/code/`) is the script. If the library fails, that is
    one error. The script then leaves stand-ins, so that the `_sync_*` calls do nothing
    and `track`, `clip` and the rest say why they do not work.
  - `live_code_library_engine_test.dart` runs it in a real engine and is skipped when
    that has no Python. Point `YSE_DLL_PATH` at one that has.
- **Tracks surface** (issue #688, epic #680, design `docs/design/tracks.md` §7) —
  `lib/surfaces/tracks/`, last in the rail while the old Racks, MIDI and Mix surfaces
  still run (§14). `TracksLayout` holds the header, the columns, and two collapsible
  areas: `TracksBrowserArea`, with the browser (#692), and `TracksDetailArea`, with
  the clip editor (#690) and the device line (#691).
  - `TracksController` (`lib/engine/state/tracks/`) runs every edit through the
    surface's `UndoScope`. The shell owns it and rebinds it on New and Open. A drag is
    live until it ends, then one step.
  - `TrackCommands` (`lib/domain/tracks/edit/`) builds the commands: add, rename,
    duplicate, delete with the sends to it, move, and the strip settings and sends.
    A taken name gets a number.
  - `TrackNodeColumns` and `TrackGroupFrame` draw the tree, `ColumnFrame` is the shape
    of every column. A `TrackDropTarget` turns the half under the pointer into a
    `TrackDropSpot`. `SideDropTarget` and `DragGrip` are the shared halves of
    dragging columns and devices.
  - `TracksController.selected` is the selected `TrackStrip`. It outlives a rename or
    a move.
  - Master is not a track: its fader sets `SessionState.masterVolume`, which the
    manifest saves. It is not undoable.
  - `MinSizeViewport` scrolls in a pane that is too small. `PhiSelect` opens upwards
    when there is no room below.
- **Clip slots** (issue #689, design §5–§7) — `lib/surfaces/tracks/slots/`.
  `SlotGrid` makes the slots of all columns one grid: the keys
  (`TracksShortcutHints`), and through `SlotGridScope` the shared focus, hover and
  scroll offset (`LinkedScrollControllers`).
  - A part of the surface that takes the focus on pointer down does it with
    `PressFocus.requestAfterPress`, or the pane around it gets the focus (#741).
  - `TrackSlots` is a track's column of `SlotCellView`s. Each is a `ClipSlot` or an
    `EmptySlot`, and the drop target of a `SlotDrag`, which reads `Ctrl` and `Alt`
    when it is let go (`SlotGesture`).
  - `TrackStatusRow` shows the `TrackPlayer`: what plays, where, and what is next.
    `MasterColumn` has the launch buttons of the rows and *stop all*.
  - `TracksController` runs the slot edits and holds the `selectedCell`, a row that
    may be empty. `selectedSlot` is the slot in it.
  - Renaming a clip here also moves its open `ClipSession` on the MIDI surface
    (`Workstation._followClipChanges`), until #697.
- **Clip editor of a slot** (issue #690, design §7) — `lib/surfaces/tracks/clip/`.
  `ClipDetail` shows the clip in the `selectedCell`: `SlotSettings` at the left, and
  the piano roll of the MIDI surface (`ClipNotesView`, `ClipLengthRow`).
  `TracksController.detail` says whether the detail area shows this or the devices.
  - The roll edits a `NoteEditor` (`lib/domain/midi/`), which holds the selection and
    all note edits. `ClipEditor` is the one with its own undo stack, for a
    `ClipSession`. `RegistryClipEditor` turns each edit into an `EditClipCommand` in
    the surface's `UndoScope`. Other slots and the players follow the registry.
  - Copied notes are on a `NoteClipboard` (issue #724). `EngineMidiController` has the
    one that the editors of both surfaces share. `NoteEditor.paste` works out where
    the notes go.
  - `TracksController.clipEditor` stays the same object while the same clip is
    selected, so the view keeps its zoom from one ghost to the next.
  - `SlotPreview` (`lib/domain/tracks/`) gives the dim notes: a `ClipInterpreter`
    whose result is put back on the beats of the clip.
  - `ClipFiles` imports and exports MIDI files. `SlotGrid` finds the slot that a
    file is dropped on by a hit test (`MidiFileDropTarget`).
  - An edit here also goes to the clip's open `ClipSession` on the MIDI surface
    (`ClipLibraryController.followEdit`), until #697.
- **Device line** (issue #691, design §4, §7) — `lib/surfaces/tracks/devices/`.
  `DeviceLineView` shows the sections of the selected strip (`DeviceSectionView`),
  each a row of `DeviceCards`. A `MidiRackView` stacks `RackChainView`s, which hold
  `DeviceCards` again, so racks nest.
  - `DeviceCatalog` (`lib/domain/tracks/devices/`) lists what each section can add
    and what the kinds are called. `DeviceParameters` picks the editor of a device.
  - The editors are shared with the old surfaces: they take a value and an
    `onChanged`. `SynthEditor` and `FxEditor` are in `lib/surfaces/racks/editors/`,
    `TransformParamEditor` is in `lib/surfaces/midi/`, where
    `TransformParamDialog` wraps it.
  - `DeviceTools` carries what devices need from outside the track: file import,
    FM banks, live-coded transforms, states and variables.
  - Typing in a field journals every keystroke, and `UndoScope.amend` joins them
    into one undo step.
- **Browser** (issue #692, design §7) — `lib/surfaces/tracks/browser/`.
  `TracksBrowser` lists the clips, devices, presets and patches, each in a section of
  `BrowserRow`s. `BrowserModel` holds the search text and which headings are closed.
  - `TracksController.library` is a `TracksLibrary`: the clips and presets, how many
    slots use a clip, which clips are unused, and the edits that organise them
    (`LibraryCommands`: group, rename, move, delete).
  - A row drags a `ClipDrag` or a `NewDeviceDrag`. `SlotCellView` and `ClipDropTarget`
    take a clip. `NewDeviceDropTarget` takes a device on columns, on the device line
    and beside the tracks; `DeviceDropTarget` takes it between two devices.
    `NewDeviceDrop` says what a drop does, and `PatchMovePrompt` asks before a patch
    leaves another place.
  - `save` on a `DeviceCard` sends a `PresetSaved` notification up to `TracksLayout`,
    which opens the browser to name the preset.
  - Moving, renaming and deleting clips here also reaches the open `ClipSession`s on
    the MIDI surface (`Workstation._followClipChanges`), until #697.
- **Recording on a track** (issue #693, design §8). The old arm, record and count-in
  of the Racks and MIDI surfaces run next to this until #697.
  - `LiveTracks` listens to the MIDI input. `LiveTracks.input` is a `TrackInput`: the
    armed track, and which keys it holds. Change it with `LiveTracks.arm`. The notes go
    through `TrackNotes`, as those from live code do. `NotePreview` plays a note for a
    moment.
  - `LiveTracks.recorder` is a `TrackRecorder`. It follows the `TrackDeck` of one slot
    and feeds a `SlotTake` (`lib/domain/tracks/record/`), which makes the notes. Each
    pass goes to a `TakeWriter`: `TracksController` writes it with
    `SlotCommands.addNotes`, one undo step.
  - What is not written yet is laid over the clip by `TrackPlayers.withTake`, so the
    next repeat has it. A clip that grows would make the deck jump, so
    `TrackDeck.moveStart` first moves the start to the current repeat.
  - On a frame `LiveTracks` runs first the players and then the recorder. Only that and
    the recorder's own calls write to the project, never a listener of the players.
  - `LiveTracks.suspend` ends the recording before an audio restart. The shell ends it
    before it asks about unsaved changes (`ProjectActions.onLeaving`).
  - `LiveTracks.clickGuide` is a `ClickGuide`: the clock, metre and bar 1 of the armed
    track's domain. `MetronomeController.guide` clicks along with it.
  - Tests: `slot_take_test.dart`, `track_recording_test.dart` on fakes, the growing clip
    in `engine_tracks_playback_engine_test.dart`, and the `tracks_recording`
    integration test.
- **Patches on tracks** (issue #694, design §11).
  - *As a source:* `PatchPayload.placement` can name a `track.`, and
    `PhiEngine.patchBusOptions` lists the tracks above the old mix. A placement is not
    a registry reference, so `MoveTrackCommand` (`lib/domain/tracks/edit/`) moves the
    track and then updates the patches. `LiveTracks.sourceChannelIdAt` still knows the
    old address in between, so a running patch plays on.
  - *As an effect:* `PatchEffects` (`lib/domain/tracks/edit/`) finds where a patch is
    an effect, on tracks and among the old Mix inserts, and builds the commands that
    take it out. `DeviceCommands.addDevice` and `insertPreset` use it, so adding a
    patch moves it in one undo step. `PhiEngine.addChannelInsert` does the same the
    other way round. The surfaces ask first.
  - The engine never runs a patch twice, also when an undo brings a device back: the
    old mix wins, then the first track.
  - `PatchTree` (`lib/domain/patcher/`) lists the `patch.` entities with their
    payloads. `PatchEffectParameters` is the body of the device.
- Unit + widget + integration tests; CI on GitHub Actions (SonarCloud scan
  switched off for now, issue #447)

## Surfaces

| Surface  | Status   | Folder                          |
|----------|----------|---------------------------------|
| Scene    | picking  | `lib/surfaces/scene/`           |
| Patcher  | editor   | `lib/surfaces/patcher/`         |
| Code     | scaffold | `lib/surfaces/code/`            |
| State    | scaffold | `lib/surfaces/state/`           |
| MIDI     | editor   | `lib/surfaces/midi/`            |
| Racks    | shell    | `lib/surfaces/racks/`           |
| Mix      | impl     | `lib/surfaces/mix/`             |
| Tracks   | clips    | `lib/surfaces/tracks/`          |

## Where things live

- **Design source-of-truth:** `design system/colors_and_type.css` — the
  Dart tokens under `lib/design/tokens/` are derived. Hand-maintained for now.
- **The `phi` live-coding library:** `python/phi/` — pure Python source shipped
  in the repo (issue #230, design `docs/design/live-coding.md` §3), with its
  `unittest` suite + fake `yse` bus under `python/tests/`. Not Dart, not under
  `lib/`; run inside `flutter test` via `test/engine/python/phi_library_test.dart`.
  The app bundles it as an asset (issue #718).
- **Bundled fonts:** `assets/fonts/` — JetBrains Mono and Instrument Sans
  (400–700) and Rubik Glitch, each beside its `OFL.txt`, declared under
  `fonts:` in `pubspec.yaml` (issue #657). `PhiType` names the families as
  plain `TextStyle`s: no runtime fetch (the `google_fonts` package is gone), so
  the app has its faces offline from the first frame and a node box measured
  into the model is measured in the face it renders in. `flutter test` disables
  asset fonts, so unit/widget tests keep measuring in the FlutterTest font;
  `integration_test/bundled_fonts_test.dart` checks the real app resolves them.
- **Bundled patcher tutorials:** `assets/tutorials/patcher/` — `index.json`
  (type → slug) plus one `<slug>.phitut.json` per tutorial (issue #489). Add a
  tutorial by exporting a patch ("Export Patch as Tutorial…"), dropping the
  file here and adding its types to the index;
  `test/engine/patcher_tutorial_assets_engine_test.dart` checks it parses.
- **User documentation:** `docs/user/` (issue #486) — Markdown for
  performers: `README.md` (index + notation), `getting-started.md`,
  `workstation.md`, `surfaces.md`, `patcher.md`, `keyboard-shortcuts.md`. The
  shortcut page's tables are the `ShortcutCatalog` rendered as Markdown;
  `test/shell/shortcuts/keyboard_shortcuts_doc_drift_test.dart` fails (and
  prints the replacement table) when the code and the page disagree.
- **Design previews:** `design system/preview/*.html` and
  `design system/ui_kits/phi-workstation/*.jsx` — open these when sketching
  new surfaces in Flutter.
- **Flutter pin:** `.fvmrc` (see "Toolchain" above).
- **CI:** `.github/workflows/ci.yaml` (analyze + test + coverage; a Linux
  release build on every PR/push that asserts `libyse.so` in `bundle/lib/`; the
  Windows build is gated to `main`), `.github/workflows/integration.yaml` (the
  `integration_test/` suite on windows-latest — nightly on `develop`, on every
  release PR into `main`, and on manual dispatch).
- **Integration test driver:** `tool/run_integration_tests.ps1` — runs each
  `integration_test/*.dart` and `integration_test/native_windows/*_test.dart` as
  its own `flutter test` invocation (a single folder-wide run under-reports on
  Windows), with `-Shard`/`-Of` sharding, `-Filter` over file names and
  `-Name` for one test (`--plain-name`). Used both locally and by
  `integration.yaml`, whose dispatch takes `filter` and `name` and runs a
  narrowed dispatch as one job (#595).
- **Native windows in integration tests:** `integration_test/native_windows/`
  has its own `flutter_test_config.dart`, which installs
  `NativeWindowsTestBinding` before the entry point creates the stock binding.
  A `WindowController` made there is a real window over the engine, not
  flutter_test's stand-in (#297, flutter/flutter#195919).
  `LinuxWindowPixels` reads back what such a window shows on the display, and
  `NativeKeyboard` types into it with real keys (#557, #558). On Linux, expect a
  window's first frame at 1x1. On Windows, hold the Scene still while a window
  opens (#559). If a file there fails with `0 tests passed. No tests were
  found.`, the app died: `flutter test` drops its stderr and exit code, so build
  the file with `flutter build windows --debug -t <file>` and run `phi.exe`
  directly.
- **SonarCloud:** project key `yvanvds_phi`, organization `yvanvds`
  (`sonar-project.properties`); the CI scan is off for now (issue #447).
- **Issue templates:** `.github/ISSUE_TEMPLATE/`. Labels: see
  [CLAUDE.md](../CLAUDE.md).
- **Architecture decision records:** this `docs/` folder —
  [timing-architecture.md](timing-architecture.md) (engine-owned clock &
  dispatch, domain clocks, playable tempo).

## How to start work on something

1. Read this file.
2. Read or update the relevant GitHub issue.
3. Branch from `main` as `<issue-number>-<short-slug>`.
4. Tests first where sensible (pure logic, FFI bridge code, end-to-end).
5. Open a PR; merge once CI is green.
6. If this PR changed the architecture, layout, or stack, update this file.
