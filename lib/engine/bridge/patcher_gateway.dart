import 'dart:ui';

import '../../domain/patcher/display/patch_grid_meter_reading.dart';
import '../../domain/patcher/display/patch_meter_reading.dart';
import '../../domain/patcher/display/patch_plot_frame.dart';
import '../../domain/patcher/display/patch_scope_trace.dart';
import '../../domain/patcher/display/patch_signal_number_reading.dart';
import '../../domain/patcher/display/patch_spectrum_frame.dart';
import '../../domain/patcher/display/patch_waveform_view.dart';
import 'patch_clock.dart';
import 'patch_connect_result.dart';
import 'patch_file_scope.dart';
import 'patch_object_descriptor.dart';
import 'patcher_graph_snapshot.dart';
import 'patcher_node_snapshot.dart';

/// Abstract port over `package:yse`'s `Patcher` + `Sound.fromPatcher`.
///
/// `PatcherController` depends on this interface, not on `package:yse`
/// directly, so tests can swap in a fake and the production code is the
/// only place the FFI surface is touched. See `real_patcher_gateway.dart`
/// for the production implementation.
///
/// **Multi-instance.** One engine `Patcher` is created per open `patch.`
/// entity (design `docs/design/patcher.md` §8). Every op is keyed by the
/// [int] instance id [createInstance] hands out, so ops on one instance
/// never touch another. Object handle ids are only unique *within* their
/// instance — always pass the instance that minted a handle.
abstract interface class PatcherGateway {
  // ─── instance lifecycle ──────────────────────────────────────────────

  /// Create a native patcher instance and return the id that keys every
  /// subsequent op.
  ///
  /// Every patch, a tutorial included, has two audio channels, left and right:
  /// its `~dac` has two inlets and its `~adc` two signal outlets (issue #710).
  ///
  /// [name] is the **engine-direct bus name** the instance registers under —
  /// the kind-stripped `patch.` entity address (e.g. `fx.swirl` for
  /// `patch.fx.swirl`), so it is reachable at `patcher.<name>.<slot>` and the
  /// live-coding `patch.<name>.send(slot, v)` verb lands on it engine-side with
  /// no host round-trip (issue #318, design `docs/design/patcher.md`). The empty
  /// string (the default) creates an **anonymous** instance that is not
  /// bus-addressable.
  ///
  /// [files] picks the folder the files the patch reads and writes live in
  /// (issue #566): [PatchFileScope.project] (the default) follows [fileFolder],
  /// [PatchFileScope.scratch] — a tutorial — uses a scratch folder outside every
  /// project.
  int createInstance({
    String name = '',
    PatchFileScope files = PatchFileScope.project,
  });

  // ─── patch files (issue #566) ────────────────────────────────────────

  /// The folder the files of every [PatchFileScope.project] instance live in —
  /// the open project's `files/` folder — or `null` when no saved project is
  /// open.
  ///
  /// Every file such a patch reads or writes (a `.coll`'s `write cues.txt`, a
  /// `~buffer`'s sound file) resolves inside this folder; a name that is
  /// absolute or climbs out with `..` is refused, with a line in the engine
  /// log. A write creates the folder, and any subfolder the name has. `null`
  /// leaves the engine's own rules: a relative name resolves against the
  /// working directory, and a write must stay inside it.
  ///
  /// Setting it applies at once to every open instance and to every later
  /// one, including the instances rebuilt after an audio-session restart. One
  /// exception: an instance with file requests in flight keeps its old folder
  /// until the next turn of the event loop. A project switch moves the folder
  /// and then closes the old project's patches in one turn, so what they were
  /// still writing lands in their own project (issue #611).
  String? get fileFolder;
  set fileFolder(String? folder);

  /// The folder the files of instance [instanceId] live in: [fileFolder] for a
  /// [PatchFileScope.project] instance, the scratch folder for a
  /// [PatchFileScope.scratch] one. `null` when that folder is unset (a project
  /// that was never saved) or the instance is unknown.
  ///
  /// A file put here, named relative to it, is one the patch finds by that
  /// name now and when it is opened again (issue #654).
  String? fileFolderOf(int instanceId);

  /// The longest [createInstance] `name` the engine accepts, in characters.
  ///
  /// A longer name cannot be registered on the engine-direct bus, so the
  /// instance opens **anonymous** instead (it still sounds, but nothing reaches
  /// it at `patcher.<name>.<slot>`). Project addresses may exceed this — a name
  /// segment alone may be 64 characters — so callers check against it and
  /// surface the unreachable patch rather than let it go silent (issue #452).
  int get maxInstanceNameLength;

  /// Give the open instance [instanceId] another bus name, by the rules of
  /// [createInstance]: an empty or too long one makes it anonymous.
  ///
  /// The instance stays the same one. It plays on without a gap, its objects
  /// keep their handles and everything they hold, and effects made from it stay
  /// valid (issue #731). The contents of its named `.coll`, `.dict` and `.array`
  /// objects come along. A named `.value` goes back to its initial value: the
  /// engine has no way to read or set one from outside.
  void renameInstance(int instanceId, String name);

  /// Close one instance. Its [Sound] stops and the id is gone at once; the
  /// native patcher follows as soon as the file requests the patch already
  /// made are finished, so a `write` sent just before still reaches the disk
  /// (issue #611). Without any it goes in this call. The wait runs in the
  /// background and is bounded. No-op for an unknown id.
  ///
  /// A patch that was sounding goes once the audio thread has let go of it, a
  /// few callbacks later. [createInstance] waits for that, so a patch opened
  /// next never takes over its named contents (issue #675).
  void disposeInstance(int instanceId);

  /// How many file requests are not finished yet, over the open instances and
  /// the ones still closing. At 0, [disposeAll] loses no file.
  int get fileRequestsInFlight;

  /// Close every instance the way [disposeInstance] does. Returns a future
  /// that completes once the last one is gone, instances closed earlier
  /// included, or null when nothing is in flight and all of them are gone
  /// already. The engine session must stay open until then: closing it loses
  /// the files still being written.
  Future<void>? closeAll();

  /// Dispose every instance now, the ones still closing included. Loses the
  /// file requests that are not finished; [closeAll] waits for them.
  void disposeAll();

  // ─── object lifecycle ────────────────────────────────────────────────

  /// Add an object of [type] (one of `package:yse`'s `Obj.*` constants) to
  /// [instanceId]. Returns the native handle id assigned by that patcher.
  int createObject(int instanceId, String type, {String args = ''});

  /// Remove a previously-created object. No-op for an unknown id.
  ///
  /// Deleting a subpatch (a `patcher` object) deletes everything inside it
  /// too, transitively — so delete the contents first when their handles are
  /// still wanted afterwards.
  void deleteObject(int instanceId, int handleId);

  // ─── subpatches (issue #481) ─────────────────────────────────────────

  /// Put [handleId] inside the subpatch [containerHandleId] (a `patcher`
  /// object of the same instance), or back at the top level when it is null.
  ///
  /// Containment is addressing, not storage: the object stays in the same flat
  /// native graph, and no connection changes. A subpatch's pins are the
  /// `.inlet` / `~inlet` / `.outlet` / `~outlet` objects directly inside it,
  /// numbered by their argument, so moving a boundary object in or out
  /// reshapes the box ([inspect] reports the new pin counts). Throws when the
  /// engine refuses the move (not a container, or a cycle).
  void setContainer(int instanceId, int handleId, int? containerHandleId);

  // ─── topology ────────────────────────────────────────────────────────

  /// Connect [fromHandleId]'s [outlet] to [toHandleId]'s [inlet]. Returns what
  /// the engine made of it (issue #666).
  ///
  /// The engine has the last word on a cable (issue #484): since libYSE 3.2 it
  /// refuses one that would close a signal loop, a `~tapin`'s link into
  /// anything but a `~tapout`'s left inlet, and a cord across a `~poly` or
  /// `~pfft` boundary. A caller that draws the cable must not draw one the
  /// engine does not hold ([PatchConnectResult.isWired]). It does hold a
  /// [PatchConnectResult.duplicate].
  PatchConnectResult connect(
    int instanceId, {
    required int fromHandleId,
    required int outlet,
    required int toHandleId,
    required int inlet,
  });

  /// Remove a connection previously made with [connect].
  void disconnect(
    int instanceId, {
    required int fromHandleId,
    required int outlet,
    required int toHandleId,
    required int inlet,
  });

  /// Inspect a node's port topology (counts + audio/control kinds).
  ///
  /// For a subpatch (a `patcher` object) these are the pins its boundary
  /// objects give it, not the object's own (it has none): one inlet past the
  /// highest `.inlet` / `~inlet` index directly inside it, an audio kind where
  /// a `~inlet` claims the pin, and likewise for the outlets.
  PatcherNodeSnapshot inspect(int instanceId, int handleId);

  /// Enumerate the whole live graph of [instanceId] — every object (its handle
  /// id, type, args, stored position, and port topology) and every connection.
  ///
  /// The seam that lets the editor **rebuild its canvas from a reloaded dump**
  /// (issue #308): after the reconciler `parseJson`s a patch's dump into a fresh
  /// native instance, the object handles, types, args and positions are all in
  /// the engine (positions ride in GUI properties) but the editor's Dart-side
  /// mirror is empty — this call reads them back so the mirror can be
  /// reconstructed. Returns [PatcherGraphSnapshot.empty] for an empty patcher.
  PatcherGraphSnapshot enumerate(int instanceId);

  // ─── canvas state, persisted to native via GUI properties ────────────

  /// Persist a node's `(x, y)` to the native object's GUI properties so a
  /// `dumpJson` round-trip preserves layout.
  void setNodePosition(int instanceId, int handleId, Offset position);

  /// Read back the position previously written by [setNodePosition].
  /// Returns null if either coordinate is missing or malformed.
  Offset? getNodePosition(int instanceId, int handleId);

  /// Write one decoration GUI property ([key] → [value]) on the native object
  /// — editor state saved with the patch by `dumpJson` and restored by
  /// `parseJson`, opaque to the engine (a note's wrap width, issue #488; the
  /// keys are `PatchGuiProperty`'s). An empty [value] reads back as unset.
  void setGuiProperty(int instanceId, int handleId, String key, String value);

  /// Read back a GUI property written by [setGuiProperty] — the empty string
  /// when it was never set or the handle is unknown.
  String guiProperty(int instanceId, int handleId, String key);

  // ─── data flow (live GUI bodies) ─────────────────────────────────────

  /// Drop a float into [inlet] of [handleId]. Used by control-node bodies
  /// (`.slider`, `.f`, …) to push their value into the graph.
  void sendFloat(int instanceId, int handleId, int inlet, double value);

  /// Drop an integer into [inlet] of [handleId]. Used by control-node bodies
  /// whose engine object registers an **int** handler on the inlet but no
  /// float one — `.t` (gToggle) is the canonical case. The engine's inlet
  /// dispatch never coerces: a float sent at an int-only inlet is silently
  /// dropped, so pushing a toggle's state as a float reached nothing at all
  /// (issue #439).
  void sendInt(int instanceId, int handleId, int inlet, int value);

  /// Bang [inlet] of [handleId]. Used by control-node bodies (`.b`,
  /// message) to fire their trigger into the graph.
  void sendBang(int instanceId, int handleId, int inlet);

  /// The object's live GUI display value (yse's `guiValue`) — what a control
  /// body renders (a slider's position, a number's value, a toggle's on/off).
  /// The empty string for an object that has no display value or an unknown
  /// handle.
  String guiValue(int instanceId, int handleId);

  /// Send a list — a whitespace-separated token string such as `0.2 0.8` — to
  /// [inlet] of [handleId] (yse's `sendList`). A list sets a multi-value
  /// control's whole state (`.rslider`, `.multislider`) or replaces a `.l`'s
  /// stored list (issue #469).
  void sendList(int instanceId, int handleId, int inlet, String list);

  /// Send a **selector message** — a symbol, optionally followed by
  /// arguments: `inc`, `store 3`, `clear`, `set 2 0.5` — to [inlet] of
  /// [handleId]. The engine dispatches a list whose first token is a symbol by
  /// that selector, so this rides the same native list call as [sendList];
  /// it is its own verb so a body names what it means (issue #469).
  void sendMessage(int instanceId, int handleId, int inlet, String message);

  // ─── GUI value protocol (multi-cell controls, issue #469) ────────────
  //
  // Every libYSE GUI control keeps its live state as a list of **cells**: one
  // for a scalar control (`.slider`, `.i`), two for `.rslider`, one per bar of
  // a `.multislider`, 128 for a `.kslider`. A cell is not always one token
  // (a `.function` cell is `<x> <y> <curve>`).
  //
  // **One read form per object per frame.** Poll either [guiValue] (the
  // coherent snapshot of every cell, space-separated) or the per-cell reads
  // ([guiValueCount] + [guiValueAt]) — never both: some reads are destructive
  // (`.b` reports a pending press and clears it), and per-cell reads are not
  // atomic across cells. `NodeDescriptor.guiValueRead` says which form a body
  // uses, and `PatcherController.refreshGuiValues` honours it.

  /// How many cells [handleId]'s GUI state has — 1 for a scalar control and
  /// for an object with no GUI state (its one cell is empty), the bank size of
  /// a `.multislider`, and so on. 0 for an unknown handle.
  int guiValueCount(int instanceId, int handleId);

  /// Cell [index] of [handleId]'s GUI state, or `''` for an index at or past
  /// [guiValueCount], a negative index, or an unknown handle. Cell 0 of a
  /// scalar control equals its [guiValue].
  String guiValueAt(int instanceId, int handleId, int index);

  /// Whether [handleId] accepts its own GUI state back on inlet 0 — what
  /// [restoreGuiValue] and [setGuiValueAt] need. `false` for `.b` (a press is
  /// an event, not a state), `.m`, `.l`, non-GUI objects and unknown handles.
  bool guiValueIsSettable(int instanceId, int handleId);

  /// Put back a whole GUI state previously read from [guiValue]. It travels as
  /// an ordinary list on inlet 0, so it passes the object's own clamps and may
  /// emit on its outlets like any other input. Returns whether it was sent:
  /// `false` (and nothing is sent) when the object is not
  /// [guiValueIsSettable] or the handle is unknown.
  bool restoreGuiValue(int instanceId, int handleId, String state);

  /// Write one cell: `set <index> <value>` on inlet 0 (a `.textedit`, whose
  /// single cell is free text, takes [value] as its whole state). Returns
  /// whether it was sent: `false` (and nothing is sent) when the object is not
  /// [guiValueIsSettable], [index] is outside `0 <= index < guiValueCount`, or
  /// the handle is unknown.
  bool setGuiValueAt(int instanceId, int handleId, int index, String value);

  // ─── display objects (issue #571) ────────────────────────────────────
  //
  // Typed reads of the objects that measure or hold data for the host to draw
  // (yse 0.3.0's `PHandle.read*`). Each is **one** engine read of the GUI
  // value, decoded whole, so every field of a result comes from the same trace
  // or frame — the display objects' read form (`GuiValueRead.display`), polled
  // instead of [guiValue], never beside it. Each answers null for an unknown
  // handle or an object of another type.

  /// The level, held peak and clip of a `~meter`, as amplitudes.
  PatchMeterReading? readMeter(int instanceId, int handleId);

  /// The reading, held peak and clip of a `~levelmeter`, in dB against its
  /// offset (-200 for silence).
  PatchMeterReading? readLevelMeter(int instanceId, int handleId);

  /// Every cell's brightness and mute state of a `~gridmeter`.
  PatchGridMeterReading? readGridMeter(int instanceId, int handleId);

  /// The number a `~number` shows and its display mode.
  PatchSignalNumberReading? readSignalNumber(int instanceId, int handleId);

  /// The newest finished trace of a `~scope` — [PatchScopeTrace.isEmpty]
  /// before its first. Its trace number tells a poll it has drawn it already.
  PatchScopeTrace? readScope(int instanceId, int handleId);

  /// The newest frame of a `~spectroscope` — [PatchSpectrumFrame.isEmpty]
  /// before its first.
  PatchSpectrumFrame? readSpectrum(int instanceId, int handleId);

  /// The newest frame of a `~plot`: every subplot's axes and values.
  PatchPlotFrame? readPlot(int instanceId, int handleId);

  /// The engine's session sample rate in Hz, 0 before it is up — the rate a
  /// `~filtergraph`'s or a `~zplane`'s coefficients are at, so an editor
  /// knows which frequency each part of the response curve is (issue #485).
  double get sampleRate;

  /// The view of a `~waveform` and the samples of the part it shows, as
  /// [PatchWaveformView.columns] minimum/maximum pairs read from its buffer.
  /// The columns are read again only when the part shown or the buffer has
  /// changed since the last read of this object, so polling an idle view — or
  /// one whose selection is being dragged — is cheap.
  PatchWaveformView? readWaveform(int instanceId, int handleId);

  // ─── creation parameters (the metadata-driven params dialog) ─────────

  /// Reconfigure [handleId] with a new whitespace-joined creation-argument
  /// string (yse's `setParams`) — the params dialog applies documented
  /// creation parameters this way (design `docs/design/patcher.md` §7).
  void setParams(int instanceId, int handleId, String args);

  // ─── control I/O (the live-code seam) ────────────────────────────────

  /// Send a bang to the named `.r` receiver in [instanceId]. Returns
  /// whether such a receiver exists.
  bool passBang(int instanceId, String to);

  /// Send an integer to a named receiver. Returns whether it exists.
  bool passInt(int instanceId, int value, String to);

  /// Send a float to a named receiver. Returns whether it exists.
  bool passFloat(int instanceId, double value, String to);

  /// Send a string to a named receiver. Returns whether it exists.
  bool passString(int instanceId, String value, String to);

  // ─── source placement ────────────────────────────────────────────────

  /// Mount [instanceId]'s output as a [Sound] on the mix bus identified by
  /// [busChannelId] (the opaque id `YseGateway.createChannel` hands out;
  /// `null` routes to the master bus) so audio is heard — any bus, not just
  /// master. Idempotent per bus: re-calling with a *different* bus unmounts
  /// and re-mounts, so a placement change follows.
  ///
  /// The left `~dac` inlet plays on the left output and the right inlet on the
  /// right, each at `√½` of its level times [volume]. So a signal wired to both
  /// plays as loud as any other centred mono sound (issue #710).
  void mountAsSource(int instanceId, {int? busChannelId, double volume = 1.0});

  /// Remove [instanceId]'s mounted [Sound], if any. No-op when unmounted.
  void unmountSource(int instanceId);

  // ─── persistence ─────────────────────────────────────────────────────

  String dumpJson(int instanceId);

  /// Replace [instanceId]'s graph with the dump in [content]. Returns how many
  /// of the dump's cables the engine did not restore (issue #484): libYSE
  /// drops a saved cable it would refuse to connect (one that closes a signal
  /// loop, above all) and logs the drop, so a caller that loads a user's patch
  /// says so instead of losing the cable silently.
  int parseJson(int instanceId, String content);

  /// What [handleId]'s object saves beyond its arguments — the `state` its
  /// record in [dumpJson] carries (libYSE's `DumpState`), decoded — or null
  /// when it saves nothing. Not a GUI value: it is read from a whole-patch
  /// dump, so a caller asks on demand (a `.preset`'s saved snapshots, a
  /// `.nodes`' layout), never once a frame.
  Map<String, Object?>? objectState(int instanceId, int handleId);

  // ─── metadata passthrough (process-wide registry) ────────────────────

  /// The engine's full object catalogue as FFI-free descriptors — the
  /// palette and reference panel read only this, in registry order. The
  /// `patcher` (subpatch) type is included since issue #481, which made a
  /// subpatch something the editor can open (it was hidden before, design §10
  /// decision 2).
  List<PatchObjectDescriptor> objectTypes();

  // ─── published clocks (issue #529) ───────────────────────────────────

  /// Create an engine domain clock named [name], running at [tempo] BPM, for
  /// patch clock objects to follow by that name. The clock is host-owned: a
  /// patch reads it and counts on it, but the engine ignores a tempo, start or
  /// stop a patch sends it (issue #681). Returns `null` when a live
  /// clock already owns [name] (the engine's first registration wins — a
  /// patch's `.transport` or `.setclock` may have made it first).
  PatchClock? publishClock(String name, {required double tempo});
}
