import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../domain/session/session_state.dart';
import '../left_rail/surface_id.dart';
import '../shell_transport.dart';
import 'command_shortcut.dart';
import 'phi_command.dart';

/// Ctrl+1 … Ctrl+8 focus the rail surfaces in rail order (design
/// `docs/design/shell-layout.md` §4, "surface focus"). Digit keys are chosen
/// deliberately for the performer's AZERTY layout: they are layout-*named*
/// logical keys, so `Ctrl+<n>` resolves the same everywhere — unlike
/// punctuation-position chords (`Ctrl+;`, `Ctrl+/`) whose physical key wanders
/// between AZERTY and QWERTY.
const List<LogicalKeyboardKey> _surfaceDigitKeys = [
  LogicalKeyboardKey.digit1,
  LogicalKeyboardKey.digit2,
  LogicalKeyboardKey.digit3,
  LogicalKeyboardKey.digit4,
  LogicalKeyboardKey.digit5,
  LogicalKeyboardKey.digit6,
  LogicalKeyboardKey.digit7,
  LogicalKeyboardKey.digit8,
];

/// Builds the shell's seed command set (design `docs/design/shell-layout.md`
/// §4): surface summon, edit (undo/redo), view (tab cycle, palette), transport,
/// projection, and — when the project stack is wired — project ops + settings.
///
/// Each command's `invoke` is the *same* callback the rail / toolbar / menu
/// already runs, so the palette is a launcher, never a second implementation.
/// The registry is the single source of truth for the app's default shortcut
/// map (issue #255): the chords that used to be hard-wired in the workstation's
/// `CallbackShortcuts` are folded in here as command [PhiCommand.shortcut]s, so
/// one table owns them and the palette shows the real chord on every row.
///
/// The project-op callbacks are nullable: they are `null` in the bare Phase-1
/// wiring (no project controller), and those commands are simply omitted.
List<PhiCommand> buildShellCommands({
  required SessionState session,
  required ShellTransport transport,
  required void Function(SurfaceId id) onSummonSurface,
  required VoidCallback onUndo,
  required VoidCallback onRedo,
  required VoidCallback onCycleTabForward,
  required VoidCallback onCycleTabBackward,
  required VoidCallback onOpenCommandPalette,
  required VoidCallback onPanic,
  VoidCallback? onToggleLogPanel,
  VoidCallback? onOpenKeyboardShortcuts,
  VoidCallback? onCopyDiagnostics,
  VoidCallback? onNewProject,
  VoidCallback? onOpenProject,
  VoidCallback? onSaveProject,
  VoidCallback? onDuplicateProject,
  VoidCallback? onRenameProject,
  VoidCallback? onOpenSettings,
  VoidCallback? onOpenPatcherTutorial,
  VoidCallback? onExportPatchTutorial,
  bool Function()? isPatcherReady,
}) {
  return [
    // Surfaces — one summon per rail identity (design §4, "surface focus/summon"),
    // each bound to Ctrl+<n> in rail order.
    for (final (index, id) in SurfaceId.values.indexed)
      PhiCommand(
        id: 'surface.${id.name}',
        title: 'Go to ${id.label}',
        category: 'Surface',
        invoke: () => onSummonSurface(id),
        shortcut: index < _surfaceDigitKeys.length
            ? CommandShortcut(_surfaceDigitKeys[index], control: true)
            : null,
      ),
    // Edit — undo/redo follow the focused surface's stack (#119). Folded in from
    // the workstation's hard-wired Ctrl+Z / Ctrl+Shift+Z bindings; redo also
    // answers the legacy Ctrl+Y as an alias so the one command owns both chords.
    PhiCommand(
      id: 'edit.undo',
      title: 'Undo',
      category: 'Edit',
      invoke: onUndo,
      shortcut: const CommandShortcut(LogicalKeyboardKey.keyZ, control: true),
    ),
    PhiCommand(
      id: 'edit.redo',
      title: 'Redo',
      category: 'Edit',
      invoke: onRedo,
      shortcut: const CommandShortcut(
        LogicalKeyboardKey.keyZ,
        control: true,
        shift: true,
        aliases: [SingleActivator(LogicalKeyboardKey.keyY, control: true)],
      ),
    ),
    // View — tab cycling in the focused pane (design §2) and the palette itself,
    // folded in from the workstation's hard-wired Ctrl+Tab / Ctrl+Shift+P
    // bindings. The palette also answers F1 as an alias.
    PhiCommand(
      id: 'view.nextTab',
      title: 'Next Tab',
      category: 'View',
      invoke: onCycleTabForward,
      shortcut: const CommandShortcut(LogicalKeyboardKey.tab, control: true),
    ),
    PhiCommand(
      id: 'view.previousTab',
      title: 'Previous Tab',
      category: 'View',
      invoke: onCycleTabBackward,
      shortcut: const CommandShortcut(
        LogicalKeyboardKey.tab,
        control: true,
        shift: true,
      ),
    ),
    PhiCommand(
      id: 'view.commandPalette',
      title: 'Command Palette…',
      category: 'View',
      invoke: onOpenCommandPalette,
      shortcut: const CommandShortcut(
        LogicalKeyboardKey.keyP,
        control: true,
        shift: true,
        aliases: [SingleActivator(LogicalKeyboardKey.f1)],
      ),
    ),
    // Keyboard shortcuts overlay (issue #487) — every global chord plus each
    // surface's local table. Ctrl+/ as asked (F1 is the palette's); `/` is a
    // punctuation key whose position wanders between layouts (on AZERTY it
    // needs Shift, so the plain chord is unreachable there), so the numpad's
    // layout-stable `/` answers too — and the palette and File menu reach it
    // on any keyboard.
    if (onOpenKeyboardShortcuts != null)
      PhiCommand(
        id: 'view.keyboardShortcuts',
        title: 'Keyboard Shortcuts',
        category: 'View',
        invoke: onOpenKeyboardShortcuts,
        shortcut: const CommandShortcut(
          LogicalKeyboardKey.slash,
          control: true,
          aliases: [
            SingleActivator(LogicalKeyboardKey.numpadDivide, control: true),
          ],
        ),
      ),
    // Transport — the same intents the toolbar's play/stop buttons drive. Their
    // enabled-predicates keep the palette honest: you can only play when stopped,
    // only stop when playing (a natural exercise of disabled-command hiding).
    PhiCommand(
      id: 'transport.play',
      title: 'Play',
      category: 'Transport',
      invoke: transport.play,
      isEnabled: () => !transport.isPlaying,
    ),
    PhiCommand(
      id: 'transport.stop',
      title: 'Stop',
      category: 'Transport',
      invoke: transport.stop,
      isEnabled: () => transport.isPlaying,
    ),
    // Panic — the one unmissable, mashable stop-everything (design
    // `docs/design/midi-recording.md` §6, issue #264): stop every clip and track,
    // all-notes-off, clear scene spawns, stop the click. Always enabled (safe to
    // run at any time — idempotent) and bound to a permanent, layout-stable
    // shortcut (F12); the status-bar button and this command share the one
    // `onPanic` code path (`PhiEngine.panic`), so the palette is a launcher, not a
    // second implementation.
    PhiCommand(
      id: 'transport.panic',
      title: 'Panic',
      category: 'Transport',
      invoke: onPanic,
      shortcut: const CommandShortcut(
        LogicalKeyboardKey.f12,
        triggerLabel: 'F12',
      ),
    ),
    PhiCommand(
      id: 'view.projection',
      title: 'Toggle Projection',
      category: 'View',
      invoke: session.toggleProjection,
    ),
    // Log panel — the bottom-drawer log (design `docs/design/diagnostics.md`
    // §4): the status-bar toggle, this palette command, and Ctrl+J all open it
    // through the one controller. `J` is a layout-*named* logical key, so the
    // chord resolves the same on the performer's AZERTY as on QWERTY. Present
    // only when the shell wires the log panel controller (always, in the app).
    if (onToggleLogPanel != null)
      PhiCommand(
        id: 'view.log',
        title: 'Toggle Log',
        category: 'View',
        invoke: onToggleLogPanel,
        shortcut: const CommandShortcut(LogicalKeyboardKey.keyJ, control: true),
      ),
    // Copy diagnostics — the report bundle (design §6, issue #272): the same
    // paste-ready block the settings DIAGNOSTICS copy button yields, one keystroke
    // away for filing an issue against yourself mid-set. Present whenever the shell
    // wires the log store (always, in the app); no default chord.
    if (onCopyDiagnostics != null)
      PhiCommand(
        id: 'app.copyDiagnostics',
        title: 'Copy Diagnostics',
        category: 'App',
        invoke: onCopyDiagnostics,
      ),
    // Project ops — present only when the project stack is wired.
    if (onNewProject != null)
      PhiCommand(
        id: 'project.new',
        title: 'New Project',
        category: 'Project',
        invoke: onNewProject,
      ),
    if (onOpenProject != null)
      PhiCommand(
        id: 'project.open',
        title: 'Open Project…',
        category: 'Project',
        invoke: onOpenProject,
      ),
    if (onSaveProject != null)
      PhiCommand(
        id: 'project.save',
        title: 'Save Project',
        category: 'Project',
        invoke: onSaveProject,
        shortcut: const CommandShortcut(LogicalKeyboardKey.keyS, control: true),
      ),
    if (onDuplicateProject != null)
      PhiCommand(
        id: 'project.duplicate',
        title: 'Duplicate Project…',
        category: 'Project',
        invoke: onDuplicateProject,
      ),
    if (onRenameProject != null)
      PhiCommand(
        id: 'project.rename',
        title: 'Rename Project…',
        category: 'Project',
        invoke: onRenameProject,
      ),
    // Patcher tutorials (issue #489) — the browser lives in the patcher
    // palette; this summons the surface and switches the palette to it.
    if (onOpenPatcherTutorial != null)
      PhiCommand(
        id: 'patcher.openTutorial',
        title: 'Open Patcher Tutorial…',
        category: 'Patcher',
        invoke: onOpenPatcherTutorial,
        isEnabled: isPatcherReady,
      ),
    // Dev-facing authoring: the open patch written in the tutorial format.
    if (onExportPatchTutorial != null)
      PhiCommand(
        id: 'patcher.exportTutorial',
        title: 'Export Patch as Tutorial…',
        category: 'Patcher',
        invoke: onExportPatchTutorial,
        isEnabled: isPatcherReady,
      ),
    if (onOpenSettings != null)
      PhiCommand(
        id: 'app.settings',
        title: 'Settings…',
        category: 'App',
        invoke: onOpenSettings,
      ),
  ];
}
