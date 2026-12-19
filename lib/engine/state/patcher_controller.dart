import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/widgets.dart';

import '../../design/widgets/patcher/patch_canvas_constants.dart';
import '../../design/widgets/patcher/patch_list_box.dart';
import '../../design/widgets/patcher/patch_note_box.dart';
import '../../design/widgets/patcher/patch_note_metrics.dart';
import '../../design/widgets/patcher/patch_object_box_metrics.dart';
import '../../domain/midi/midi_pitch.dart';
import '../../domain/patcher/display/patch_display_state.dart';
import '../../domain/patcher/file_patch_file_importer.dart';
import '../../domain/patcher/keyboard_layout.dart';
import '../../domain/patcher/patch_abstraction.dart';
import '../../domain/patcher/patch_boundary.dart';
import '../../domain/patcher/patch_cable.dart';
import '../../domain/patcher/patch_containers.dart';
import '../../domain/patcher/patch_file_importer.dart';
import '../../domain/patcher/patch_graph.dart';
import '../../domain/patcher/patch_gui_property.dart';
import '../../domain/patcher/patch_node.dart';
import '../../domain/patcher/patch_node_id.dart';
import '../../domain/patcher/patch_object_types.dart';
import '../../domain/patcher/patch_port.dart';
import '../../domain/patcher/patch_port_id.dart';
import '../../domain/patcher/patch_port_kind.dart';
import '../../domain/patcher/patch_type_name.dart';
import '../../domain/project/entity_address.dart';
import '../../domain/project/undo_scope.dart';
import '../bridge/patch_connect_result.dart';
import '../bridge/patch_object_descriptor.dart';
import '../bridge/patch_pin_compatibility.dart';
import '../bridge/patcher_gateway.dart';
import '../bridge/patcher_node_snapshot.dart';
import 'gui_value_read.dart';
import 'node_type_registry.dart';
import 'patch_clipboard.dart';
import 'patch_clipboard_cable.dart';
import 'patch_clipboard_data.dart';
import 'patch_encapsulate_result.dart';
import 'patch_node_spec.dart';
import 'patcher_commands/connect_cable_command.dart';
import 'patcher_commands/create_patch_object_command.dart';
import 'patcher_commands/deencapsulate_patch_subpatches_command.dart';
import 'patcher_commands/delete_cable_command.dart';
import 'patcher_commands/delete_patch_nodes_command.dart';
import 'patcher_commands/duplicate_patch_selection_command.dart';
import 'patcher_commands/encapsulate_patch_selection_command.dart';
import 'patcher_commands/move_patch_nodes_command.dart';
import 'patcher_commands/paste_patch_clipboard_command.dart';
import 'patcher_commands/reroute_cable_command.dart';
import 'patcher_commands/retype_patch_object_command.dart';
import 'patcher_commands/set_patch_gui_properties_command.dart';
import 'patcher_commands/set_patch_gui_property_command.dart';
import 'patcher_commands/set_patch_params_command.dart';

/// Engine-side mediator between user gestures and the native patcher.
///
/// Owns the [PatchGraph] (Dart-side canvas state) and the
/// [TransformationController] for pan/zoom. Every mutation routes through
/// the [PatcherGateway] first, then updates the graph — so the Dart model
/// only contains nodes the native patcher has accepted.
///
/// Canvas gestures (body drag, connect, delete, duplicate) are journaled onto
/// a per-surface [undoScope] as `ProjectCommand`s, so Ctrl+Z/Y walk them in
/// human-sized steps (design `docs/design/patcher.md` §6). A node's stable
/// [PatchNodeId] is decoupled from its (churning) native handle by
/// [_nativeByNode], so a delete can be undone — the object comes back under a
/// *fresh* native handle but the **same** logical id, keeping cables and any
/// lower undo commands that named it valid.
///
/// One controller drives one gateway instance (one open `patch.` entity,
/// design §8): it keys every gateway call by its [instanceId], so a second
/// controller's patcher stays untouched.
///
/// Two ways to obtain the instance. The default constructor **creates** a fresh
/// native patcher and owns it — [dispose] tears it down. [PatcherController.bound]
/// instead **binds** to an instance minted elsewhere (the [PatchReconciler]'s
/// per-entity patcher, issue #224): the editor edits that live instance without
/// owning it, so [dispose] leaves the native patcher to the reconciler that
/// created it.
class PatcherController {
  PatcherController(
    this._gateway, {
    int mainOutputs = 2,
    String name = '',
    PatchClipboard? clipboard,
    PatchFileImporter Function(String folder)? fileImporter,
  }) : instanceId = _gateway.createInstance(
         mainOutputs: mainOutputs,
         name: name,
       ),
       clipboard = clipboard ?? PatchClipboard(),
       _fileImporter = fileImporter ?? FilePatchFileImporter.new,
       _ownsInstance = true;

  /// Bind an editor to an already-created gateway [instanceId] (the reconciler's
  /// per-entity patcher). The controller drives edits on it but does **not** own
  /// it: [dispose] frees only the Dart-side resources, leaving the native patcher
  /// to whoever minted the instance.
  PatcherController.bound(
    this._gateway, {
    required this.instanceId,
    PatchClipboard? clipboard,
    PatchFileImporter Function(String folder)? fileImporter,
  }) : clipboard = clipboard ?? PatchClipboard(),
       _fileImporter = fileImporter ?? FilePatchFileImporter.new,
       _ownsInstance = false;

  final PatcherGateway _gateway;

  /// The copy buffer `Ctrl+C` fills and `Ctrl+V` pastes from (issue #435).
  /// Injected by whoever minted this editor — [PatchLibraryController] hands
  /// every bound editor the *same* instance, so a fragment copied in one patch
  /// pastes into another; a standalone controller defaults to its own.
  final PatchClipboard clipboard;

  /// This controller's gateway instance — the patcher every op is keyed to.
  final int instanceId;

  /// Whether this controller created (and therefore disposes) its [instanceId].
  /// `false` for a [PatcherController.bound] editor over a reconciler instance.
  final bool _ownsInstance;

  /// The folder this patch's files live in — the open project's `files/`
  /// folder, or a tutorial's scratch folder — or `null` when there is none yet
  /// (a project that was never saved). A file the patch names relative to it
  /// is found now and when the patch is opened again (issues #566, #654).
  String? get fileFolder => _gateway.fileFolderOf(instanceId);

  /// What puts a file from elsewhere in [fileFolder], so the patch can name it
  /// (issue #654); `null` while there is no [fileFolder].
  PatchFileImporter? get fileImporter {
    final folder = fileFolder;
    return folder == null ? null : _fileImporter(folder);
  }

  final PatchFileImporter Function(String folder) _fileImporter;

  /// The dart-side graph mirror. Listen for add/remove/cable/selection changes.
  final PatchGraph graph = PatchGraph();

  /// Pan/zoom state for the [InteractiveViewer] in the canvas.
  final TransformationController transform = TransformationController();

  /// The [UndoScope.id] every patch editor's [undoScope] carries — the
  /// patcher surface's key in the shell's `UndoScopes` router (#512). Shared by
  /// all editors on purpose: the surface registers whichever one is open under
  /// it, replacing the previous patch's.
  static const String undoScopeId = 'patcher';

  /// This surface's undo/redo stack — the patcher scope in the undo-follows-
  /// focus model. Canvas gestures `run` a command here; the focused canvas
  /// routes Ctrl+Z/Y to [undo]/[redo] itself, and the shell's `edit.undo` /
  /// `edit.redo` reach it from anywhere else in the pane once the surface has
  /// registered it (#512).
  final UndoScope undoScope = UndoScope(id: undoScopeId, label: 'Patcher');

  /// Logical node id → current native handle. Rebuilt on restore so a logical
  /// id outlives the native object it names.
  final Map<PatchNodeId, int> _nativeByNode = {};

  /// Logical node id → the creation-argument string it was made with — captured
  /// so a delete's undo (and a duplicate) recreate the object identically.
  final Map<PatchNodeId, String> _argsByNode = {};

  /// Logical node id → the `guiValue` last read for a [GuiValueRead.whole]
  /// node, so the poll wakes a node only when the engine reports something
  /// *new*. A node absent from the map counts as the empty display a fresh
  /// object has, so a value that arrived before the first poll still registers
  /// as a change.
  ///
  /// It is also what [guiValueOf] answers from (issue #514): the body a poll
  /// wakes must see the value that woke it, not read the engine a second time
  /// in the same frame — a momentary `.led` / `.textbutton` reports a press
  /// once and clears it, so that second read would always say idle.
  final Map<PatchNodeId, String> _guiValueByNode = {};

  /// Logical node id → the cells [refreshGuiValues] last read for a
  /// [GuiValueRead.cells] node (issue #469): the poll's own read, which the
  /// cell accessors answer from so a body never reads the engine a second time
  /// in the same frame. Cells outside the node's window keep their last value.
  final Map<PatchNodeId, List<String>> _guiCellsByNode = {};

  /// Logical node id → the display state [refreshGuiValues] last read for a
  /// [GuiValueRead.display] node (issue #571): a whole trace or frame, which
  /// [displayStateOf] answers from so a body never reads the engine a second
  /// time in the same frame. A node whose read answered null has no entry.
  final Map<PatchNodeId, PatchDisplayState> _displayByNode = {};

  /// Logical node id → the `[start, end)` cell window a large control repaints
  /// ([setGuiCellWindow]); a node without one is read in full.
  final Map<PatchNodeId, (int, int)> _guiCellWindowByNode = {};

  /// Nodes whose cached GUI state (whole value or cells) a write through this
  /// controller has outdated — the next accessor re-reads them rather than
  /// answering the pre-write state (the next poll then settles them without a
  /// second wake-up).
  final Set<PatchNodeId> _guiValueStale = {};

  /// Logical node id → its **decoration** GUI properties ([PatchGuiProperty]:
  /// a note's width today), mirrored here so a spec can carry them through
  /// delete/undo, duplicate, paste and retype without asking the engine. A
  /// node with no decoration has no entry.
  final Map<PatchNodeId, Map<String, String>> _guiByNode = {};

  /// The note or list box a right-edge resize is in flight on, and the width
  /// property it had when the press landed (`''` for a never-resized one) — so the
  /// release journals one step from there and a cancel can put it back.
  PatchNodeId? _resizing;
  String _resizeOrigin = '';

  /// Falls below zero to mint collision-free logical ids when a native handle
  /// value is already in use (only possible if the native side reuses handles).
  int _syntheticFloor = -1;

  /// Origin positions captured at the start of a body drag, so the release can
  /// journal one move command for the whole gesture.
  final Map<PatchNodeId, Offset> _dragStart = {};

  /// The node a move is measured from — the one under the press for a body
  /// drag, the first of the selection for a keyboard nudge. Grid snapping
  /// (issue #368) quantises *this* node and shifts the rest by the same offset,
  /// so a snapped selection keeps its internal arrangement instead of
  /// collapsing every node onto its own nearest cell.
  PatchNodeId? _dragAnchor;

  /// The cable a re-route gesture detached, held while its free end follows the
  /// pointer (issue #359). Null whenever no re-route is in flight.
  PatchCable? _reroutingCable;

  Map<String, PatchObjectDescriptor>? _catalogueCache;
  Map<String, PatchObjectDescriptor> get _catalogue =>
      _catalogueCache ??= {for (final d in _gateway.objectTypes()) d.type: d};

  // ─── node lifecycle ──────────────────────────────────────────────────

  /// Create a node of [desc.type] at [position] and add it to the graph.
  ///
  /// The native object is created first; its port topology is read back
  /// from `gateway.inspect` so the [PatchNode]'s inlet/outlet shape always
  /// matches what the native side actually has.
  PatchNode addNode({
    required NodeDescriptor desc,
    required Offset position,
    int voice = 1,
  }) {
    return _create(
      type: desc.type,
      args: desc.defaultArgs,
      voice: voice,
      position: position,
      size: desc.sizeForArgs?.call(desc.defaultArgs) ?? desc.defaultSize,
    );
  }

  /// The engine's full object catalogue as FFI-free descriptors — what the
  /// palette and reference panel render (design §5). Forwards straight to the
  /// gateway's process-wide registry passthrough; the `patcher` (subpatch) type
  /// is already filtered out there (design §10 decision 2).
  List<PatchObjectDescriptor> objectTypes() => _gateway.objectTypes();

  /// Create a node straight from a catalogue [desc] at [position].
  ///
  /// Unlike [addNode] (which takes a hand-authored [NodeDescriptor] for the
  /// seeded demo bodies), this creates *any* engine object from its palette
  /// metadata: it seeds the native object with [args] — the descriptor's
  /// documented defaults when none are given — and sizes the node to fit,
  /// which for a plain engine object means the box its own line of text needs
  /// (issue #379) and for a hand-authored GUI body its tuned size.
  ///
  /// Direct (non-undoable): the **primitive** both authoring gestures create
  /// through. Author through [createObject] so the creation lands on the undo
  /// stack like every other canvas verb.
  PatchNode addObject({
    required PatchObjectDescriptor desc,
    required Offset position,
    String? args,
    int voice = 1,
    PatchNodeId? container,
  }) {
    return _create(
      type: desc.type,
      args: args ?? _defaultArgsFor(desc),
      voice: voice,
      position: position,
      container: container,
      // No size: _create measures the object box, or takes the tuned size a
      // registered GUI body declares.
    );
  }

  /// Create a catalogue object at [position] as one journaled step — the
  /// authoring gesture behind both the palette **drag-to-create** (design §5)
  /// and the inline object box's Enter (issue #358). Returns the new node's
  /// logical id.
  ///
  /// [args] is the creation-argument string to mint the object with, already
  /// checked against the type's documented parameters (`PatchCreationArgs`);
  /// null falls back to those documented defaults, which is what a palette drop
  /// wants. The new node becomes the selection.
  ///
  /// [container] is the subpatch box whose window the gesture happened in, or
  /// null for the patch's own top level (issue #481). An object that cannot
  /// go there ([placementProblem]) is not made: the reason is [announce]d and
  /// null returned.
  PatchNodeId? createObject({
    required PatchObjectDescriptor desc,
    required Offset position,
    String? args,
    int voice = 1,
    PatchNodeId? container,
  }) {
    // A definition offered by address (issue #553) is made as what it is: a
    // `patcher` box whose name is that address.
    final instance = _instanceBoxFor(desc);
    // Not everything goes everywhere (issue #608): said, not made.
    final problem = placementProblem(
      instance?.desc.type ?? desc.type,
      container,
    );
    if (problem != null) {
      announce(problem);
      return null;
    }
    final command = CreatePatchObjectCommand(
      this,
      desc: instance?.desc ?? desc,
      args: instance?.args ?? args ?? _defaultArgsFor(desc),
      position: position,
      voice: voice,
      container: container,
    );
    undoScope.run(command);
    return command.createdId;
  }

  /// Shared node creation: mint the native object, key it to a fresh logical
  /// id, persist its position, reify its ports, and add it to the graph.
  PatchNode _create({
    required String type,
    required String args,
    required int voice,
    required Offset position,
    Size? size,
    PatchNodeId? container,
  }) {
    final native = _gateway.createObject(instanceId, type, args: args);
    final id = _mintLogicalId(native);
    _nativeByNode[id] = native;
    _argsByNode[id] = args;
    _placeInside(native, container);
    _gateway.setNodePosition(instanceId, native, position);
    final snapshot = _gateway.inspect(instanceId, native);
    final node = PatchNode(
      id: id,
      type: type,
      voice: voice,
      container: container,
      position: position,
      size: _sizeFor(
        type: type,
        args: args,
        inputs: snapshot.inputs,
        outputs: snapshot.outputs,
        declared: size,
      ),
      inputs: _portsFrom(snapshot, PatchPortSide.input, voice),
      outputs: _portsFrom(snapshot, PatchPortSide.output, voice),
    );
    graph.addNode(node);
    _resyncBoxAfter(container, type);
    return node;
  }

  // ─── subpatches (issue #481) ─────────────────────────────────────────

  /// Put the fresh native object [native] inside the subpatch box [container]
  /// (nothing for the top level).
  void _placeInside(int native, PatchNodeId? container) {
    if (container == null) return;
    final box = _nativeByNode[container];
    if (box != null) _gateway.setContainer(instanceId, native, box);
  }

  /// Re-read the pins of subpatch box [container] after a node of [type]
  /// inside it appeared, went, or changed — only a boundary object moves them,
  /// and only on a box that takes its pins from inside: a `~pfft`'s and a
  /// `~poly`'s are their arguments (issues #608, #622).
  void _resyncBoxAfter(PatchNodeId? container, String type) {
    if (container == null || !PatchBoundary.isBoundary(type)) return;
    if (!isSubpatch(container)) return;
    _resyncSubpatch(container);
  }

  /// Re-inspect the subpatch box [box] so its pins follow the boundary objects
  /// inside it. No cable hangs off a box itself — the ones the parent wires to
  /// it are recorded on the boundary objects — so this only ever re-shapes.
  void _resyncSubpatch(PatchNodeId box) {
    final native = _nativeByNode[box];
    if (native == null) return;
    _resyncShape(box, native);
  }

  /// Move the live object [id] into the subpatch box [box], or to the top
  /// level for null — the primitive encapsulate and de-encapsulate are made of
  /// (issue #552). The object keeps its logical id, its native handle and every
  /// cable; a box moves with everything inside it. The pins of the box it left
  /// and of the one it entered follow when it is a boundary object.
  void setContainerPrimitive(PatchNodeId id, PatchNodeId? box) {
    final node = graph.nodeById(id);
    final native = _nativeByNode[id];
    if (node == null || native == null) return;
    final from = node.container;
    if (from == box) return;
    final boxNative = box == null ? null : _nativeByNode[box];
    if (box != null && boxNative == null) return;
    _gateway.setContainer(instanceId, native, boxNative);
    node.moveInto(box);
    _resyncBoxAfter(from, node.type);
    _resyncBoxAfter(box, node.type);
  }

  /// Mint a fresh object of [type] with [args] at [position] inside
  /// [container] — the direct (non-journaled) creation a compound command
  /// such as encapsulate builds from. Author through [createObject] instead.
  PatchNode createObjectPrimitive({
    required String type,
    required String args,
    required Offset position,
    PatchNodeId? container,
  }) => _create(
    type: type,
    args: args,
    voice: 1,
    position: position,
    container: container,
  );

  /// A cable from [source] to [target] (box pins resolved to the boundary
  /// object behind them), its kind read off the source outlet — or null when
  /// the ends are malformed. No typed-pin gate: a compound command rewiring
  /// what was already wired builds through this.
  PatchCable? cableBetween(PatchPortId source, PatchPortId target) =>
      _cableFor(source, target);

  /// Whether the selection can be moved into a new subpatch box (issue #552).
  /// [checkEncapsulate] says why it cannot.
  bool get canEncapsulate => checkEncapsulate() == PatchEncapsulateResult.ok;

  /// [PatchEncapsulateResult.ok] when the selection can be moved into a new
  /// subpatch box, or the reason it cannot: it is empty, it holds an inlet or
  /// outlet object, or its edge would cut a `~tapin`'s link (issue #673).
  PatchEncapsulateResult checkEncapsulate() {
    final ids = graph.selectedNodes;
    if (ids.isEmpty) return PatchEncapsulateResult.noSelection;
    final scope = containerOf(ids.first);
    var boundary = false;
    for (final id in ids) {
      final node = graph.nodeById(id);
      if (node == null || node.container != scope) {
        return PatchEncapsulateResult.noSelection;
      }
      boundary |= PatchBoundary.isBoundary(node.type);
    }
    if (boundary) return PatchEncapsulateResult.boundaryObject;
    // No pin carries a link, so both its ends are objects in one window.
    final cutsLink = graph.cables.any(
      (c) =>
          c.kind == PatchPortKind.link &&
          ids.contains(c.source.nodeId) != ids.contains(c.target.nodeId),
    );
    return cutsLink
        ? PatchEncapsulateResult.cutsLink
        : PatchEncapsulateResult.ok;
  }

  /// Move the selected nodes into a new `patcher` box at their place, as one
  /// journaled step — Max's *Encapsulate* (`Ctrl+Shift+E`, issue #552). Every
  /// cable the selection's edge cut is routed through a new inlet or outlet of
  /// the box (`~` for audio, `.` for control). The box becomes the selection;
  /// its id is returned, or null when [canEncapsulate] says no.
  PatchNodeId? encapsulateSelection() {
    if (!canEncapsulate) return null;
    final command = EncapsulatePatchSelectionCommand(this, graph.selectedNodes);
    undoScope.run(command);
    return command.boxId;
  }

  /// The selected subpatch boxes — what [deencapsulateSelection] unpacks.
  Set<PatchNodeId> get selectedSubpatches =>
      graph.selectedNodes.where(isSubpatch).toSet();

  /// Unpack every selected subpatch box into the window it sits in, as one
  /// journaled step — *De-encapsulate* (`Ctrl+Shift+D`, issue #552), the
  /// reverse of [encapsulateSelection]. Each box's contents land where the box
  /// was; its inlet and outlet objects go, and every cable that ran through one
  /// is wired straight from where it came from to where it went. The unpacked
  /// objects become the selection. A no-op with no subpatch box selected.
  void deencapsulateSelection() {
    final boxes = selectedSubpatches;
    if (boxes.isEmpty) return;
    undoScope.run(DeencapsulatePatchSubpatchesCommand(this, boxes));
  }

  /// Whether [id] is a `patcher` box: a subpatch whose pins are the boundary
  /// objects inside it, which can be de-encapsulated and made an abstraction.
  bool isSubpatch(PatchNodeId id) =>
      PatchBoundary.isSubpatch(graph.nodeById(id)?.type ?? '');

  /// Whether [id] is any box that holds objects (issues #481, #608, #622): a
  /// `patcher`, a `~pfft` or a `~poly`. It opens in its own window, and goes,
  /// copies and comes back with what it holds.
  bool isContainer(PatchNodeId id) =>
      PatchContainers.isContainer(graph.nodeById(id)?.type ?? '');

  /// The types of the containers around a place in [scope] — [scope]'s own
  /// box first, then the one around it, up to the top level. Empty for the
  /// top level itself.
  List<String> enclosingTypesOf(PatchNodeId? scope) => [
    for (PatchNodeId? at = scope; at != null; at = containerOf(at))
      graph.nodeById(at)?.type ?? '',
  ];

  /// Why an object of [type] cannot be put in the window of [scope], or null
  /// when it can (issue #608): see [PatchContainers.placementProblem].
  String? placementProblem(String type, PatchNodeId? scope) =>
      PatchContainers.placementProblem(type, enclosingTypesOf(scope));

  // ─── abstractions (issue #553) ───────────────────────────────────────

  /// The `patch.` definition the subpatch box [id] is an instance of, or null
  /// for an ordinary subpatch and for anything that is not a box.
  EntityAddress? abstractionOf(PatchNodeId id) =>
      isSubpatch(id) ? PatchAbstraction.referenceIn(argsOf(id)) : null;

  /// Whether [id] is an instance box or sits inside one, at any depth: what is
  /// in there comes from the definition, so it is played but never edited.
  bool isWithinInstance(PatchNodeId id) {
    for (PatchNodeId? at = id; at != null; at = containerOf(at)) {
      if (abstractionOf(at) != null) return true;
    }
    return false;
  }

  /// Every definition this patch uses, at any depth.
  Set<EntityAddress> get abstractionReferences => {
    for (final node in graph.nodes) ?abstractionOf(node.id),
  };

  /// The instance boxes the abstraction sync follows: those not inside another
  /// instance, whose definition already accounts for them.
  List<PatchNodeId> get outermostInstances => [
    for (final node in graph.nodes)
      if (abstractionOf(node.id) != null &&
          (node.container == null || !isWithinInstance(node.container!)))
        node.id,
  ];

  /// The number of the instance box [box] (issue #561): what `#0` reads as
  /// inside it. Null for a box that has never been numbered. A detached box
  /// keeps its number, since what it holds still spells it.
  int? instanceNumberOf(PatchNodeId box) =>
      int.tryParse(_guiByNode[box]?[PatchGuiProperty.instanceNumber] ?? '');

  /// [box]'s number, giving it a fresh one when it has none.
  int instanceNumberFor(PatchNodeId box) {
    final number = instanceNumberOf(box);
    if (number != null) return number;
    final fresh = _nextInstanceNumber();
    setGuiPropertyPrimitive(box, PatchGuiProperty.instanceNumber, '$fresh');
    return fresh;
  }

  /// See that every instance box in this patch has a number of its own: a new
  /// box gets one, and so does a copy (a duplicate, a paste, a redo) of a box
  /// that still holds the number it arrived with. The box that had it first
  /// keeps it, so nothing moves in an instance that is already running.
  ///
  /// Unique within the patch and no further: `.s`, `.r` and every other shared
  /// name is scoped to its native patcher (`patcher.<patch>.<name>`).
  ///
  /// Not journaled, like the rest of what follows from an edit, and needs no
  /// definition: an instance whose patch is gone is told apart from its copy too.
  void numberInstances() {
    final taken = <int>{
      for (final node in graph.nodes)
        if (isSubpatch(node.id) && abstractionOf(node.id) == null)
          ?instanceNumberOf(node.id),
    };
    for (final node in graph.nodes.toList()) {
      if (abstractionOf(node.id) == null) continue;
      final number = instanceNumberOf(node.id);
      if (number != null && taken.add(number)) continue;
      final fresh = _nextInstanceNumber();
      taken.add(fresh);
      setGuiPropertyPrimitive(
        node.id,
        PatchGuiProperty.instanceNumber,
        '$fresh',
      );
      _renumberWindow(
        node.id,
        from: number ?? PatchAbstraction.unnumbered,
        to: fresh,
      );
    }
  }

  /// Respell the token in what [scope] holds. A nested instance has a number of
  /// its own, so this stops at its box; an ordinary subpatch is part of the same
  /// instance, so this goes on through it.
  void _renumberWindow(
    PatchNodeId scope, {
    required int from,
    required int to,
  }) {
    for (final node in nodesIn(scope).toList()) {
      final args = argsOf(node.id);
      final next = PatchAbstraction.renumbered(
        node.type,
        args,
        from: from,
        to: to,
      );
      if (next != args) setNodeParams(node.id, next);
      if (isContainer(node.id) && abstractionOf(node.id) == null) {
        _renumberWindow(node.id, from: from, to: to);
      }
    }
  }

  /// Past every number in the patch and every number given out this session, so
  /// a box brought back by an undo finds its own number still free.
  int _nextInstanceNumber() {
    for (final node in graph.nodes) {
      final number = instanceNumberOf(node.id);
      if (number != null && number > _lastInstanceNumber) {
        _lastInstanceNumber = number;
      }
    }
    return ++_lastInstanceNumber;
  }

  int _lastInstanceNumber = PatchAbstraction.unnumbered;

  /// Make the instance box [box] an ordinary subpatch that keeps what it holds,
  /// as one journaled step: it is renamed from the address to the definition's
  /// own name. A no-op for anything but an instance. Undoing it makes the box
  /// follow its definition again.
  void detachInstance(PatchNodeId box) {
    final definition = abstractionOf(box);
    if (definition != null) applyParams(box, definition.name);
  }

  /// A short message for whichever canvas shows this patch to raise on its
  /// banner: news about the patch that no gesture on that canvas caused.
  final ValueNotifier<String?> notice = ValueNotifier(null);

  /// Raise [message] through [notice], even when it says what the last one did.
  void announce(String message) {
    notice.value = null;
    notice.value = message;
  }

  /// The `patcher` box a catalogue entry naming a definition stands for, or
  /// null for an engine type.
  ({PatchObjectDescriptor desc, String args})? _instanceBoxFor(
    PatchObjectDescriptor desc,
  ) {
    final definition = PatchAbstraction.addressOfType(desc.type);
    final box = _catalogue[PatchObjectTypes.patcher];
    if (definition == null || box == null) return null;
    return (desc: box, args: definition.format());
  }

  /// The subpatch box [id] sits inside, or null at the top level.
  PatchNodeId? containerOf(PatchNodeId id) => graph.nodeById(id)?.container;

  /// The nodes shown in the window of [scope] — the subpatch box's contents,
  /// or the top level of the patch for null.
  Iterable<PatchNode> nodesIn(PatchNodeId? scope) =>
      graph.nodes.where((n) => n.container == scope);

  /// [roots] and everything inside them, at any depth, **containers before
  /// their contents** — the order a restore needs (a box has to exist before
  /// anything can be put in it). Delete in the reverse order.
  List<PatchNodeId> subtreeOf(Iterable<PatchNodeId> roots) {
    final children = <PatchNodeId, List<PatchNodeId>>{};
    for (final n in graph.nodes) {
      final c = n.container;
      if (c != null) children.putIfAbsent(c, () => []).add(n.id);
    }
    final out = <PatchNodeId>[];
    final seen = <PatchNodeId>{};
    void visit(PatchNodeId id) {
      if (!seen.add(id)) return;
      out.add(id);
      for (final child in children[id] ?? const <PatchNodeId>[]) {
        visit(child);
      }
    }

    roots.forEach(visit);
    return out;
  }

  /// The name a subpatch box was given — its arguments, the way Max's
  /// `p gain` reads, or a `~pfft`'s or `~poly`'s first argument — or `''`
  /// for an unnamed one.
  String subpatchNameOf(PatchNodeId id) => PatchContainers.nameOf(
    graph.nodeById(id)?.type ?? PatchObjectTypes.patcher,
    argsOf(id),
  );

  /// The path of [scope] as a window names it: every enclosing box's name
  /// from the top down, joined by ` › ` (its type for an unnamed one). Empty
  /// for the top level.
  ///
  /// [root] names the patch itself at the head of the path: a window showing a
  /// definition (issue #553) is opened from another patch, so it says whose
  /// contents these are.
  String scopeTitle(PatchNodeId? scope, {String? root}) {
    final names = <String>[];
    for (var at = scope; at != null; at = containerOf(at)) {
      final name = subpatchNameOf(at);
      names.insert(
        0,
        name.isEmpty
            ? graph.nodeById(at)?.type ?? PatchObjectTypes.patcher
            : name,
      );
    }
    if (root != null) names.insert(0, root);
    return names.join(' › ');
  }

  /// The pin [port] actually names in the engine: itself, unless it is a pin
  /// of a subpatch box — then the parent-facing pin of the boundary object
  /// inside that claims it (an inlet's input 0, an outlet's output 0), which is
  /// where the engine records the cable. Null for a box pin no boundary object
  /// claims: there is nothing to wire it to.
  PatchPortId? resolvePin(PatchPortId port) {
    final node = graph.nodeById(port.nodeId);
    if (node == null || !PatchBoundary.isSubpatch(node.type)) return port;
    for (final child in graph.nodes) {
      if (child.container != node.id) continue;
      if (PatchBoundary.boxSideOf(child.type) != port.side) continue;
      if (PatchBoundary.indexOf(argsOf(child.id)) != port.index) continue;
      return PatchPortId(nodeId: child.id, side: port.side, index: 0);
    }
    return null;
  }

  /// Where [port] is drawn: on the subpatch box, for the parent-facing pin of a
  /// boundary object (the box's pin with that object's index), else on its own
  /// node. The inverse of [resolvePin], for the canvas to draw a cable the
  /// parent wired to a box at the box.
  PatchPortId displayPort(PatchPortId port) {
    final node = graph.nodeById(port.nodeId);
    final box = node?.container;
    if (node == null || box == null || !isSubpatch(box)) return port;
    if (!PatchBoundary.isParentFacing(node.type, port.side, port.index)) {
      return port;
    }
    return PatchPortId(
      nodeId: box,
      side: port.side,
      index: PatchBoundary.indexOf(argsOf(node.id)),
    );
  }

  /// Whether [port] is drawn (and can be wired) on its own node. A boundary
  /// object's parent-facing pin is not: it is reached through the box, from
  /// the window around it.
  bool isPortVisible(PatchPortId port) {
    final node = graph.nodeById(port.nodeId);
    if (node == null) return false;
    return !PatchBoundary.isParentFacing(node.type, port.side, port.index);
  }

  /// The window [cable] is drawn in — the scope its (displayed) ends sit in.
  PatchNodeId? _cableScope(PatchCable cable) =>
      containerOf(displayPort(cable.source).nodeId);

  /// The pan/zoom of the window showing [scope]: the patch's own [transform]
  /// at the top level, and one per subpatch window otherwise, kept for the
  /// editor's life so a reopened window comes back where it was left.
  TransformationController transformFor(PatchNodeId? scope) {
    if (scope == null) return transform;
    return _scopeTransforms.putIfAbsent(scope, TransformationController.new);
  }

  final Map<PatchNodeId, TransformationController> _scopeTransforms = {};

  /// Keyboard and pointer moved to the window of [scope]: drop a selection that
  /// lives in another window, so `Delete` or `Ctrl+D` here can never act on
  /// nodes the user is not looking at. One selection per editor, always in one
  /// window.
  void focusScope(PatchNodeId? scope) {
    final cable = graph.selectedCable;
    final foreign =
        graph.selectedNodes.any((id) => containerOf(id) != scope) ||
        (cable != null && _cableScope(cable) != scope);
    if (foreign) graph.clearSelection();
  }

  /// Reify one side of a gateway [snapshot] into [PatchPort]s for a node of
  /// [voice]. The single place a snapshot becomes ports, so node creation,
  /// mirror rebuild and the post-`setParams` re-inspect can never disagree
  /// about what the engine just reported. An absent kind (a snapshot whose
  /// kinds list is shorter than its count) falls back to `control` rather than
  /// throwing — the mirror degrades, it does not crash.
  static List<PatchPort> _portsFrom(
    PatcherNodeSnapshot snapshot,
    PatchPortSide side,
    int voice,
  ) {
    final isInput = side == PatchPortSide.input;
    final count = isInput ? snapshot.inputs : snapshot.outputs;
    final kinds = isInput ? snapshot.inputKinds : snapshot.outputKinds;
    return [
      for (var i = 0; i < count; i++)
        PatchPort(
          index: i,
          side: side,
          kind: i < kinds.length ? kinds[i] : PatchPortKind.control,
          voice: voice,
        ),
    ];
  }

  /// The documented creation-argument string for [desc] — its params' default
  /// values, space-joined. An object with no documented params (e.g. `.slider`,
  /// which registers none and crashes if handed any) yields an empty string.
  String _defaultArgsFor(PatchObjectDescriptor desc) => [
    for (final p in desc.params)
      if (p.defaultValue.isNotEmpty) p.defaultValue,
  ].join(' ');

  /// The line an **object box** prints: the object's name followed by its
  /// creation arguments, the way a Max object box reads — `sine 440`,
  /// `metro 250` (issue #356). Empty for a node the graph does not hold.
  ///
  /// The name is **bare**: the `~`/`.` prefix is not drawn, the box's colour
  /// says it instead (issue #380, design §12.4). The prefixed id stays the
  /// canonical one on the node itself, so nothing about typing, completing,
  /// saving or talking to the gateway changes — only what is read on screen.
  String objectLineOf(PatchNodeId id) {
    final node = graph.nodeById(id);
    if (node == null) return '';
    return objectLine(node.type, argsOf(id));
  }

  /// [objectLineOf]'s pure form, for the moment before the node exists — node
  /// creation measures its own box from this. Takes the **canonical** type and
  /// bares it, so the measurement and the render can never disagree about how
  /// many characters the line has.
  static String objectLine(String type, String args) {
    final name = PatchTypeName.bare(type);
    final trimmed = args.trim();
    return trimmed.isEmpty ? name : '$name $trimmed';
  }

  /// The line a node of [type] actually **renders** — which is what its box
  /// is measured from.
  ///
  /// For every ordinary object that is [objectLine] (`sine 440`). The note
  /// (issue #436) renders its content *alone* — a comment reading
  /// `text warm pad` would defeat the point of looking like a note — so it is
  /// measured from [PatchNoteBox.displayText] instead. [objectLine] stays what
  /// the inline box opens holding for **every** type, note included: there the
  /// name is how the line re-resolves its object.
  static String displayLine(String type, String args) =>
      PatchTypeName.isNote(type)
      ? PatchNoteBox.displayText(args)
      : objectLine(type, args);

  /// Whether a node of [type] renders as an object box rather than as a bare
  /// GUI control (design §7). An **unregistered** type is one too: a plain
  /// engine object dragged off the palette has no hand-authored body and never
  /// will.
  ///
  /// Public because the canvas asks the same question the sizing does: an
  /// object box is the thing a double-click edits in place (issue #382), and a
  /// GUI object is operated through its body instead. Two answers would be one
  /// too many.
  static bool isObjectBox(String type) =>
      NodeTypeRegistry.instance.find(type)?.isObjectBox ?? true;

  /// The box a node of [type] needs (issue #379).
  ///
  /// An **object box** is measured from the line it prints
  /// ([PatchObjectBoxMetrics]): as wide as its text, floored by the minimum
  /// width its port count demands and capped past which the line ellipsises,
  /// and one text line plus padding tall. Ports spread along the top and bottom
  /// edges at fixed spacing since issue #377, so the count sets a *width* floor
  /// a line of text absorbs rather than the height floor it used to force —
  /// under which no one-line box was possible at all.
  ///
  /// A **GUI object** keeps the tuned `defaultSize` its descriptor declares —
  /// the rectangle its bare control fills edge to edge since issue #381 — but is
  /// held to the same port floor, since its ports hang off the very same top and
  /// bottom edges and a control narrower than its dots would strand them.
  ///
  /// [declared] lets a caller name the size instead of the registry, which is
  /// what `addNode` does for a descriptor that was never registered; it goes
  /// through the same floor rather than around it.
  Size _sizeFor({
    required String type,
    required String args,
    required int inputs,
    required int outputs,
    Size? declared,
    Map<String, String> gui = const {},
  }) {
    // A note wraps (issue #488): its box is its text laid out at its width.
    if (PatchTypeName.isNote(type)) return _noteSize(args, gui);
    final registered = NodeTypeRegistry.instance.find(type);
    final tuned =
        declared ??
        registered?.sizeForGui?.call(gui) ??
        registered?.sizeForArgs?.call(args) ??
        registered?.defaultSize;
    if (tuned != null) {
      final floor = PatchCanvasConstants.minWidthForPorts(
        math.max(inputs, outputs),
      );
      return Size(math.max(tuned.width, floor), tuned.height);
    }
    return PatchObjectBoxMetrics.sizeFor(
      // The *display* line: a note is measured from its content alone
      // (issue #436), every other box from `name args`.
      text: displayLine(type, args),
      inputs: inputs,
      outputs: outputs,
    );
  }

  /// The box a note with [args] and decoration [gui] needs — wrapped at its
  /// stored width, or shrink-wrapped up to the default reading width.
  static Size _noteSize(String args, Map<String, String> gui) =>
      PatchNoteMetrics.sizeFor(
        display: PatchNoteBox.displayText(args),
        width: double.tryParse(gui[PatchGuiProperty.width] ?? ''),
      );

  // ─── graph reconstruction (from a reloaded / re-materialised instance) ──

  /// Rebuild the Dart-side mirror ([graph], [_nativeByNode], [_argsByNode]) from
  /// the live native instance (issue #308).
  ///
  /// A [PatcherController.bound] editor starts with an empty [graph], so a patch
  /// **loaded from disk** — its dump already `parseJson`'d into the native
  /// instance by the reconciler — or one whose native instance was re-materialised
  /// by a rename shows a blank canvas until it is edited. This enumerates the
  /// instance ([PatcherGateway.enumerate]) and reconstructs every node and cable
  /// from it, so opening such a patch shows its graph at once.
  ///
  /// The native objects and connections **already exist** (the reconciler built
  /// them), so cables are wired straight into the mirror — no gateway `connect`
  /// is re-issued. Any prior mirror state is dropped first, so it is safe to call
  /// on a non-empty editor. Node voice is not carried in the dump, so every
  /// reconstructed node defaults to voice 1.
  void rebuildFromInstance() {
    for (final id in _nativeByNode.keys.toList()) {
      graph.removeNode(id);
    }
    _nativeByNode.clear();
    _argsByNode.clear();
    _guiValueByNode.clear();
    _guiCellsByNode.clear();
    _displayByNode.clear();
    _guiCellWindowByNode.clear();
    _guiValueStale.clear();
    _guiByNode.clear();

    final snapshot = _gateway.enumerate(instanceId);
    for (final obj in snapshot.objects) {
      final id = PatchNodeId(obj.handleId);
      _nativeByNode[id] = obj.handleId;
      _argsByNode[id] = obj.args;
      // The decoration rides in the dump's GUI properties beside x/y; every
      // key the domain names is read back, so a reload keeps it (issue #488).
      final gui = <String, String>{
        for (final key in PatchGuiProperty.decoration)
          if (_gateway.guiProperty(instanceId, obj.handleId, key)
              case final value when value.isNotEmpty)
            key: value,
      };
      if (gui.isNotEmpty) _guiByNode[id] = gui;
      final ports = obj.ports;
      final container = obj.container;
      graph.addNode(
        PatchNode(
          id: id,
          type: obj.type,
          voice: 1,
          container: container == null ? null : PatchNodeId(container),
          position: obj.position ?? Offset.zero,
          size: _sizeFor(
            type: obj.type,
            args: obj.args,
            inputs: ports.inputs,
            outputs: ports.outputs,
            gui: gui,
          ),
          inputs: _portsFrom(ports, PatchPortSide.input, 1),
          outputs: _portsFrom(ports, PatchPortSide.output, 1),
        ),
      );
    }

    // Wire cables straight into the mirror — the native connections already
    // exist, so re-issuing `connect` would double them.
    for (final conn in snapshot.connections) {
      final srcId = PatchNodeId(conn.fromHandleId);
      final srcNode = graph.nodeById(srcId);
      if (srcNode == null || conn.outlet >= srcNode.outputs.length) continue;
      if (graph.nodeById(PatchNodeId(conn.toHandleId)) == null) continue;
      graph.addCable(
        PatchCable(
          source: PatchPortId(
            nodeId: srcId,
            side: PatchPortSide.output,
            index: conn.outlet,
          ),
          target: PatchPortId(
            nodeId: PatchNodeId(conn.toHandleId),
            side: PatchPortSide.input,
            index: conn.inlet,
          ),
          kind: srcNode.outputs[conn.outlet].kind,
        ),
      );
    }
  }

  /// A logical id equal to the native handle when free, else a synthetic
  /// negative id that can never collide with a native (non-negative) handle.
  PatchNodeId _mintLogicalId(int native) {
    final direct = PatchNodeId(native);
    if (!_nativeByNode.containsKey(direct)) return direct;
    return PatchNodeId(_syntheticFloor--);
  }

  /// Remove a node and any cables touching it. Direct (non-undoable) — used by
  /// programmatic teardown; the canvas deletes through [deleteSelection].
  void removeNode(PatchNodeId id) {
    final cablesTouchingIt = graph.cables
        .where((c) => c.source.nodeId == id || c.target.nodeId == id)
        .toList();
    for (final c in cablesTouchingIt) {
      removeCablePrimitive(c);
    }
    deleteNodePrimitive(id);
  }

  /// Move a node by [delta] (canvas-local pixels). Direct (non-undoable);
  /// persists to the native object's GUI properties so a JSON round-trip
  /// preserves layout.
  void moveNode(PatchNodeId id, Offset delta) {
    final n = graph.nodeById(id);
    if (n == null) return;
    placeNode(id, n.position + delta);
  }

  // ─── cable lifecycle ─────────────────────────────────────────────────

  void beginCableDrag(PatchPortId from) => graph.beginCableDrag(from);

  void endCableDrag() => graph.endCableDrag();

  /// Connect an output [source] to an input [target]. Rejects malformed
  /// connections (wrong side or unknown id / out-of-range index); accepts
  /// any kind combination since YSE inlets are polymorphic (e.g. `~sine`'s
  /// inlet[0] accepts both a buffer and a float). The native side ignores
  /// messages it can't consume. Returns whether the connection was made:
  /// false too when the engine refuses it (issue #484).
  ///
  /// This is the permissive low-level connect used by the seed and any
  /// programmatic wiring. The canvas authoring gesture goes through
  /// [connectViaGesture], which additionally enforces typed-pin compatibility.
  bool connect(PatchPortId source, PatchPortId target) {
    final cable = _cableFor(source, target);
    if (cable == null) return false;
    return addCablePrimitive(cable);
  }

  /// Structural validity + a built [PatchCable] (kind from the source outlet),
  /// or null when the endpoints are malformed. No typed-pin gate here.
  PatchCable? _cableFor(PatchPortId boxSource, PatchPortId boxTarget) {
    final source = resolvePin(boxSource);
    final target = resolvePin(boxTarget);
    if (source == null || target == null) return null;
    if (source.side != PatchPortSide.output) return null;
    if (target.side != PatchPortSide.input) return null;
    final srcNode = graph.nodeById(source.nodeId);
    final dstNode = graph.nodeById(target.nodeId);
    if (srcNode == null || dstNode == null) return null;
    if (source.index >= srcNode.outputs.length) return null;
    if (target.index >= dstNode.inputs.length) return null;
    return PatchCable(
      source: source,
      target: target,
      kind: srcNode.outputs[source.index].kind,
    );
  }

  /// Drop a control value into a node's inlet — used by control-object
  /// bodies (`.slider`, `.f`, …) to push their live value into the graph.
  void setControlValue(
    PatchNodeId id, {
    required int inlet,
    required double value,
  }) {
    final native = _nativeByNode[id];
    if (native == null) return;
    _gateway.sendFloat(instanceId, native, inlet, value);
    _guiValueStale.add(id);
  }

  /// Drop an **integer** control value into a node's inlet — used by the
  /// bodies whose engine object registers an int handler on the inlet but no
  /// float one (`.t`, issue #439). The engine's inlet dispatch never coerces,
  /// so pushing such a state through [setControlValue] reaches nothing at all.
  void setControlInt(PatchNodeId id, {required int inlet, required int value}) {
    final native = _nativeByNode[id];
    if (native == null) return;
    _gateway.sendInt(instanceId, native, inlet, value);
    _guiValueStale.add(id);
  }

  /// Bang a node's inlet — used by trigger-style control bodies (`.b`,
  /// message) to fire into the graph. The `sendBang` companion to
  /// [setControlValue].
  void setControlBang(PatchNodeId id, {required int inlet}) {
    final native = _nativeByNode[id];
    if (native == null) return;
    _gateway.sendBang(instanceId, native, inlet);
    _guiValueStale.add(id);
  }

  /// Send a list (`0.2 0.8`) into a node's inlet — the multi-value controls'
  /// push (`.rslider`, `.multislider`) and a `.l`'s stored list (issue #469).
  void setControlList(
    PatchNodeId id, {
    required int inlet,
    required String list,
  }) {
    final native = _nativeByNode[id];
    if (native == null) return;
    _gateway.sendList(instanceId, native, inlet, list);
    _guiValueStale.add(id);
  }

  /// Send a selector message (`inc`, `store 3`, `clear`) into a node's inlet
  /// (issue #469).
  void sendControlMessage(
    PatchNodeId id, {
    required int inlet,
    required String message,
  }) {
    final native = _nativeByNode[id];
    if (native == null) return;
    _gateway.sendMessage(instanceId, native, inlet, message);
    _guiValueStale.add(id);
  }

  /// The live GUI display value of a node (`guiValue`) — what a control body
  /// (`.slider`, `.f`, `.i`, `.t`) shows. Empty for a node with no native
  /// handle or no display value.
  ///
  /// Answered from the last read — [refreshGuiValues]'s, normally — and read
  /// now (and remembered) only when there is none yet or a write through this
  /// controller has outdated it, so a woken body never reads the engine a
  /// second time in the same frame (issue #514): some reads are destructive.
  /// For a [GuiValueRead.cells] node it is the cells joined by spaces (the
  /// spelling `guiValue` itself uses), from the per-cell read rather than a
  /// whole-state one — the engine's one-read-form rule. A
  /// [GuiValueRead.display] node answers `''` without reading: its body draws
  /// from [displayStateOf].
  String guiValueOf(PatchNodeId id) {
    final native = _nativeByNode[id];
    if (native == null) return '';
    switch (_guiValueReadOf(id)) {
      case GuiValueRead.cells:
        return guiValueCellsOf(id).join(' ');
      case GuiValueRead.display:
        return '';
      case GuiValueRead.whole:
        break;
    }
    final cached = _guiValueByNode[id];
    if (cached != null && !_guiValueStale.contains(id)) return cached;
    _guiValueStale.remove(id);
    return _guiValueByNode[id] = _gateway.guiValue(instanceId, native);
  }

  // ─── display objects (issue #571) ───────────────────────────────────

  /// The engine's session sample rate in Hz (0 before it is up) — what a
  /// filter editor's response curve is drawn against (issue #485).
  double get sampleRate => _gateway.sampleRate;

  /// What a [GuiValueRead.display] node's object shows — a meter reading, a
  /// scope trace, a spectrum frame, ... — as the last poll read it, read now
  /// (and remembered) if no poll has yet or a write through this controller
  /// has outdated it. Null for a node with no native handle, a type with no
  /// display read, or an object the read does not answer for.
  PatchDisplayState? displayStateOf(PatchNodeId id) {
    final cached = _displayByNode[id];
    if (cached != null && !_guiValueStale.contains(id)) return cached;
    _guiValueStale.remove(id);
    final state = _readDisplay(id);
    if (state == null) {
      _displayByNode.remove(id);
    } else {
      _displayByNode[id] = state;
    }
    return state;
  }

  /// One typed display read of [id]'s object, through its descriptor's
  /// [NodeDescriptor.displayRead].
  PatchDisplayState? _readDisplay(PatchNodeId id) {
    final native = _nativeByNode[id];
    final node = graph.nodeById(id);
    if (native == null || node == null) return null;
    final read = NodeTypeRegistry.instance.find(node.type)?.displayRead;
    return read?.call(_gateway, instanceId, native);
  }

  // ─── GUI value protocol, per cell (issue #469) ──────────────────────

  /// The cells of a [GuiValueRead.cells] node's GUI state, as the last poll
  /// read them — read now (and remembered) if no poll has yet. Empty for a
  /// node with no native handle. Cells outside the node's [setGuiCellWindow]
  /// hold the last value read for them (`''` if never read).
  List<String> guiValueCellsOf(PatchNodeId id) {
    final cached = _guiCellsByNode[id];
    if (cached != null && !_guiValueStale.contains(id)) return cached;
    final native = _nativeByNode[id];
    if (native == null) return const [];
    _guiValueStale.remove(id);
    return _guiCellsByNode[id] = List.unmodifiable(
      _readCells(id, native, cached ?? const []),
    );
  }

  /// How many cells [id]'s GUI state has (1 for a scalar control) — from the
  /// same read as [guiValueCellsOf].
  int guiValueCountOf(PatchNodeId id) => guiValueCellsOf(id).length;

  /// Cell [index] of [id]'s GUI state, or `''` past the end — from the same
  /// read as [guiValueCellsOf].
  String guiValueCellOf(PatchNodeId id, int index) {
    final cells = guiValueCellsOf(id);
    return index >= 0 && index < cells.length ? cells[index] : '';
  }

  /// Limit the per-cell poll of [id] to cells `[start, end)` — the ones a large
  /// control (`.kslider`, `.multislider`) actually repaints. `null` for both
  /// reads every cell again. The window is clamped to the live count at each
  /// read, so it may run past a bank that has since shrunk.
  void setGuiCellWindow(PatchNodeId id, {int? start, int? end}) {
    if (start == null && end == null) {
      _guiCellWindowByNode.remove(id);
      return;
    }
    _guiCellWindowByNode[id] = (math.max(0, start ?? 0), end ?? 1 << 30);
  }

  /// Whether [id]'s object takes its own GUI state back, so [restoreGuiValueOf]
  /// and [setGuiValueCell] can reach it.
  bool guiValueIsSettableOf(PatchNodeId id) {
    final native = _nativeByNode[id];
    if (native == null) return false;
    return _gateway.guiValueIsSettable(instanceId, native);
  }

  /// Put a whole GUI state (as `guiValue` spells it) back into [id]'s object —
  /// sent as a list on inlet 0, so it passes the object's clamps and may emit.
  /// Returns whether it was sent (false for an unsettable or unbound node).
  bool restoreGuiValueOf(PatchNodeId id, String state) {
    final native = _nativeByNode[id];
    if (native == null) return false;
    final sent = _gateway.restoreGuiValue(instanceId, native, state);
    if (sent) _guiValueStale.add(id);
    return sent;
  }

  /// Write cell [index] of [id]'s GUI state (`set <index> <value>`). Returns
  /// whether it was sent (false for an unsettable or unbound node, or an index
  /// outside the live count).
  bool setGuiValueCell(PatchNodeId id, int index, String value) {
    final native = _nativeByNode[id];
    if (native == null) return false;
    final sent = _gateway.setGuiValueAt(instanceId, native, index, value);
    if (sent) _guiValueStale.add(id);
    return sent;
  }

  /// Read [id]'s cell count, then the cells in its window, carrying
  /// [previous] values over for the cells outside it.
  List<String> _readCells(PatchNodeId id, int native, List<String> previous) {
    final count = _gateway.guiValueCount(instanceId, native);
    final (start, end) = _guiCellWindowByNode[id] ?? (0, count);
    final from = math.min(start, count);
    final to = math.min(end, count);
    return [
      for (var i = 0; i < count; i++)
        if (i >= from && i < to)
          _gateway.guiValueAt(instanceId, native, i)
        else
          i < previous.length ? previous[i] : '',
    ];
  }

  GuiValueRead _guiValueReadOf(PatchNodeId id) {
    final node = graph.nodeById(id);
    if (node == null) return GuiValueRead.whole;
    return NodeTypeRegistry.instance.find(node.type)?.guiValueRead ??
        GuiValueRead.whole;
  }

  /// The creation-argument string a node was last made / reconfigured with —
  /// what the params dialog seeds its fields from and what
  /// [SetPatchParamsCommand] captures for undo.
  String argsOf(PatchNodeId id) => _argsByNode[id] ?? '';

  /// The decoration GUI property [key] of [id] ([PatchGuiProperty]) — `''`
  /// when it was never set.
  String guiPropertyOf(PatchNodeId id, String key) =>
      _guiByNode[id]?[key] ?? '';

  /// The width a note was resized to, or null for one that never was (it then
  /// shrink-wraps up to [PatchNoteMetrics.defaultWidth]).
  double? noteWidthOf(PatchNodeId id) =>
      double.tryParse(guiPropertyOf(id, PatchGuiProperty.width));

  /// The swatch token name a note was coloured with (`note-amber`, ...), or
  /// `''` for the plain paper look (issue #511).
  String noteColorOf(PatchNodeId id) =>
      guiPropertyOf(id, PatchGuiProperty.background);

  /// Colour the note at [id] with the swatch token [name] (`''` clears it back
  /// to the plain look) as one journaled, undoable step. A no-op for anything
  /// that is not a note, and for a colour it already has.
  void setNoteColor(PatchNodeId id, String name) {
    final node = graph.nodeById(id);
    if (node == null || !PatchTypeName.isNote(node.type)) return;
    if (noteColorOf(id) == name) return;
    undoScope.run(
      SetPatchGuiPropertyCommand(
        this,
        id,
        key: PatchGuiProperty.background,
        value: name,
        label: name.isEmpty ? 'clear note colour' : 'colour note',
      ),
    );
  }

  // ─── keyboard range and velocity (issue #515) ────────────────────────

  /// The keys the `.kslider` at [id] shows — its [PatchGuiProperty.keyLow] /
  /// [PatchGuiProperty.keyHigh] decoration, or the default range.
  KeyboardLayout keyboardLayoutOf(PatchNodeId id) => KeyboardLayout.fromGui(
    guiPropertyOf(id, PatchGuiProperty.keyLow),
    guiPropertyOf(id, PatchGuiProperty.keyHigh),
  );

  /// The fixed velocity (1–127) every press on the `.kslider` at [id] plays
  /// at, or null when a press plays by its depth down the key.
  int? keyboardVelocityOf(PatchNodeId id) {
    final stored = int.tryParse(
      guiPropertyOf(id, PatchGuiProperty.keyVelocity).trim(),
    );
    if (stored == null || stored < 1) return null;
    return math.min(stored, MidiPitch.maxVelocity);
  }

  bool _isKeyboard(PatchNodeId id) =>
      graph.nodeById(id)?.type == PatchObjectTypes.gKslider;

  /// Show [range] on the `.kslider` at [id], as one journaled, undoable step
  /// that moves both ends together. The default range is stored as no range
  /// at all, so a keyboard put back to it saves exactly as a fresh one. A
  /// no-op for anything else, and for the range it already shows.
  void setKeyboardRange(PatchNodeId id, KeyboardLayout range) {
    if (!_isKeyboard(id)) return;
    final now = keyboardLayoutOf(id);
    if (now.low == range.low && now.high == range.high) return;
    undoScope.run(
      SetPatchGuiPropertiesCommand(
        this,
        id,
        values: {
          PatchGuiProperty.keyLow: range.isDefault ? '' : '${range.low}',
          PatchGuiProperty.keyHigh: range.isDefault ? '' : '${range.high}',
        },
        label: 'keyboard range',
      ),
    );
  }

  /// Make every press on the `.kslider` at [id] play at [velocity] (held to
  /// 1–127), or by its depth down the key for null — one journaled step. A
  /// no-op for anything else, and for the velocity it already plays.
  void setKeyboardVelocity(PatchNodeId id, int? velocity) {
    if (!_isKeyboard(id)) return;
    final fixed = velocity?.clamp(1, MidiPitch.maxVelocity);
    if (keyboardVelocityOf(id) == fixed) return;
    undoScope.run(
      SetPatchGuiPropertyCommand(
        this,
        id,
        key: PatchGuiProperty.keyVelocity,
        value: fixed == null ? '' : '$fixed',
        label: fixed == null
            ? 'keyboard velocity by depth'
            : 'keyboard velocity',
      ),
    );
  }

  // ─── width resize: notes (issue #488) and list boxes (#533) ──────────

  /// Whether a node of [type] has a right edge that resizes its width — a
  /// note (its wrap width, issue #488) or a `.l` list box (#533), both stored
  /// as [PatchGuiProperty.width].
  static bool isWidthResizable(String type) =>
      PatchTypeName.isNote(type) || type == PatchObjectTypes.gList;

  /// The stored width of a resized `.l` list box, or null for one that never
  /// was (it then opens at [PatchListBox.defaultWidth]).
  double? listBoxWidthOf(PatchNodeId id) =>
      double.tryParse(guiPropertyOf(id, PatchGuiProperty.width));

  /// Start a right-edge resize of the note or list box at [id], remembering
  /// the width it had so the release journals one step and a cancel can
  /// restore it. A no-op for anything else ([isWidthResizable]).
  void beginWidthResize(PatchNodeId id) {
    final node = graph.nodeById(id);
    if (node == null || !isWidthResizable(node.type)) return;
    _resizing = id;
    _resizeOrigin = guiPropertyOf(id, PatchGuiProperty.width);
  }

  /// Show the in-flight resize at [width] — live, unjournaled, held to the
  /// range of what is being resized ([PatchNoteMetrics] or [PatchListBox]).
  void previewWidth(double width) {
    final id = _resizing;
    if (id == null) return;
    final node = graph.nodeById(id);
    if (node == null) return;
    final clamped = PatchTypeName.isNote(node.type)
        ? PatchNoteMetrics.clampWidth(width)
        : PatchListBox.clampWidth(width);
    setGuiPropertyPrimitive(id, PatchGuiProperty.width, _formatWidth(clamped));
  }

  /// Finish the resize: one journaled [SetPatchGuiPropertyCommand] from the
  /// width the press found, so a single `Ctrl+Z` puts the node back. A release
  /// that ended where it started records nothing.
  void endWidthResize() {
    final id = _resizing;
    _resizing = null;
    if (id == null) return;
    final now = guiPropertyOf(id, PatchGuiProperty.width);
    if (now == _resizeOrigin) return;
    final isNote = PatchTypeName.isNote(graph.nodeById(id)?.type ?? '');
    undoScope.run(
      SetPatchGuiPropertyCommand(
        this,
        id,
        key: PatchGuiProperty.width,
        value: now,
        previous: _resizeOrigin,
        label: isNote ? 'resize note' : 'resize list box',
      ),
    );
  }

  /// Drop an in-flight resize and put the width back — a cancelled gesture is
  /// not an edit.
  void abortWidthResize() {
    final id = _resizing;
    _resizing = null;
    if (id == null) return;
    setGuiPropertyPrimitive(id, PatchGuiProperty.width, _resizeOrigin);
  }

  /// Whole pixels, written without a trailing `.0` — what lands in the dump.
  static String _formatWidth(double width) => width.round().toString();

  // ─── live display refresh (issue #357) ───────────────────────────────

  /// Whether this patch holds any node whose body renders the engine's
  /// `guiValue` ([NodeDescriptor.readsGuiValue]) — the gate the surface's
  /// refresh runs on, so a patch of plain objects schedules no polling at all.
  bool get hasGuiValueNodes => graph.nodes.any(_readsGuiValue);

  /// Re-read the engine's display value for every node whose body renders one
  /// and wake the ones whose value **changed**. Returns how many were woken.
  ///
  /// The Dart side never hears about a value that arrives over a *cable*: the
  /// native object updates and nothing on the canvas knows, so a body that only
  /// re-read after its own push showed a stale number the moment the graph did
  /// anything by itself (issue #357). This closes that loop by asking — driven
  /// by the surface's `PatchGuiPoller` while the patcher is on screen, and by
  /// nothing at all while it is not.
  ///
  /// Two economies keep an idle patch free: only [_readsGuiValue] nodes are
  /// read, and only a value different from the last one seen — or the first
  /// read after a write through this controller — raises
  /// [PatchNode.markGuiValueChanged]. A patch nobody is driving therefore
  /// repaints nothing, however long the poll runs.
  ///
  /// This read is the frame's only one for a [GuiValueRead.whole] node: the
  /// body it wakes answers from it through [guiValueOf] (issue #514).
  ///
  /// If the gateway ever grows a cheaper change signal (a per-object dirty flag
  /// from `dart-yse`), it swaps in behind this one method — the surface, the
  /// nodes and the bodies stay as they are.
  int refreshGuiValues() {
    var woken = 0;
    for (final node in graph.nodes) {
      if (!_readsGuiValue(node)) continue;
      switch (_guiValueReadOf(node.id)) {
        case GuiValueRead.cells:
          if (_refreshCells(node)) woken++;
          continue;
        case GuiValueRead.display:
          if (_refreshDisplay(node)) woken++;
          continue;
        case GuiValueRead.whole:
          break;
      }
      final native = _nativeByNode[node.id];
      if (native == null) continue;
      final value = _gateway.guiValue(instanceId, native);
      final previous = _guiValueByNode[node.id] ?? '';
      _guiValueByNode[node.id] = value;
      // A write nobody has read back since leaves the body showing its own
      // optimistic guess, which the engine may have overruled — so the read
      // after it wakes the node even when it matches the last one.
      final written = _guiValueStale.remove(node.id);
      if (previous == value && !written) continue;
      node.markGuiValueChanged();
      woken++;
    }
    return woken;
  }

  /// The per-cell poll of one [GuiValueRead.cells] node: re-read its count and
  /// windowed cells, and wake it if any of them (or the count) moved. Returns
  /// whether it was woken. A node never read before compares against an empty
  /// state, like the whole-value path.
  bool _refreshCells(PatchNode node) {
    final native = _nativeByNode[node.id];
    if (native == null) return false;
    final previous = _guiCellsByNode[node.id] ?? const <String>[];
    final cells = List<String>.unmodifiable(
      _readCells(node.id, native, previous),
    );
    _guiCellsByNode[node.id] = cells;
    _guiValueStale.remove(node.id);
    if (listEquals(previous, cells)) return false;
    node.markGuiValueChanged();
    return true;
  }

  /// The poll of one [GuiValueRead.display] node: one typed read, and a wake
  /// when it shows something the last one did not
  /// ([PatchDisplayState.showsSameAs] — a frame-number compare for a trace or
  /// a frame, so an analyser between frames costs no repaint). Returns whether
  /// it was woken.
  bool _refreshDisplay(PatchNode node) {
    final state = _readDisplay(node.id);
    final previous = state == null
        ? _displayByNode.remove(node.id)
        : _displayByNode[node.id];
    if (state != null) _displayByNode[node.id] = state;
    final written = _guiValueStale.remove(node.id);
    if (state == null && previous == null && !written) return false;
    if (state != null &&
        previous != null &&
        !written &&
        state.showsSameAs(previous)) {
      return false;
    }
    node.markGuiValueChanged();
    return true;
  }

  /// Whether [node]'s registered body displays a `guiValue`. An object box
  /// prints its creation arguments instead — which only a journaled
  /// `setParams` changes — so it is never polled.
  static bool _readsGuiValue(PatchNode node) =>
      NodeTypeRegistry.instance.find(node.type)?.readsGuiValue ?? false;

  // ─── typed-pin queries (drag-time compatibility) ─────────────────────

  /// The data type an outlet emits (`OutType`), read from the object catalogue
  /// and falling back to the reified port kind for uncatalogued types.
  PatchOutletType outletTypeOf(PatchPortId boxSource) {
    final source = resolvePin(boxSource);
    if (source == null) return PatchOutletType.invalid;
    final node = graph.nodeById(source.nodeId);
    if (node == null) return PatchOutletType.invalid;
    final desc = _catalogue[node.type];
    if (desc != null && source.index < desc.outlets.length) {
      return desc.outlets[source.index].type;
    }
    if (source.index < node.outputs.length) {
      return switch (node.outputs[source.index].kind) {
        PatchPortKind.audio => PatchOutletType.buffer,
        PatchPortKind.link => PatchOutletType.link,
        PatchPortKind.control => PatchOutletType.float,
      };
    }
    return PatchOutletType.invalid;
  }

  /// The message kinds an inlet accepts, from the catalogue (falling back to
  /// the reified port kind for uncatalogued types).
  Set<PatchInletAccept> inletAcceptsOf(PatchPortId boxTarget) {
    final target = resolvePin(boxTarget);
    if (target == null) return const {};
    final node = graph.nodeById(target.nodeId);
    if (node == null) return const {};
    final desc = _catalogue[node.type];
    if (desc != null && target.index < desc.inlets.length) {
      return desc.inlets[target.index].accepts;
    }
    if (target.index < node.inputs.length) {
      return node.inputs[target.index].kind == PatchPortKind.audio
          ? const {PatchInletAccept.buffer}
          : const {
              PatchInletAccept.float,
              PatchInletAccept.integer,
              PatchInletAccept.bang,
              PatchInletAccept.list,
            };
    }
    return const {};
  }

  /// Whether a cable from [source] to [target] is a *legal authoring gesture*.
  /// Drives inlet highlighting and drop acceptance — unlike [connect], which is
  /// deliberately permissive. [checkConnect] says why one is not.
  bool canConnect(PatchPortId source, PatchPortId target) =>
      checkConnect(source, target) == PatchConnectResult.ok;

  /// What would become of a cable from [boxSource] to [boxTarget], without
  /// wiring it: [PatchConnectResult.ok], or the reason it would be refused.
  ///
  /// The types have to fit ([patchPinsCompatible]); that is Phi's own rule.
  /// The others are the engine's (libYSE 3.2), asked here of the mirror so a
  /// drag lights up only what a drop will take (issue #666): no duplicate, one
  /// link per `~tapout`, and no signal loop ([closesSignalLoop]). Several
  /// signal cables into one inlet are fine, the engine sums them. The engine
  /// still has the last word on the drop itself (issue #484), and a cord
  /// across a `~poly` or `~pfft` boundary is left to it: no window shows both
  /// ends of one.
  ///
  /// Either end may be a pin of a subpatch box (issue #481): it stands for the
  /// boundary object claiming it ([resolvePin]), and a pin nothing claims
  /// cannot be wired.
  PatchConnectResult checkConnect(
    PatchPortId boxSource,
    PatchPortId boxTarget,
  ) {
    final cable = _cableFor(boxSource, boxTarget);
    if (cable == null) return PatchConnectResult.invalidPin;
    final PatchCable(:source, :target) = cable;
    final type = outletTypeOf(source);
    if (!patchPinsCompatible(type, inletAcceptsOf(target))) {
      return type == PatchOutletType.link
          ? PatchConnectResult.linkTarget
          : PatchConnectResult.incompatible;
    }
    if (graph.cables.contains(cable)) return PatchConnectResult.duplicate;
    if (_kindOf(source) == PatchPortKind.link &&
        graph.cables.any(
          (c) => c.target == target && _kindOf(c.source) == PatchPortKind.link,
        )) {
      return PatchConnectResult.linkOccupied;
    }
    if (closesSignalLoop(source, target)) return PatchConnectResult.signalLoop;
    // A message cable from an object to itself: the engine would take it, the
    // canvas has no way to draw it.
    if (source.nodeId == target.nodeId) return PatchConnectResult.incompatible;
    return PatchConnectResult.ok;
  }

  /// Whether a cable from [boxSource] to [boxTarget] is a **signal** cable
  /// that would close a signal loop: one whose target already reaches its
  /// source through signal cables. Since libYSE 3.2 the engine refuses such a
  /// cable, as it could never render; a feedback path goes through `~tapin` /
  /// `~tapout` instead.
  ///
  /// The engine's own rule, object by object. Neither a message cable nor a
  /// `~tapin`'s link is a signal cable, so feedback through a delay line closes
  /// no loop, and neither does a path broken by an object that sends messages
  /// (a `~snapshot`).
  bool closesSignalLoop(PatchPortId boxSource, PatchPortId boxTarget) {
    final source = resolvePin(boxSource);
    final target = resolvePin(boxTarget);
    if (source == null || target == null) return false;
    if (!_isSignalCable(source, target)) return false;
    final successors = _signalSuccessors();
    final seen = <PatchNodeId>{target.nodeId};
    final pending = [target.nodeId];
    while (pending.isNotEmpty) {
      final at = pending.removeLast();
      if (at == source.nodeId) return true;
      for (final next in successors[at] ?? const <PatchNodeId>[]) {
        if (seen.add(next)) pending.add(next);
      }
    }
    return false;
  }

  /// The nodes each node feeds through signal cables. Kept until the graph
  /// changes: a drag asks [closesSignalLoop] about every inlet in the window on
  /// every pointer move.
  Map<PatchNodeId, List<PatchNodeId>> _signalSuccessors() {
    final kept = _signalSuccessorsAt;
    if (kept != null && kept.version == graph.version) return kept.successors;
    final successors = <PatchNodeId, List<PatchNodeId>>{};
    for (final c in graph.cables) {
      if (!_isSignalCable(c.source, c.target)) continue;
      successors.putIfAbsent(c.source.nodeId, () => []).add(c.target.nodeId);
    }
    _signalSuccessorsAt = (version: graph.version, successors: successors);
    return successors;
  }

  ({int version, Map<PatchNodeId, List<PatchNodeId>> successors})?
  _signalSuccessorsAt;

  bool _isSignalCable(PatchPortId source, PatchPortId target) =>
      _kindOf(source) == PatchPortKind.audio &&
      _kindOf(target) == PatchPortKind.audio;

  /// What [port] carries, as the engine last reported it; null when there is
  /// no such port.
  PatchPortKind? _kindOf(PatchPortId port) {
    final node = graph.nodeById(port.nodeId);
    if (node == null) return null;
    final ports = port.side == PatchPortSide.output
        ? node.outputs
        : node.inputs;
    return port.index < ports.length ? ports[port.index].kind : null;
  }

  // ─── selection ───────────────────────────────────────────────────────

  /// Select a single node — or, with [additive] (shift-click), toggle its
  /// membership in the current selection.
  ///
  /// A shift-click in another window than the selection's starts a fresh
  /// selection there: one selection never spans two windows (issue #481).
  void selectNode(PatchNodeId id, {bool additive = false}) {
    final scope = containerOf(id);
    if (!additive ||
        graph.selectedNodes.any((other) => containerOf(other) != scope)) {
      graph.selectNodes({id});
      return;
    }
    graph.toggleNode(id);
  }

  void selectNodes(Set<PatchNodeId> ids) => graph.selectNodes(ids);

  void selectCable(PatchCable cable) => graph.selectCable(cable);

  void clearSelection() => graph.clearSelection();

  // ─── gesture entry points (journaled onto [undoScope]) ───────────────

  /// Start a body drag from [primary]. If [primary] isn't already selected it
  /// becomes the sole selection; the whole selection then drags together.
  void beginNodeDrag(PatchNodeId primary) {
    if (!graph.isNodeSelected(primary)) graph.selectNodes({primary});
    beginSelectionMove(anchor: primary);
  }

  /// Capture the current selection's origins so [dragSelectedBy] can preview a
  /// move and [endNodeDrag] can journal it as one step.
  ///
  /// The pointer enters through [beginNodeDrag], which adds the "the node under
  /// the press joins the selection" rule on top; the **keyboard nudge** (issue
  /// #368) enters here, because an arrow key has no node under it — it moves
  /// whatever is already selected, and calling this repeatedly during one
  /// keypress burst would throw away the origins the burst is measured from, so
  /// the canvas calls it once per burst.
  ///
  /// A no-op with nothing selected: a move of no nodes has no origins to keep,
  /// and leaving [_dragStart] empty is exactly what makes [endNodeDrag] journal
  /// nothing.
  void beginSelectionMove({PatchNodeId? anchor}) {
    final ids = graph.selectedNodes;
    _dragAnchor = anchor ?? (ids.isEmpty ? null : ids.first);
    _dragStart
      ..clear()
      ..addEntries(
        ids.map(
          (id) => MapEntry(id, graph.nodeById(id)?.position ?? Offset.zero),
        ),
      );
  }

  /// Whether a move (drag or nudge) is currently in flight — the canvas reads
  /// it to tell a nudge burst that is still open from one already committed.
  bool get isMovingNodes => _dragStart.isNotEmpty;

  /// Preview the in-flight drag by shifting every dragged node live — no
  /// gateway write, no command; the release commits one [MovePatchNodesCommand].
  void dragSelectedBy(Offset delta) {
    for (final id in _dragStart.keys) {
      final n = graph.nodeById(id);
      if (n != null) n.moveTo(n.position + delta);
    }
  }

  /// Abandon an in-flight body drag: put every dragged node back where the
  /// press found it and journal **nothing**.
  ///
  /// [endNodeDrag]'s counterpart for a gesture that never gets its release — a
  /// cancelled pointer (the window loses capture, a system drag takes over).
  /// Such a gesture is not an edit the user made, so committing the half-move
  /// it happened to reach would both leave the nodes somewhere nobody chose and
  /// put a step on the undo stack that never happened (issue #355). Safe to
  /// call with no drag in flight.
  void abortNodeDrag() {
    if (_dragStart.isEmpty) return;
    _dragStart.forEach((id, start) => graph.nodeById(id)?.moveTo(start));
    _dragStart.clear();
    _dragAnchor = null;
  }

  /// Commit the body drag: journal one move for the whole selection (nothing
  /// when the net movement is zero).
  ///
  /// With [snapToGrid] the drop quantises to the canvas's minor grid (issue
  /// #368) — the anchor node lands on the nearest
  /// [PatchCanvasConstants.gridCell] and everything dragged with it shifts by
  /// that same offset. Snapping happens **here** rather than during the drag so
  /// the node stays glued to the pointer while it is moving, and only the drop
  /// is disciplined; and it lands in the journaled destination, so undo and
  /// redo walk the snapped positions instead of re-snapping on replay.
  void endNodeDrag({bool snapToGrid = false}) {
    if (_dragStart.isEmpty) return;
    final adjust = snapToGrid ? _snapAdjustment() : Offset.zero;
    final from = <PatchNodeId, Offset>{};
    final to = <PatchNodeId, Offset>{};
    var moved = false;
    _dragStart.forEach((id, start) {
      final n = graph.nodeById(id);
      if (n == null) return;
      final end = n.position + adjust;
      from[id] = start;
      to[id] = end;
      if (end != start) moved = true;
    });
    _dragStart.clear();
    _dragAnchor = null;
    if (!moved) {
      // Nothing to journal — but a snap that cancelled the gesture out (a short
      // drag off an on-grid node, quantised straight back) still has to put the
      // live nodes on the position the drop decided, not on the one the preview
      // last drew them at.
      if (adjust != Offset.zero) from.forEach(placeNode);
      return;
    }
    undoScope.run(MovePatchNodesCommand(this, from: from, to: to));
  }

  /// How far the whole moved set has to shift for the anchor node to sit on the
  /// grid. Zero when the anchor is gone (deleted mid-gesture) — a move that
  /// cannot be measured is better left where the pointer put it.
  Offset _snapAdjustment() {
    final id = _dragAnchor ?? _dragStart.keys.first;
    final anchor = graph.nodeById(id);
    if (anchor == null) return Offset.zero;
    return _snap(anchor.position) - anchor.position;
  }

  /// The nearest minor-grid point to [p] — the same 16px lattice the grid
  /// backdrop paints and the state-machine canvas snaps to.
  static Offset _snap(Offset p) {
    const step = PatchCanvasConstants.gridCell;
    return Offset(
      (p.dx / step).roundToDouble() * step,
      (p.dy / step).roundToDouble() * step,
    );
  }

  /// Author a cable from the canvas (design §6). Anything but
  /// [PatchConnectResult.ok] leaves the graph untouched: the drop does not fit
  /// ([checkConnect]) or the engine refuses the cable (issue #484), and the
  /// canvas says which.
  ///
  /// The cable is wired first and journaled only once the engine has it, so a
  /// refused drop leaves no empty step on the undo stack.
  PatchConnectResult connectViaGesture(PatchPortId source, PatchPortId target) {
    final check = checkConnect(source, target);
    if (check != PatchConnectResult.ok) return check;
    final cable = _cableFor(source, target)!;
    final result = _wire(cable);
    if (result.isWired) undoScope.record(ConnectCableCommand(this, cable));
    return result;
  }

  // ─── cable re-routing (issue #359) ───────────────────────────────────

  /// The cable currently detached by a re-route gesture, or null. The canvas
  /// reads it to tell a *re-route* release apart from a plain connect.
  PatchCable? get reroutingCable => _reroutingCable;

  /// Detach [cable] and start dragging the end that is **not** [anchor], so the
  /// free end follows the pointer while [anchor] stays put.
  ///
  /// Unjournaled on purpose: a detach is only half a gesture. The release
  /// decides what actually happened — [rerouteViaGesture] for a drop on a port,
  /// [dropReroutedCable] for a drop on nothing, [abortCableReroute] for a
  /// gesture that never finished — and journals *that*, once.
  void beginCableReroute(PatchCable cable, {required PatchPortId anchor}) {
    abortCableReroute();
    _reroutingCable = cable;
    removeCablePrimitive(cable);
    graph.beginCableDrag(anchor);
  }

  /// Put a detached cable back exactly as it was and forget the gesture.
  ///
  /// The cancel path ([PatcherCanvas]'s `_resetGesture`): a pointer torn away
  /// mid-re-route never delivers its release, and a cable that quietly vanished
  /// because the window lost capture is the worst possible outcome. Safe to
  /// call with no re-route in flight.
  void abortCableReroute() {
    final cable = _reroutingCable;
    _reroutingCable = null;
    if (cable != null) addCablePrimitive(cable);
  }

  /// Commit a re-route onto [boxSource] → [boxTarget] as one journaled step.
  /// Anything but [PatchConnectResult.ok] leaves the cable where it was: the
  /// drop does not fit, or the engine refuses it (issue #484), and the canvas
  /// says which.
  ///
  /// The drop is judged with the old cable still detached, which is how the
  /// drag was highlighted: a `~tapout` whose link is being moved to another
  /// `~tapin` is free to take the new one.
  PatchConnectResult rerouteViaGesture(
    PatchPortId boxSource,
    PatchPortId boxTarget,
  ) {
    final old = _reroutingCable;
    _reroutingCable = null;
    if (old == null) return PatchConnectResult.failed;
    final next = _cableFor(boxSource, boxTarget);
    // Dropped back on the port it came from: nothing changed, so nothing is
    // journaled.
    if (next == old) {
      addCablePrimitive(old);
      return PatchConnectResult.ok;
    }
    final check = checkConnect(boxSource, boxTarget);
    // Moved first and journaled only once the engine has the new cable.
    final result = check == PatchConnectResult.ok ? _wire(next!) : check;
    if (result != PatchConnectResult.ok) {
      addCablePrimitive(old);
      return result;
    }
    undoScope.record(RerouteCableCommand(this, from: old, to: next!));
    return result;
  }

  /// Drop a detached cable for good — the drag was released over empty canvas.
  /// Journaled as a plain delete, so `Ctrl+Z` re-wires it.
  void dropReroutedCable() {
    final cable = _reroutingCable;
    _reroutingCable = null;
    if (cable == null) return;
    addCablePrimitive(cable);
    undoScope.run(DeleteCableCommand(this, cable));
  }

  /// Delete the current selection: the selected cable, or the selected nodes
  /// with their cables. A no-op when nothing is selected.
  void deleteSelection() {
    final cable = graph.selectedCable;
    if (cable != null) {
      undoScope.run(DeleteCableCommand(this, cable));
      return;
    }
    final ids = graph.selectedNodes;
    if (ids.isEmpty) return;
    undoScope.run(DeletePatchNodesCommand(this, ids));
  }

  /// Duplicate the selected nodes (and their intra-selection cables) one grid
  /// step down-right; the copies become the selection. A no-op with no nodes
  /// selected.
  void duplicateSelection() {
    final ids = graph.selectedNodes;
    if (ids.isEmpty) return;
    const step = PatchCanvasConstants.gridCell;
    undoScope.run(
      DuplicatePatchSelectionCommand(
        this,
        sourceIds: ids,
        offset: const Offset(step, step),
      ),
    );
  }

  /// Copy the selected nodes — and every cable with *both* endpoints in the
  /// selection — into the [clipboard] (`Ctrl+C`, issue #435).
  ///
  /// Captures full [PatchNodeSpec]s and index-keyed cables, so the copy is
  /// self-contained: it pastes after the originals are deleted, and into a
  /// different patch when the clipboard is shared. Copying is not an edit —
  /// nothing is journaled — and an empty selection is a no-op that leaves the
  /// previous copy intact.
  ///
  /// A subpatch box is copied **with its contents** (issue #481), every
  /// object inside it recorded under the index of the box it sits in.
  void copySelection() {
    final selected = graph.selectedNodes;
    if (selected.isEmpty) return;
    final order = subtreeOf(selected);
    final index = {for (var i = 0; i < order.length; i++) order[i]: i};
    clipboard.set(
      PatchClipboardData(
        nodes: [for (final id in order) captureSpec(id)],
        containers: [
          for (final id in order)
            selected.contains(id) ? null : index[containerOf(id)],
        ],
        cables: [
          for (final c in cablesWithin(index.keys.toSet()))
            PatchClipboardCable(
              sourceNode: index[c.source.nodeId]!,
              sourceOutlet: c.source.index,
              targetNode: index[c.target.nodeId]!,
              targetInlet: c.target.index,
              kind: c.kind,
            ),
        ],
      ),
    );
  }

  /// Paste the clipboard's fragment as one journaled step (`Ctrl+V`, issue
  /// #435); the pasted set becomes the selection, ready to drag. Each repeated
  /// paste of the same copy lands one grid step further down-right — the
  /// duplicate offset, per generation — so copies never stack on the same
  /// spot. A no-op while the clipboard is empty.
  ///
  /// [container] is the window the paste lands in: a subpatch box, or null
  /// for the top level (issue #481).
  ///
  /// A fragment holding something that cannot go there ([placementProblem]:
  /// a boundary object straight into a `~pfft` or `~poly`, a `~poly` or a
  /// `~dac` anywhere inside one) is not pasted at all, and the reason is
  /// [announce]d (issues #608, #622).
  void pasteClipboard({PatchNodeId? container}) {
    final data = clipboard.data;
    if (data == null || data.isEmpty) return;
    final problem = _pasteProblem(data, container);
    if (problem != null) {
      announce(problem);
      return;
    }
    final step = PatchCanvasConstants.gridCell * clipboard.takePasteStep();
    undoScope.run(
      PastePatchClipboardCommand(
        this,
        data: data,
        offset: Offset(step, step),
        container: container,
      ),
    );
  }

  /// The first [placementProblem] an object of [data] meets when pasted into
  /// [container]: each one checked against the boxes it lands in, those of
  /// the fragment around it first.
  String? _pasteProblem(PatchClipboardData data, PatchNodeId? container) {
    final around = enclosingTypesOf(container);
    for (var i = 0; i < data.nodes.length; i++) {
      final enclosing = <String>[];
      for (int? at = data.containers[i]; at != null; at = data.containers[at]) {
        enclosing.add(data.nodes[at].type);
      }
      final problem = PatchContainers.placementProblem(data.nodes[i].type, [
        ...enclosing,
        ...around,
      ]);
      if (problem != null) return problem;
    }
    return null;
  }

  /// Apply a new creation-argument string to a node — typed into its object box
  /// on the canvas (design §7, issue #382) — journaled as one
  /// [SetPatchParamsCommand] so Ctrl+Z restores the prior parameters. A no-op
  /// when the args are unchanged, so opening the box and pressing Enter without
  /// an edit records nothing.
  void applyParams(PatchNodeId id, String args) {
    if (argsOf(id) == args) return;
    undoScope.run(SetPatchParamsCommand(this, id, args));
  }

  /// Commit what was typed into an object box — the one entry point Enter comes
  /// through, whichever of the two edits it turns out to be (design §7).
  ///
  /// The box hands back a resolved catalogue entry and a checked argument
  /// string, and the *type* decides which edit this is:
  /// - **Same type** — new arguments for the object that is there: one journaled
  ///   [applyParams], unchanged since issue #382, and a no-op when the arguments
  ///   did not move either.
  /// - **A different type** (issue #383) — typing `saw 300` over a `sine 300`.
  ///   The engine cannot turn one object into another, so the native object is
  ///   replaced; the node keeps its id, its position and its selection, and
  ///   carries over every cable the new object still has room for
  ///   ([retypeNodePrimitive]). One journaled step, so a single `Ctrl+Z` puts
  ///   the old object *and* every dropped cable back.
  ///
  /// Returns how many connections the retype could not carry — zero for an
  /// argument edit, and what the canvas says out loud when it is not, since a
  /// retype that silently drops two cables is discovered an hour later.
  int applyBoxEdit(
    PatchNodeId id, {
    required PatchObjectDescriptor desc,
    required String args,
  }) {
    final node = graph.nodeById(id);
    if (node == null) return 0;
    // Typing a definition's address over a box re-points it (issue #553).
    final instance = _instanceBoxFor(desc);
    if (instance != null) {
      return applyBoxEdit(id, desc: instance.desc, args: instance.args);
    }
    if (node.type == desc.type) {
      applyParams(id, args);
      return 0;
    }
    if (!canRetype(id, desc.type)) return 0;
    final problem = placementProblem(desc.type, node.container);
    if (problem != null) {
      announce(problem);
      return 0;
    }
    final command = RetypePatchObjectCommand(
      this,
      id: id,
      desc: desc,
      args: args,
    );
    undoScope.run(command);
    return command.droppedCount;
  }

  /// Whether the object at [id] may become a [type]. Not a box that holds
  /// anything: the engine would take its whole contents down with the old
  /// object (issues #481, #608).
  bool canRetype(PatchNodeId id, String type) {
    final node = graph.nodeById(id);
    if (node == null) return false;
    if (node.type == type || !PatchContainers.isContainer(node.type)) {
      return true;
    }
    // A definition's address names a box too, so the contents stay (issue #553).
    if (PatchAbstraction.addressOfType(type) != null) return true;
    return !graph.nodes.any((n) => n.container == id);
  }

  void undo() => undoScope.undo();

  void redo() => undoScope.redo();

  // ─── primitives (called by the gesture commands) ─────────────────────

  /// Place [id] at [position] and persist to the native GUI properties.
  void placeNode(PatchNodeId id, Offset position) {
    final n = graph.nodeById(id);
    if (n == null) return;
    n.moveTo(position);
    final native = _nativeByNode[id];
    if (native != null) _gateway.setNodePosition(instanceId, native, position);
  }

  /// Set (or, with an empty [value], clear) the decoration GUI property [key]
  /// of [id] on the native object and the mirror, and re-seat the box — a
  /// note's width is its wrap, so its height follows. The primitive
  /// [SetPatchGuiPropertyCommand] and the live resize preview write through.
  void setGuiPropertyPrimitive(PatchNodeId id, String key, String value) {
    final node = graph.nodeById(id);
    if (node == null) return;
    final gui = _guiByNode.putIfAbsent(id, () => {});
    value.isEmpty ? gui.remove(key) : gui[key] = value;
    if (gui.isEmpty) _guiByNode.remove(id);
    final native = _nativeByNode[id];
    if (native != null) _gateway.setGuiProperty(instanceId, native, key, value);
    final size = _sizeSeating(node, node.inputs.length, node.outputs.length);
    if (size != node.size) {
      node.reshapePorts(inputs: node.inputs, outputs: node.outputs, size: size);
    } else {
      // A decoration that does not move the box (a note's colour, #511) must
      // still repaint it — and the graph re-broadcasts, so the panel follows.
      node.markParamsChanged();
    }
  }

  /// Write every decoration property in [gui] onto [native] — what a node
  /// recreated from a spec (or replaced by a retype) carries across.
  void _writeGui(PatchNodeId id, int native, Map<String, String> gui) {
    if (gui.isEmpty) {
      _guiByNode.remove(id);
      return;
    }
    _guiByNode[id] = Map.of(gui);
    for (final MapEntry(:key, :value) in gui.entries) {
      _gateway.setGuiProperty(instanceId, native, key, value);
    }
  }

  /// Reconfigure the object at [id] with a new creation-argument string,
  /// persisting it to the native object via `setParams`. Primitive called by
  /// [SetPatchParamsCommand]; author through [applyParams] so the change is
  /// undoable.
  ///
  /// Re-inspects the object afterwards and reshapes the node when the new
  /// arguments changed its port count or the box its line needs ([_resyncShape],
  /// issues #356/#379), then wakes it ([PatchNode.markParamsChanged]) so the
  /// object box repaints with the arguments it now carries. Both the apply and
  /// its undo/redo come through here, so all three follow (issue #354).
  ///
  /// Returns the cables that had to be dropped because the reconfigured object
  /// no longer has the port they hung off; [SetPatchParamsCommand] re-wires them
  /// on undo, so a param edit that cost a connection is undone whole.
  List<PatchCable> setNodeParams(PatchNodeId id, String args) {
    final native = _nativeByNode[id];
    if (native == null) return const [];
    _gateway.setParams(instanceId, native, args);
    _argsByNode[id] = args;
    // New arguments can mean a new state (a `.textedit`'s text, a label
    // switch's mode), so the remembered read no longer stands.
    _guiValueStale.add(id);
    final dropped = _resyncShape(id, native);
    final node = graph.nodeById(id);
    node?.markParamsChanged();
    // A boundary object's argument is the box pin it claims (issue #481).
    if (node != null) _resyncBoxAfter(node.container, node.type);
    return dropped;
  }

  /// Measure [id] again for the text it holds now, for a node made from a spec
  /// measured for other text.
  void remeasureNode(PatchNodeId id) {
    final native = _nativeByNode[id];
    if (native != null) _resyncShape(id, native);
  }

  /// Re-read [id]'s port topology from the native object and reshape the node
  /// when its ports — or the box its line of text now needs — no longer match
  /// the mirror (issues #356, #379).
  ///
  /// An object's inlet/outlet count follows its creation arguments, so a
  /// `setParams` can reshape the very object the canvas is drawing. Without
  /// this the mirror goes stale the moment the arguments are applied: port
  /// dots drawn where the object has none, cables wired to outlets that no
  /// longer exist, drag-time compatibility answered against a shape the engine
  /// forgot.
  ///
  /// The **box** is re-measured on the same pass, because an object box is as
  /// wide as its text: retyping `.metro 250` as `.metro 60000` makes a longer
  /// line, and a box left at its old width would ellipsise the very edit that
  /// was just made.
  ///
  /// Cables hanging off a port the object lost are dropped from the native
  /// patcher *and* the mirror, and returned so the caller can restore them.
  /// Returns an empty list whenever nothing was disconnected — the common case,
  /// and the only one for the objects whose arity is fixed.
  List<PatchCable> _resyncShape(PatchNodeId id, int native) {
    final node = graph.nodeById(id);
    if (node == null) return const [];
    final snapshot = _gateway.inspect(instanceId, native);
    final inputs = _portsFrom(snapshot, PatchPortSide.input, node.voice);
    final outputs = _portsFrom(snapshot, PatchPortSide.output, node.voice);
    final size = _sizeSeating(node, inputs.length, outputs.length);
    final samePorts =
        _samePorts(node.inputs, inputs) && _samePorts(node.outputs, outputs);
    if (samePorts && size == node.size) return const [];
    // Empty whenever the counts held: the filter only catches an index the
    // object no longer has.
    final dropped = graph.cables
        .where(
          (c) =>
              (c.target.nodeId == id && c.target.index >= inputs.length) ||
              (c.source.nodeId == id && c.source.index >= outputs.length),
        )
        .toList();
    for (final cable in dropped) {
      removeCablePrimitive(cable);
    }
    node.reshapePorts(inputs: inputs, outputs: outputs, size: size);
    return dropped;
  }

  /// Whether two port lists describe the same topology — same count, same
  /// audio/control kinds in the same order. Index/side/voice are derived from
  /// the position, so they add nothing to compare.
  static bool _samePorts(List<PatchPort> a, List<PatchPort> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].kind != b[i].kind) return false;
    }
    return true;
  }

  /// The box [node] should hold after a reconfiguration.
  ///
  /// An **object box** is re-measured outright from the line it now prints and
  /// the ports it now has (issue #379) — it is intrinsically sized, so shrinking
  /// back is as correct as growing. A **GUI object** keeps its tuned size and
  /// only ever grows, and only in **width**, when a new port count needs more
  /// than the current box seats — the axis ports spread along since #377 — so a
  /// hand-authored body never jumps around as ports come and go. The exception
  /// is a control that declares `sizeForArgs` (issue #471) or `sizeForGui`
  /// (#515): its box *is* its arguments or decoration, so it is re-measured
  /// from them.
  Size _sizeSeating(PatchNode node, int inputs, int outputs) {
    if (PatchTypeName.isNote(node.type)) {
      return _noteSize(argsOf(node.id), _guiByNode[node.id] ?? const {});
    }
    if (isObjectBox(node.type)) {
      return PatchObjectBoxMetrics.sizeFor(
        text: displayLine(node.type, argsOf(node.id)),
        inputs: inputs,
        outputs: outputs,
      );
    }
    final needed = PatchCanvasConstants.minWidthForPorts(
      math.max(inputs, outputs),
    );
    // A control sized by its arguments (issue #471) or its decoration (#515)
    // is re-measured outright, shrinking as well as growing: fewer items, or
    // fewer keys, is a smaller control.
    final registered = NodeTypeRegistry.instance.find(node.type);
    final measured =
        registered?.sizeForGui?.call(_guiByNode[node.id] ?? const {}) ??
        registered?.sizeForArgs?.call(argsOf(node.id));
    if (measured != null) {
      return Size(math.max(measured.width, needed), measured.height);
    }
    return node.size.width >= needed
        ? node.size
        : Size(needed, node.size.height);
  }

  /// Wire [cable] into the native patcher and the Dart mirror. Returns
  /// whether it was wired.
  ///
  /// A cable whose end is gone is not wired at all: an undo or redo can name a
  /// boundary object of an instance that a change to its definition has since
  /// taken away (issue #553), and that must not draw a cable to nowhere.
  ///
  /// Neither is a cable the engine refuses (issue #484): one that closes a
  /// signal loop, a `~tapin` link into anything but a `~tapout`, a cord across
  /// a `~poly` or `~pfft` boundary. The mirror only ever holds what the engine
  /// holds.
  bool addCablePrimitive(PatchCable cable) => _wire(cable).isWired;

  /// [addCablePrimitive], with the engine's reason when it refuses.
  PatchConnectResult _wire(PatchCable cable) {
    final src = _nativeByNode[cable.source.nodeId];
    final dst = _nativeByNode[cable.target.nodeId];
    if (src == null || dst == null) return PatchConnectResult.invalidPin;
    final result = _gateway.connect(
      instanceId,
      fromHandleId: src,
      outlet: cable.source.index,
      toHandleId: dst,
      inlet: cable.target.index,
    );
    if (result.isWired) graph.addCable(cable);
    return result;
  }

  /// Drop [cable] from the native patcher and the Dart mirror.
  void removeCablePrimitive(PatchCable cable) {
    final src = _nativeByNode[cable.source.nodeId];
    final dst = _nativeByNode[cable.target.nodeId];
    if (src != null && dst != null) {
      _gateway.disconnect(
        instanceId,
        fromHandleId: src,
        outlet: cable.source.index,
        toHandleId: dst,
        inlet: cable.target.index,
      );
    }
    graph.removeCable(cable);
  }

  /// The full spec of the node at [id] — everything a restore/duplicate needs.
  PatchNodeSpec captureSpec(PatchNodeId id) {
    final n = graph.nodeById(id)!;
    return PatchNodeSpec(
      type: n.type,
      args: _argsByNode[id] ?? '',
      voice: n.voice,
      position: n.position,
      size: n.size,
      inputs: n.inputs,
      outputs: n.outputs,
      gui: Map.unmodifiable(_guiByNode[id] ?? const <String, String>{}),
      container: n.container,
    );
  }

  /// Cables with *either* endpoint among [ids].
  List<PatchCable> cablesTouching(Set<PatchNodeId> ids) => graph.cables
      .where(
        (c) => ids.contains(c.source.nodeId) || ids.contains(c.target.nodeId),
      )
      .toList();

  /// Cables with *both* endpoints among [ids] — what a duplicate carries over.
  List<PatchCable> cablesWithin(Set<PatchNodeId> ids) => graph.cables
      .where(
        (c) => ids.contains(c.source.nodeId) && ids.contains(c.target.nodeId),
      )
      .toList();

  /// Delete the object at [id] from the native patcher and the graph, forgetting
  /// its id mapping. Any touching cables must already be gone.
  ///
  /// A subpatch box goes with everything inside it — innermost first, so no
  /// native delete ever lands on a handle the engine already took down with
  /// its box. Callers that want the contents back (an undo) capture them
  /// first: [subtreeOf] names them.
  void deleteNodePrimitive(PatchNodeId id) {
    final node = graph.nodeById(id);
    if (node != null && PatchContainers.isContainer(node.type)) {
      for (final child in nodesIn(id).map((n) => n.id).toList()) {
        deleteNodePrimitive(child);
      }
    }
    final native = _nativeByNode[id];
    if (native != null) _gateway.deleteObject(instanceId, native);
    graph.removeNode(id);
    _nativeByNode.remove(id);
    _argsByNode.remove(id);
    _guiValueByNode.remove(id);
    _guiCellsByNode.remove(id);
    _displayByNode.remove(id);
    _guiCellWindowByNode.remove(id);
    _guiValueStale.remove(id);
    _guiByNode.remove(id);
    _scopeTransforms.remove(id)?.dispose();
    if (node != null) _resyncBoxAfter(node.container, node.type);
  }

  /// Recreate a previously-deleted node under its **same** logical [id] from
  /// [spec] — a fresh native object bound to the old id, so cables and lower
  /// undo commands stay valid.
  void restoreNodePrimitive(PatchNodeId id, PatchNodeSpec spec) {
    final native = _gateway.createObject(
      instanceId,
      spec.type,
      args: spec.args,
    );
    _nativeByNode[id] = native;
    _argsByNode[id] = spec.args;
    _placeInside(native, spec.container);
    _gateway.setNodePosition(instanceId, native, spec.position);
    _writeGui(id, native, spec.gui);
    graph.addNode(_nodeFromSpec(id, spec));
    _afterSpecPlaced(id, spec);
  }

  /// Bring the pins in line with the engine once a node from [spec] is back:
  /// the box it sits in (a boundary object is one of its pins) and, for a box,
  /// its own — a box restored ahead of its contents has none yet, whatever the
  /// spec remembers; each boundary object restored after it adds one.
  void _afterSpecPlaced(PatchNodeId id, PatchNodeSpec spec) {
    _resyncBoxAfter(spec.container, spec.type);
    if (PatchBoundary.isSubpatch(spec.type)) _resyncSubpatch(id);
  }

  /// Replace the object at [id] with a fresh one of [type]/[args], under the
  /// **same** logical id and at the same position — the retype primitive
  /// (issue #383). Author through [applyBoxEdit] so the change is undoable.
  ///
  /// The engine has no verb that turns one object into another, so this deletes
  /// the native object and mints the new one. Everything the canvas knows the
  /// node by is deliberately kept: the logical id (so cables and lower undo
  /// commands that named it stay valid), the position, the voice, and — because
  /// the node is *replaced* in the graph rather than removed and re-added — the
  /// selection ring it was carrying.
  ///
  /// **Cables are carried over where they still land.** Every cable touching the
  /// node is unwired first (the native object is about to go), then re-wired one
  /// by one against the new topology through the very same [canConnect] the
  /// authoring gesture asks: the port index has to still exist on the same side
  /// and the types still have to accept each other. The ones that do not are
  /// returned rather than silently forgotten, so the command can wire them back
  /// on undo and the canvas can say how many were lost.
  List<PatchCable> retypeNodePrimitive(
    PatchNodeId id, {
    required String type,
    required String args,
  }) {
    final node = graph.nodeById(id);
    if (node == null) return const [];
    final touching = cablesTouching({id});
    for (final cable in touching) {
      removeCablePrimitive(cable);
    }
    final previous = _nativeByNode[id];
    if (previous != null) _gateway.deleteObject(instanceId, previous);
    final native = _gateway.createObject(instanceId, type, args: args);
    _nativeByNode[id] = native;
    _argsByNode[id] = args;
    // The replacement sits where the old object sat — inside the same box.
    _placeInside(native, node.container);
    // The new object has a display value of its own (or none at all); the one
    // the poll last read belonged to the object that just went.
    _guiValueByNode.remove(id);
    _guiCellsByNode.remove(id);
    _displayByNode.remove(id);
    _gateway.setNodePosition(instanceId, native, node.position);
    // Decoration is the canvas's, not the object's: it is carried to the
    // replacement like the position, so a retype's undo finds it intact.
    final gui = _guiByNode[id] ?? const <String, String>{};
    _writeGui(id, native, gui);
    final snapshot = _gateway.inspect(instanceId, native);
    graph.addNode(
      PatchNode(
        id: id,
        type: type,
        voice: node.voice,
        container: node.container,
        position: node.position,
        size: _sizeFor(
          type: type,
          args: args,
          inputs: snapshot.inputs,
          outputs: snapshot.outputs,
          gui: gui,
        ),
        inputs: _portsFrom(snapshot, PatchPortSide.input, node.voice),
        outputs: _portsFrom(snapshot, PatchPortSide.output, node.voice),
      ),
    );
    // Either type may be a pin of the box around it (issue #481); re-read the
    // box before the cables are carried, so one to a pin that moved lands.
    if (PatchBoundary.isBoundary(node.type)) {
      _resyncBoxAfter(node.container, node.type);
    } else {
      _resyncBoxAfter(node.container, type);
    }
    final dropped = <PatchCable>[];
    for (final cable in touching) {
      // Rebuilt rather than re-added: the cable's kind is its *source outlet's*
      // kind, and a retype of that end may well have changed it.
      final carried = canConnect(cable.source, cable.target)
          ? _cableFor(cable.source, cable.target)
          : null;
      // The engine may still refuse it: a retype can close a signal loop.
      if (carried == null || !addCablePrimitive(carried)) dropped.add(cable);
    }
    return dropped;
  }

  /// Create a *new* node from [spec] under a fresh logical id — the duplicate
  /// path. Returns the minted id.
  PatchNodeId createNodePrimitive(PatchNodeSpec spec) {
    final native = _gateway.createObject(
      instanceId,
      spec.type,
      args: spec.args,
    );
    final id = _mintLogicalId(native);
    _nativeByNode[id] = native;
    _argsByNode[id] = spec.args;
    _placeInside(native, spec.container);
    _gateway.setNodePosition(instanceId, native, spec.position);
    _writeGui(id, native, spec.gui);
    graph.addNode(_nodeFromSpec(id, spec));
    _afterSpecPlaced(id, spec);
    return id;
  }

  PatchNode _nodeFromSpec(PatchNodeId id, PatchNodeSpec spec) => PatchNode(
    id: id,
    type: spec.type,
    voice: spec.voice,
    container: spec.container,
    position: spec.position,
    size: spec.size,
    inputs: spec.inputs,
    outputs: spec.outputs,
  );

  // ─── audio source placement ──────────────────────────────────────────

  /// Route the patcher's `~dac` output to a mix bus so audio is heard —
  /// [busChannelId] is the opaque channel id (`null` = master). Must be
  /// called after at least one `~dac` exists in the graph; mounting an empty
  /// patcher crashes the audio thread. Idempotent per bus: re-calling with a
  /// different bus re-mounts, so a placement change follows.
  bool _mounted = false;
  int? _mountedBus;
  void mountAudio({int? busChannelId, double volume = 1.0}) {
    if (_mounted && _mountedBus == busChannelId) return;
    _gateway.mountAsSource(
      instanceId,
      busChannelId: busChannelId,
      volume: volume,
    );
    _mounted = true;
    _mountedBus = busChannelId;
  }

  /// Detach the mounted [Sound], silencing the patcher's source role.
  void unmountAudio() {
    if (!_mounted) return;
    _gateway.unmountSource(instanceId);
    _mounted = false;
    _mountedBus = null;
  }

  void dispose() {
    if (_ownsInstance) _gateway.disposeInstance(instanceId);
    notice.dispose();
    undoScope.dispose();
    transform.dispose();
    for (final t in _scopeTransforms.values) {
      t.dispose();
    }
    _scopeTransforms.clear();
    graph.dispose();
  }
}
