import 'package:flutter/widgets.dart';

import '../../domain/patcher/patch_node.dart';
import '../../domain/patcher/patch_port_kind.dart';
import 'gui_value_read.dart';
import 'patch_display_reader.dart';
import 'patcher_controller.dart';

/// How a node body widget is built. Lives in the [NodeDescriptor] so the
/// surface code is closed against new node types — adding `~lp` is one
/// new body file plus one registration call.
typedef NodeBodyBuilder = Widget Function(
  BuildContext context,
  PatchNode node,
  PatcherController controller,
);

/// Spec for one port on a node type. Used at registration time; the live
/// port topology on a [PatchNode] is reified from the gateway's
/// [PatcherNodeSnapshot] (since the native side is authoritative).
class PortSpec {
  const PortSpec({required this.kind, this.label});
  final PatchPortKind kind;
  final String? label;
}

/// Static description of one node type.
///
/// One descriptor per `Obj.*` constant. Held by [NodeTypeRegistry] and
/// looked up at canvas-build time to render the node's body and pass the
/// right creation args to the gateway.
///
/// [buildBody] is what splits the two kinds of node the canvas draws (design
/// §7, issues #379/#381): a descriptor **with** a body is a GUI object — the
/// control itself, with no frame around it — and one **without** — like every
/// unregistered engine object — is an object box, a single bordered line of its
/// type and arguments. [defaultSize] belongs to the first kind only: an object
/// box measures its own box from its text.
///
/// There is no display `title` any more. It fed the node header, and since
/// issue #381 no node has one — neither kind renders a caption, because the box
/// prints its own name and a control already looks like what it is.
class NodeDescriptor {
  const NodeDescriptor({
    required this.type,
    required this.defaultArgs,
    required this.inputs,
    required this.outputs,
    this.defaultSize,
    this.sizeForArgs,
    this.sizeForGui,
    this.buildBody,
    this.readsGuiValue = false,
    this.guiValueRead = GuiValueRead.whole,
    this.displayRead,
  }) : assert(
         (guiValueRead == GuiValueRead.display) == (displayRead != null),
         'a display body names its read, and only a display body has one',
       );

  /// One of the `Obj.*` string constants from `package:yse`.
  final String type;

  /// On-canvas size — a GUI control's tuned rectangle, which the control fills
  /// edge to edge (issue #381). Null for an object box, which is measured from
  /// its line of text by `PatchObjectBoxMetrics` instead.
  final Size? defaultSize;

  /// A GUI control whose box follows its **creation arguments** — a
  /// `.radiogroup` as tall as its item count, a `.tab` as wide (issue #471) —
  /// sizes itself from this instead of [defaultSize], at creation and again on
  /// every `setParams`. Null for a control of fixed size.
  final Size Function(String args)? sizeForArgs;

  /// A GUI control whose box follows its **decoration** (`PatchGuiProperty`) —
  /// a `.kslider` as wide as the keys it shows (issue #515) — sizes itself
  /// from this, ahead of [sizeForArgs], on a reload and again on every
  /// decoration change. [gui] is the node's key → value map, empty when it
  /// carries none. Null for a control whose decoration never moves its box.
  final Size Function(Map<String, String> gui)? sizeForGui;

  /// Creation argument string passed to `Patcher.createObject`.
  final String defaultArgs;

  /// Declared port shapes — informational; ports are reified from the
  /// gateway's `inspect()` snapshot for source-of-truth.
  final List<PortSpec> inputs;
  final List<PortSpec> outputs;

  /// Builds the control the node *is* — **null** for an object box, which is
  /// its own line of text and has no control to build.
  final NodeBodyBuilder? buildBody;

  /// Whether a node of this type renders as an object box rather than as a
  /// framed GUI control (design §7).
  bool get isObjectBox => buildBody == null;

  /// Whether the body **displays the engine's `guiValue`** — a fader readout, a
  /// number box, a toggle's on/off. Only these nodes are polled by the
  /// surface's gated refresh, so an idle patch of plain objects costs nothing
  /// (issue #357).
  ///
  /// Every live control qualifies, because each can change from underneath:
  /// `.b` flashes for a press that arrives over a cable, which only its
  /// `guiValue` reports (issue #519), and `.m` shows the message it holds,
  /// which a list on its inlet replaces (issue #520). An **object box** never
  /// qualifies — it prints the arguments the object was made with, which only
  /// a journaled `setParams` changes (issue #379).
  ///
  /// There is no companion "the body owns its presses" flag any more: since
  /// issue #378 that is the canvas's **mode**, not the type's — in edit mode
  /// every body is inert so the node can be dragged from anywhere on it, and in
  /// run mode every body is live.
  final bool readsGuiValue;

  /// **How** a [readsGuiValue] body is polled — the whole state in one read,
  /// or per cell (issue #469). The engine allows one read form per object per
  /// frame, so this is the only form `PatcherController.refreshGuiValues` uses
  /// for the node, and `PatcherController.guiValueOf` answers a
  /// [GuiValueRead.cells] node from those cells rather than reading the whole
  /// state a second time. Ignored when [readsGuiValue] is false.
  final GuiValueRead guiValueRead;

  /// The typed read a [GuiValueRead.display] body is polled through — one of
  /// the gateway's display readers (`readMeter`, `readScope`, ...), picked by
  /// the registration so the controller stays closed against the set
  /// (issue #571). Null for every other body.
  final PatchDisplayReader? displayRead;
}

/// Global singleton mapping `Obj.*` strings to their [NodeDescriptor].
///
/// Populated once at app start via `registerBuiltInPatcherNodes()`.
/// Adding a new node type is a single `register(...)` call — the canvas
/// looks descriptors up by [PatchNode.type] and is closed against the set.
class NodeTypeRegistry {
  NodeTypeRegistry._();
  static final NodeTypeRegistry instance = NodeTypeRegistry._();

  final Map<String, NodeDescriptor> _byType = {};

  /// Register or overwrite the descriptor for [d.type].
  void register(NodeDescriptor d) {
    _byType[d.type] = d;
  }

  /// Look up a descriptor. Returns null if the type is unregistered.
  NodeDescriptor? find(String type) => _byType[type];

  /// All currently-registered descriptors.
  Iterable<NodeDescriptor> get all => _byType.values;

  /// Wipe the registry. Test-only.
  @visibleForTesting
  void clear() => _byType.clear();
}
