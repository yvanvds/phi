import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../design/widgets/patcher/patch_canvas_constants.dart';
import '../../design/widgets/patcher/patch_list_box.dart';
import '../../design/widgets/patcher/patch_object_box_metrics.dart';
import '../../design/widgets/patcher/patch_playlist.dart';
import '../../domain/patcher/item_list_args.dart';
import '../../domain/patcher/keyboard_layout.dart';
import '../../domain/patcher/matrixctrl_args.dart';
import '../../domain/patcher/multislider_args.dart';
import '../../domain/patcher/patch_gui_property.dart';
import '../../domain/patcher/patch_object_types.dart';
import '../../domain/patcher/patch_port_kind.dart';
import '../../domain/patcher/preset_args.dart';
import '../../domain/patcher/preset_grid.dart';
import '../../engine/state/gui_value_read.dart';
import '../../engine/state/node_type_registry.dart';
import 'nodes/audio_switch_node_body.dart';
import 'nodes/button_node_body.dart';
import 'nodes/dial_node_body.dart';
import 'nodes/filter_graph_node_body.dart';
import 'nodes/function_node_body.dart';
import 'nodes/gain_node_body.dart';
import 'nodes/grid_meter_node_body.dart';
import 'nodes/incdec_node_body.dart';
import 'nodes/item_list_node_body.dart';
import 'nodes/kslider_node_body.dart';
import 'nodes/label_switch_node_body.dart';
import 'nodes/list_node_body.dart';
import 'nodes/matrixctrl_node_body.dart';
import 'nodes/message_node_body.dart';
import 'nodes/meter_node_body.dart';
import 'nodes/multislider_node_body.dart';
import 'nodes/nodes_node_body.dart';
import 'nodes/nslider_node_body.dart';
import 'nodes/number_node_body.dart';
import 'nodes/playlist_node_body.dart';
import 'nodes/plot_node_body.dart';
import 'nodes/preset_node_body.dart';
import 'nodes/range_slider_node_body.dart';
import 'nodes/scope_node_body.dart';
import 'nodes/signal_number_node_body.dart';
import 'nodes/slider_node_body.dart';
import 'nodes/spectroscope_node_body.dart';
import 'nodes/textedit_node_body.dart';
import 'nodes/toggle_node_body.dart';
import 'nodes/waveform_node_body.dart';
import 'nodes/xy_slider_node_body.dart';
import 'nodes/z_plane_node_body.dart';

/// Register the node types this PR supports. Idempotent — re-registering
/// the same type overwrites the previous descriptor, so calling this
/// from `PatcherSurface.initState` (or `main.dart`) on every rebuild is
/// safe.
///
/// Adding a new node type = one extra body file under `nodes/` + one
/// extra `register(...)` block here. The canvas code is closed against
/// the set.
void registerBuiltInPatcherNodes() {
  final registry = NodeTypeRegistry.instance;
  const square = PatchCanvasConstants.guiControlMinSize;
  final lineHeight = _guiLineBoxHeight();

  // ─── object boxes (issue #379) ─────────────────────────────────────────
  // Registered for their creation args and documented port shapes only: with
  // no `buildBody` they render as object boxes — one bordered line reading
  // `~sine 440` — so they carry neither a title nor a tuned size, and the
  // controller measures their box from that line.

  registry.register(
    const NodeDescriptor(
      type: PatchObjectTypes.dSine,
      defaultArgs: '440',
      inputs: [PortSpec(kind: PatchPortKind.control, label: 'freq')],
      outputs: [PortSpec(kind: PatchPortKind.audio)],
    ),
  );

  registry.register(
    NodeDescriptor(
      type: PatchObjectTypes.gSlider,
      // A bare fader and nothing else (issue #381): as wide as the track plus
      // its thumb overhang, floored by the port geometry, and a Max-ish throw
      // tall. No header, no readout, so no rows to seat.
      defaultSize: const Size(square + 4, 140),
      // gSlider registers no `ADD_PARAM` in its C++ constructor, so the
      // YSE parameter parser dereferences an empty vector if we pass any
      // args here — segfault. Leave empty.
      defaultArgs: '',
      inputs: const [],
      outputs: const [PortSpec(kind: PatchPortKind.control)],
      buildBody: (ctx, node, controller) =>
          SliderNodeBody(node: node, controller: controller),
      readsGuiValue: true,
    ),
  );

  registry.register(
    const NodeDescriptor(
      type: PatchObjectTypes.dDac,
      defaultArgs: '',
      inputs: [
        PortSpec(kind: PatchPortKind.audio, label: 'L'),
        PortSpec(kind: PatchPortKind.audio, label: 'R'),
      ],
      outputs: [],
    ),
  );

  // ─── live GUI bodies (issue #223) ──────────────────────────────────────
  // Interactive control objects operable directly on the canvas — in **run**
  // mode, which is where a body answers a press at all (issue #378). Each
  // writes through the gateway (`sendFloat` / `sendBang`) and displays via
  // `guiValue`.

  registry.register(
    NodeDescriptor(
      type: PatchObjectTypes.gToggle,
      // The switch itself — a square with a cross in it (issue #381).
      defaultSize: const Size(square, square),
      defaultArgs: '',
      inputs: const [PortSpec(kind: PatchPortKind.control)],
      outputs: const [PortSpec(kind: PatchPortKind.control)],
      buildBody: (ctx, node, controller) =>
          ToggleNodeBody(node: node, controller: controller),
      readsGuiValue: true,
    ),
  );

  registry.register(
    NodeDescriptor(
      type: PatchObjectTypes.gButton,
      // The bang square itself — no frame, no `bang` caption (issue #381).
      defaultSize: const Size(square, square),
      defaultArgs: '',
      inputs: const [PortSpec(kind: PatchPortKind.control)],
      outputs: const [PortSpec(kind: PatchPortKind.control)],
      buildBody: (ctx, node, controller) =>
          ButtonNodeBody(node: node, controller: controller),
      // Polled so a press arriving over a cable (a `.metro` tick) flashes it
      // (issue #519): the engine reports a pending press as `on`, once.
      readsGuiValue: true,
    ),
  );

  registry.register(
    NodeDescriptor(
      type: PatchObjectTypes.gFloat,
      // A bare readout, one line tall like an object box (issue #381).
      defaultSize: Size(_numberBoxWidth, lineHeight),
      defaultArgs: '',
      inputs: const [PortSpec(kind: PatchPortKind.control)],
      outputs: const [PortSpec(kind: PatchPortKind.control)],
      buildBody: (ctx, node, controller) =>
          NumberNodeBody(node: node, controller: controller),
      readsGuiValue: true,
    ),
  );

  registry.register(
    NodeDescriptor(
      type: PatchObjectTypes.gInt,
      defaultSize: Size(_numberBoxWidth, lineHeight),
      defaultArgs: '',
      inputs: const [PortSpec(kind: PatchPortKind.control)],
      outputs: const [PortSpec(kind: PatchPortKind.control)],
      buildBody: (ctx, node, controller) =>
          NumberNodeBody(node: node, controller: controller, integer: true),
      readsGuiValue: true,
    ),
  );

  registry.register(
    NodeDescriptor(
      type: PatchObjectTypes.gMessage,
      // The message box itself, one line tall — its notched right edge is what
      // tells it from a number box now (issue #381). It opens at
      // [_messageBoxWidth] and grows to hold a longer message on one line
      // (issue #567): since libYSE 3.2 a box sends every word it holds, so a
      // list or a command typed into one has to be read in full.
      defaultSize: Size(_messageBoxWidth, lineHeight),
      sizeForArgs: (args) => Size(_messageBoxWidthFor(args), lineHeight),
      defaultArgs: '',
      inputs: const [PortSpec(kind: PatchPortKind.control)],
      outputs: const [PortSpec(kind: PatchPortKind.control)],
      buildBody: (ctx, node, controller) =>
          MessageNodeBody(node: node, controller: controller),
      // Polled so a message replaced from the inlet shows in the box
      // (issue #520): the engine reports the message it holds now.
      readsGuiValue: true,
    ),
  );

  // ─── libYSE 3.0 single-value controls (issue #470) ─────────────────────
  // The pattern every later control follows (#471–#473): a `PatchObjectTypes`
  // id (with its drift-guard line), a visual-only `Patch…` widget under
  // `lib/design/widgets/patcher/`, a body under `nodes/` that writes through
  // the controller and follows the engine with a `GuiValueLink`, and one
  // block here. `defaultArgs` is the object's empty default — each of these
  // registers its parameters, so an empty string parses safely — and a body
  // that shows engine state sets `readsGuiValue` (all six do, as `.l` and
  // `.m` do: a stored list or message is live state). One value each, so the
  // whole-state read (`GuiValueRead.whole`, the default) is the right one.

  registry.register(
    NodeDescriptor(
      type: PatchObjectTypes.gDial,
      // Square: the knob is the largest circle the node holds.
      defaultSize: const Size(_dialSize, _dialSize),
      defaultArgs: '',
      inputs: const [PortSpec(kind: PatchPortKind.control)],
      outputs: const [PortSpec(kind: PatchPortKind.control)],
      buildBody: (ctx, node, controller) =>
          DialNodeBody(node: node, controller: controller),
      readsGuiValue: true,
    ),
  );

  registry.register(
    NodeDescriptor(
      type: PatchObjectTypes.gIncdec,
      // Wide enough for its three inlets (value · nudge · step), and a
      // control's height so each half is a target of its own.
      defaultSize: Size(PatchCanvasConstants.minWidthForPorts(3), square),
      defaultArgs: '',
      inputs: const [
        PortSpec(kind: PatchPortKind.control, label: 'value'),
        PortSpec(kind: PatchPortKind.control, label: 'nudge'),
        PortSpec(kind: PatchPortKind.control, label: 'step'),
      ],
      outputs: const [PortSpec(kind: PatchPortKind.control)],
      buildBody: (ctx, node, controller) =>
          IncdecNodeBody(node: node, controller: controller),
      readsGuiValue: true,
    ),
  );

  registry.register(
    NodeDescriptor(
      type: PatchObjectTypes.gLed,
      defaultSize: Size(_labelledControlWidth, lineHeight),
      defaultArgs: '',
      inputs: const [PortSpec(kind: PatchPortKind.control)],
      outputs: const [
        PortSpec(kind: PatchPortKind.control, label: 'state'),
        PortSpec(kind: PatchPortKind.control, label: 'label'),
      ],
      buildBody: (ctx, node, controller) =>
          LabelSwitchNodeBody.led(node: node, controller: controller),
      readsGuiValue: true,
    ),
  );

  registry.register(
    NodeDescriptor(
      type: PatchObjectTypes.gTextbutton,
      defaultSize: Size(_labelledControlWidth, lineHeight),
      defaultArgs: '',
      inputs: const [PortSpec(kind: PatchPortKind.control)],
      outputs: const [
        PortSpec(kind: PatchPortKind.control, label: 'state'),
        PortSpec(kind: PatchPortKind.control, label: 'label'),
      ],
      buildBody: (ctx, node, controller) =>
          LabelSwitchNodeBody.textButton(node: node, controller: controller),
      readsGuiValue: true,
    ),
  );

  registry.register(
    NodeDescriptor(
      type: PatchObjectTypes.gTextedit,
      defaultSize: Size(_textFieldWidth, lineHeight),
      defaultArgs: '',
      inputs: const [PortSpec(kind: PatchPortKind.control)],
      outputs: const [PortSpec(kind: PatchPortKind.control)],
      buildBody: (ctx, node, controller) =>
          TexteditNodeBody(node: node, controller: controller),
      readsGuiValue: true,
    ),
  );

  registry.register(
    NodeDescriptor(
      type: PatchObjectTypes.gList,
      // As wide as its stored `w` (issue #533): a right-edge drag widens it
      // so a long list can be read, and one never resized opens at the
      // default width.
      defaultSize: Size(PatchListBox.defaultWidth, lineHeight),
      sizeForGui: (gui) => Size(
        PatchListBox.widthFor(
          double.tryParse(gui[PatchGuiProperty.width] ?? ''),
        ),
        lineHeight,
      ),
      defaultArgs: '',
      inputs: const [PortSpec(kind: PatchPortKind.control)],
      outputs: const [PortSpec(kind: PatchPortKind.control)],
      buildBody: (ctx, node, controller) =>
          ListNodeBody(node: node, controller: controller),
      readsGuiValue: true,
    ),
  );

  // ─── libYSE 3.0 selection controls (issue #471) ────────────────────────
  // One engine object (`gItemListBase`) drawn three ways, so one body
  // (`ItemListNodeBody`) and one port shape: a hot inlet, and the item number,
  // its name and the whole selection out. Each control's box follows its
  // `items` argument (`sizeForArgs`), so a retype re-measures it. The GUI value
  // is the index, or with `multi` one flag per item — at most 256 short cells,
  // so the whole-state read is still the right one.

  const itemListInputs = [PortSpec(kind: PatchPortKind.control)];
  const itemListOutputs = [
    PortSpec(kind: PatchPortKind.control, label: 'index'),
    PortSpec(kind: PatchPortKind.control, label: 'item'),
    PortSpec(kind: PatchPortKind.control, label: 'state'),
  ];

  registry.register(
    NodeDescriptor(
      type: PatchObjectTypes.gUmenu,
      sizeForArgs: (args) => Size(
        _itemLabelWidth(ItemListArgs.parse(args)) + _menuChevronWidth,
        lineHeight,
      ),
      defaultArgs: '',
      inputs: itemListInputs,
      outputs: itemListOutputs,
      buildBody: (ctx, node, controller) =>
          ItemListNodeBody.menu(node: node, controller: controller),
      readsGuiValue: true,
    ),
  );

  registry.register(
    NodeDescriptor(
      type: PatchObjectTypes.gRadiogroup,
      sizeForArgs: (args) {
        final items = ItemListArgs.parse(args);
        // A row per item, each a one-line control's height, and room for the
        // mark beside the longest name.
        return Size(
          _itemLabelWidth(items) + lineHeight,
          items.count * lineHeight,
        );
      },
      defaultArgs: '',
      inputs: itemListInputs,
      outputs: itemListOutputs,
      buildBody: (ctx, node, controller) =>
          ItemListNodeBody.radioGroup(node: node, controller: controller),
      readsGuiValue: true,
    ),
  );

  registry.register(
    NodeDescriptor(
      type: PatchObjectTypes.gTab,
      sizeForArgs: (args) {
        final items = ItemListArgs.parse(args);
        // Equal tabs, each as wide as the longest name needs.
        return Size(items.count * _itemLabelWidth(items), lineHeight);
      },
      defaultArgs: '',
      inputs: itemListInputs,
      outputs: itemListOutputs,
      buildBody: (ctx, node, controller) =>
          ItemListNodeBody.tabs(node: node, controller: controller),
      readsGuiValue: true,
    ),
  );

  // ─── libYSE 3.0 multi-value sliders (issue #472) ───────────────────────
  // Controls whose GUI value is several cells — two ends, an x and a y, a
  // bank — in the object's own units inside its bound parameters. They are
  // polled per cell (`GuiValueRead.cells`), the protocol's form for multi-cell
  // state, and each body answers from the controller's cache of that read.
  // Upright like the `.slider`: a higher value is further up.

  const twoEndInputs = [
    PortSpec(kind: PatchPortKind.control),
    PortSpec(kind: PatchPortKind.control),
  ];

  registry.register(
    NodeDescriptor(
      type: PatchObjectTypes.gRslider,
      // A fader's throw tall, and as wide as its three outlets need.
      defaultSize: Size(PatchCanvasConstants.minWidthForPorts(3), 140),
      defaultArgs: '',
      inputs: twoEndInputs,
      outputs: const [
        PortSpec(kind: PatchPortKind.control, label: 'low'),
        PortSpec(kind: PatchPortKind.control, label: 'high'),
        PortSpec(kind: PatchPortKind.control, label: 'range'),
      ],
      buildBody: (ctx, node, controller) =>
          RangeSliderNodeBody(node: node, controller: controller),
      readsGuiValue: true,
      guiValueRead: GuiValueRead.cells,
    ),
  );

  registry.register(
    NodeDescriptor(
      type: PatchObjectTypes.gXyslider,
      // Square: one surface for two equal axes.
      defaultSize: const Size(_xyPadSize, _xyPadSize),
      defaultArgs: '',
      inputs: twoEndInputs,
      outputs: const [
        PortSpec(kind: PatchPortKind.control, label: 'x'),
        PortSpec(kind: PatchPortKind.control, label: 'y'),
        PortSpec(kind: PatchPortKind.control, label: 'position'),
      ],
      buildBody: (ctx, node, controller) =>
          XySliderNodeBody(node: node, controller: controller),
      readsGuiValue: true,
      guiValueRead: GuiValueRead.cells,
    ),
  );

  registry.register(
    NodeDescriptor(
      type: PatchObjectTypes.gMultislider,
      // As wide as its `size` argument asks — a bar's width each, inside a
      // floor for the ports and a ceiling a 1024-cell bank cannot push past.
      sizeForArgs: (args) => Size(
        (MultisliderArgs.parse(args).size * _bankBarWidth).clamp(
          PatchCanvasConstants.minWidthForPorts(2),
          _bankMaxWidth,
        ),
        _bankHeight,
      ),
      defaultArgs: '',
      inputs: const [PortSpec(kind: PatchPortKind.control)],
      outputs: const [
        PortSpec(kind: PatchPortKind.control, label: 'bank'),
        PortSpec(kind: PatchPortKind.control, label: 'cell'),
      ],
      buildBody: (ctx, node, controller) =>
          MultisliderNodeBody(node: node, controller: controller),
      readsGuiValue: true,
      guiValueRead: GuiValueRead.cells,
    ),
  );

  // ─── libYSE 3.0 keyboard and staff (issue #473) ────────────────────────
  // The two musical controls. A `.kslider`'s GUI value is 128 cells, one
  // velocity per key, and a `.nslider`'s two, pitch and accidental; both are
  // polled per cell, the keyboard only across the keys it shows.

  registry.register(
    NodeDescriptor(
      type: PatchObjectTypes.gKslider,
      // Three octaves of white keys at a playable width, C3 to C6 — and as
      // wide as the keys it shows once its range is edited (issue #515).
      defaultSize: const Size(_keyboardWidth, _keyboardHeight),
      sizeForGui: _keyboardSize,
      defaultArgs: '',
      inputs: const [
        PortSpec(kind: PatchPortKind.control),
        PortSpec(kind: PatchPortKind.control, label: 'velocity'),
      ],
      outputs: const [
        PortSpec(kind: PatchPortKind.control, label: 'pitch'),
        PortSpec(kind: PatchPortKind.control, label: 'velocity'),
      ],
      buildBody: (ctx, node, controller) =>
          KsliderNodeBody(node: node, controller: controller),
      readsGuiValue: true,
      guiValueRead: GuiValueRead.cells,
    ),
  );

  registry.register(
    NodeDescriptor(
      type: PatchObjectTypes.gNslider,
      // A grand staff: tall enough for both staves and their ledger lines.
      defaultSize: Size(
        math.max(_staffWidth, PatchCanvasConstants.minWidthForPorts(2)),
        _staffHeight,
      ),
      defaultArgs: '',
      inputs: const [PortSpec(kind: PatchPortKind.control)],
      outputs: const [
        PortSpec(kind: PatchPortKind.control, label: 'pitch'),
        PortSpec(kind: PatchPortKind.control, label: 'accidental'),
      ],
      buildBody: (ctx, node, controller) =>
          NsliderNodeBody(node: node, controller: controller),
      readsGuiValue: true,
      guiValueRead: GuiValueRead.cells,
    ),
  );

  // ─── libYSE 3.0 grid (issue #474) ──────────────────────────────────────
  // A `.matrixctrl`'s GUI value is one cell per grid cell — 65 536 of them
  // at 256 × 256 — so it is polled per cell, never as one string. Its box is
  // its `columns rows` arguments, a cell's side each, inside a ceiling.

  registry.register(
    NodeDescriptor(
      type: PatchObjectTypes.gMatrixctrl,
      sizeForArgs: (args) {
        final grid = MatrixctrlArgs.parse(args);
        return Size(
          (grid.columns * _gridCellSide).clamp(
            PatchCanvasConstants.minWidthForPorts(2),
            _gridMaxSide,
          ),
          (grid.rows * _gridCellSide).clamp(square, _gridMaxSide),
        );
      },
      defaultArgs: '',
      inputs: const [PortSpec(kind: PatchPortKind.control)],
      outputs: const [
        PortSpec(kind: PatchPortKind.control, label: 'cell'),
        PortSpec(kind: PatchPortKind.control, label: 'line'),
      ],
      buildBody: (ctx, node, controller) =>
          MatrixctrlNodeBody(node: node, controller: controller),
      readsGuiValue: true,
      guiValueRead: GuiValueRead.cells,
    ),
  );

  // ─── libYSE 3.0 breakpoint function (issue #475) ───────────────────────
  // A `.function`'s GUI value is one `<x> <y> <curve>` cell per point, up to
  // 1024 of them, so it is polled per cell. Its points are saved with the
  // patch by the object itself.

  registry.register(
    NodeDescriptor(
      type: PatchObjectTypes.gFunction,
      defaultSize: _functionSize,
      defaultArgs: '',
      inputs: const [PortSpec(kind: PatchPortKind.control)],
      outputs: const [
        PortSpec(kind: PatchPortKind.control, label: 'y'),
        PortSpec(kind: PatchPortKind.control, label: 'ramp'),
        PortSpec(kind: PatchPortKind.control, label: 'dump'),
      ],
      buildBody: (ctx, node, controller) =>
          FunctionNodeBody(node: node, controller: controller),
      readsGuiValue: true,
      guiValueRead: GuiValueRead.cells,
    ),
  );

  // ─── libYSE 3.0 interpolation field (issue #476) ───────────────────────
  // A `.nodes` field's GUI value is one `<x> <y> <radius>` cell per node, up
  // to 64 of them, so it is polled per cell. The object saves the layout with
  // the patch (libYSE 3.2), and a `.preset` keeps it as control state too.

  registry.register(
    NodeDescriptor(
      type: PatchObjectTypes.gNodes,
      defaultSize: _nodesSize,
      defaultArgs: '',
      inputs: const [PortSpec(kind: PatchPortKind.control)],
      outputs: const [
        PortSpec(kind: PatchPortKind.control, label: 'weights'),
        PortSpec(kind: PatchPortKind.control, label: 'distances'),
      ],
      buildBody: (ctx, node, controller) =>
          NodesNodeBody(node: node, controller: controller),
      readsGuiValue: true,
      guiValueRead: GuiValueRead.cells,
    ),
  );

  // ─── libYSE 3.0 preset bank (issue #477) ───────────────────────────────
  // A `.preset`'s GUI value is the active slot, then one occupancy cell per
  // slot (libYSE 3.2), so it is polled per cell; the slots are saved with the
  // patch by the object itself.

  registry.register(
    NodeDescriptor(
      type: PatchObjectTypes.gPreset,
      defaultSize: _presetSize(PresetArgs.defaultSlots),
      sizeForArgs: (args) => _presetSize(PresetArgs.parse(args).slots),
      defaultArgs: '',
      inputs: const [PortSpec(kind: PatchPortKind.control)],
      outputs: const [
        PortSpec(kind: PatchPortKind.control, label: 'recalled'),
        PortSpec(kind: PatchPortKind.control, label: 'stored'),
      ],
      buildBody: (ctx, node, controller) =>
          PresetNodeBody(node: node, controller: controller),
      readsGuiValue: true,
      guiValueRead: GuiValueRead.cells,
    ),
  );

  // ─── libYSE 3.2 display objects (issue #571) ───────────────────────────
  // Objects that measure a signal or hold data for the host to draw. Each is
  // polled through its **typed display read** (`GuiValueRead.display`, one
  // of yse 0.3.0's `PHandle.read*`): a whole trace or frame decoded in one
  // engine call, which the poll skips while its frame number stands still.
  // The meters, the grid, the number box and the waveform view answer a
  // run-mode press with the object's own message; the scope, the analyser
  // and the plot are display only.

  registry.register(
    NodeDescriptor(
      type: PatchObjectTypes.dMeter,
      defaultSize: const Size(square, _meterHeight),
      defaultArgs: '',
      inputs: const [PortSpec(kind: PatchPortKind.audio)],
      outputs: const [PortSpec(kind: PatchPortKind.control, label: 'peak')],
      buildBody: (ctx, node, controller) =>
          MeterNodeBody.peak(node: node, controller: controller),
      readsGuiValue: true,
      guiValueRead: GuiValueRead.display,
      displayRead: (gateway, instance, handle) =>
          gateway.readMeter(instance, handle),
    ),
  );

  registry.register(
    NodeDescriptor(
      type: PatchObjectTypes.dLevelmeter,
      defaultSize: const Size(square, _meterHeight),
      defaultArgs: '',
      inputs: const [PortSpec(kind: PatchPortKind.audio)],
      outputs: const [PortSpec(kind: PatchPortKind.control, label: 'dB')],
      buildBody: (ctx, node, controller) =>
          MeterNodeBody.level(node: node, controller: controller),
      readsGuiValue: true,
      guiValueRead: GuiValueRead.display,
      displayRead: (gateway, instance, handle) =>
          gateway.readLevelMeter(instance, handle),
    ),
  );

  registry.register(
    NodeDescriptor(
      type: PatchObjectTypes.dGridmeter,
      // A cell per signal inlet, as wide as the inlets need.
      sizeForArgs: (args) {
        final cells = _firstCount(args, fallback: 1, max: 64);
        return Size(
          (cells * _gridMeterCell).clamp(
            PatchCanvasConstants.minWidthForPorts(cells),
            double.infinity,
          ),
          square,
        );
      },
      defaultArgs: '',
      inputs: const [PortSpec(kind: PatchPortKind.audio)],
      outputs: const [PortSpec(kind: PatchPortKind.control, label: 'mutes')],
      buildBody: (ctx, node, controller) =>
          GridMeterNodeBody(node: node, controller: controller),
      readsGuiValue: true,
      guiValueRead: GuiValueRead.display,
      displayRead: (gateway, instance, handle) =>
          gateway.readGridMeter(instance, handle),
    ),
  );

  registry.register(
    NodeDescriptor(
      type: PatchObjectTypes.dNumber,
      // A number box, one line tall, with room for its mode mark.
      defaultSize: Size(_numberBoxWidth + 16, lineHeight),
      defaultArgs: '',
      inputs: const [
        PortSpec(kind: PatchPortKind.audio),
        PortSpec(kind: PatchPortKind.control, label: 'ramp'),
      ],
      outputs: const [
        PortSpec(kind: PatchPortKind.audio, label: 'out'),
        PortSpec(kind: PatchPortKind.control, label: 'monitor'),
      ],
      buildBody: (ctx, node, controller) =>
          SignalNumberNodeBody(node: node, controller: controller),
      readsGuiValue: true,
      guiValueRead: GuiValueRead.display,
      displayRead: (gateway, instance, handle) =>
          gateway.readSignalNumber(instance, handle),
    ),
  );

  registry.register(
    NodeDescriptor(
      type: PatchObjectTypes.dScope,
      defaultSize: _scopeSize,
      defaultArgs: '',
      inputs: const [
        PortSpec(kind: PatchPortKind.audio),
        PortSpec(kind: PatchPortKind.audio, label: 'y'),
      ],
      outputs: const [],
      buildBody: (ctx, node, controller) =>
          ScopeNodeBody(node: node, controller: controller),
      readsGuiValue: true,
      guiValueRead: GuiValueRead.display,
      displayRead: (gateway, instance, handle) =>
          gateway.readScope(instance, handle),
    ),
  );

  registry.register(
    NodeDescriptor(
      type: PatchObjectTypes.dSpectroscope,
      defaultSize: _graphSize,
      defaultArgs: '',
      inputs: const [
        PortSpec(kind: PatchPortKind.audio),
        PortSpec(kind: PatchPortKind.audio, label: 'imaginary'),
      ],
      outputs: const [],
      buildBody: (ctx, node, controller) =>
          SpectroscopeNodeBody(node: node, controller: controller),
      readsGuiValue: true,
      guiValueRead: GuiValueRead.display,
      displayRead: (gateway, instance, handle) =>
          gateway.readSpectrum(instance, handle),
    ),
  );

  registry.register(
    NodeDescriptor(
      type: PatchObjectTypes.dPlot,
      // A subplot per inlet (`numpoints numplots ...`), as wide as they need.
      sizeForArgs: (args) {
        final plots = _countAt(args, 1, fallback: 1, max: 16);
        return Size(
          _graphSize.width.clamp(
            PatchCanvasConstants.minWidthForPorts(plots),
            double.infinity,
          ),
          _graphSize.height,
        );
      },
      defaultArgs: '',
      inputs: const [PortSpec(kind: PatchPortKind.audio)],
      outputs: const [],
      buildBody: (ctx, node, controller) =>
          PlotNodeBody(node: node, controller: controller),
      readsGuiValue: true,
      guiValueRead: GuiValueRead.display,
      displayRead: (gateway, instance, handle) =>
          gateway.readPlot(instance, handle),
    ),
  );

  registry.register(
    NodeDescriptor(
      type: PatchObjectTypes.dWaveform,
      defaultSize: _waveformSize,
      defaultArgs: '',
      inputs: const [
        PortSpec(kind: PatchPortKind.control, label: 'display start'),
        PortSpec(kind: PatchPortKind.control, label: 'display length'),
        PortSpec(kind: PatchPortKind.control, label: 'selection start'),
        PortSpec(kind: PatchPortKind.control, label: 'selection end'),
        PortSpec(kind: PatchPortKind.control, label: 'link'),
      ],
      outputs: const [
        PortSpec(kind: PatchPortKind.control, label: 'display start'),
        PortSpec(kind: PatchPortKind.control, label: 'display length'),
        PortSpec(kind: PatchPortKind.control, label: 'selection start'),
        PortSpec(kind: PatchPortKind.control, label: 'selection end'),
        PortSpec(kind: PatchPortKind.control, label: 'mouse'),
        PortSpec(kind: PatchPortKind.control, label: 'link'),
      ],
      buildBody: (ctx, node, controller) =>
          WaveformNodeBody(node: node, controller: controller),
      readsGuiValue: true,
      guiValueRead: GuiValueRead.display,
      displayRead: (gateway, instance, handle) =>
          gateway.readWaveform(instance, handle),
    ),
  );

  // ─── libYSE 3.2 mixer fader (issue #598) ───────────────────────────────
  // `~gain` keeps its slider and leaves the host to draw it: an audio object
  // whose body is an upright fader of `size` positions. Its GUI value is
  // `<position> <size>`, read whole so the two agree; a drag sends the
  // position to the left inlet, which also takes the signal.

  registry.register(
    NodeDescriptor(
      type: PatchObjectTypes.dGain,
      // A fader's throw tall, and as wide as its two inlets and outlets need.
      defaultSize: Size(PatchCanvasConstants.minWidthForPorts(2), 140),
      defaultArgs: '',
      inputs: const [
        PortSpec(kind: PatchPortKind.audio, label: 'signal'),
        PortSpec(kind: PatchPortKind.control, label: 'interp'),
      ],
      outputs: const [
        PortSpec(kind: PatchPortKind.audio, label: 'out'),
        PortSpec(kind: PatchPortKind.control, label: 'position'),
      ],
      buildBody: (ctx, node, controller) =>
          GainNodeBody(node: node, controller: controller),
      readsGuiValue: true,
    ),
  );

  // ─── libYSE 3.2 audio switch buttons (issue #624) ──────────────────────
  // `~ezdac` and `~ezadc` are `~dac` and `~adc` whose GUI value, `on` or
  // `off`, is the patch's audio switch, drawn by the host as a button. The
  // value is read-only: a click sends the opposite as a number to inlet 0.
  // The ports come from the engine — one per channel — and floor the width.

  for (final (type, input) in [
    (PatchObjectTypes.dEzdac, false),
    (PatchObjectTypes.dEzadc, true),
  ]) {
    registry.register(
      NodeDescriptor(
        type: type,
        // A button two channels wide, tall enough to click.
        defaultSize: Size(
          PatchCanvasConstants.minWidthForPorts(2),
          _audioSwitchHeight,
        ),
        defaultArgs: '',
        inputs: input
            ? const [PortSpec(kind: PatchPortKind.control, label: 'switch')]
            : const [
                PortSpec(kind: PatchPortKind.audio, label: 'L'),
                PortSpec(kind: PatchPortKind.audio, label: 'R'),
              ],
        outputs: input
            ? const [
                PortSpec(kind: PatchPortKind.audio, label: 'L'),
                PortSpec(kind: PatchPortKind.audio, label: 'R'),
              ]
            : const [],
        buildBody: (ctx, node, controller) =>
            AudioSwitchNodeBody(node: node, controller: controller),
        readsGuiValue: true,
      ),
    );
  }

  // ─── libYSE 3.2 playlist (issue #637) ──────────────────────────────────
  // `~playlist` keeps a list of sound file clips and leaves the host to draw
  // it, as Max's `playlist~` does: a row per clip. Its GUI value is read
  // whole, `<serial> <clips> <playing> <paused> <where>` and four cells per
  // clip, so the head and the clips always agree; a click, a drag across a
  // clip and a drag on its grip go to inlet 0 as the object's own messages.
  // A signal outlet per channel (`channelcount`, the first argument), then the
  // playhead, the notifications and getcontent's answer; the ports come from
  // the engine and floor the width.

  registry.register(
    NodeDescriptor(
      type: PatchObjectTypes.dPlaylist,
      sizeForArgs: (args) {
        final outlets = _firstCount(args, fallback: 2, max: 64) + 3;
        return Size(
          _playlistSize.width.clamp(
            PatchCanvasConstants.minWidthForPorts(outlets),
            double.infinity,
          ),
          _playlistSize.height,
        );
      },
      defaultArgs: '',
      inputs: const [PortSpec(kind: PatchPortKind.control, label: 'clips')],
      outputs: const [
        PortSpec(kind: PatchPortKind.audio, label: 'out 1'),
        PortSpec(kind: PatchPortKind.audio, label: 'out 2'),
        PortSpec(kind: PatchPortKind.audio, label: 'position'),
        PortSpec(kind: PatchPortKind.control, label: 'notifications'),
        PortSpec(kind: PatchPortKind.control, label: 'content'),
      ],
      buildBody: (ctx, node, controller) =>
          PlaylistNodeBody(node: node, controller: controller),
      readsGuiValue: true,
    ),
  );

  // ─── libYSE 3.2 filter editors (issue #485) ────────────────────────────
  // `~filtergraph` and `~zplane` hold a filter for the host to draw and drag:
  // a response curve with a handle per band, and poles and zeroes on the z
  // plane. Their GUI value is read whole — the engine's consistent snapshot,
  // a fixed count of numbers per cell — and is not settable: a drag sends the
  // object's own messages (`setparams` and `bang`, `pole` / `zero`), which
  // also send the new coefficients on. The ports come from the engine.

  const coefficientInputs = [
    PortSpec(kind: PatchPortKind.control, label: 'a1'),
    PortSpec(kind: PatchPortKind.control, label: 'a2'),
    PortSpec(kind: PatchPortKind.control, label: 'b1'),
    PortSpec(kind: PatchPortKind.control, label: 'b2'),
  ];

  registry.register(
    NodeDescriptor(
      type: PatchObjectTypes.dFiltergraph,
      defaultSize: _filterGraphSize,
      defaultArgs: '',
      inputs: const [
        PortSpec(kind: PatchPortKind.control),
        ...coefficientInputs,
        PortSpec(kind: PatchPortKind.control, label: 'frequency'),
        PortSpec(kind: PatchPortKind.control, label: 'gain'),
        PortSpec(kind: PatchPortKind.control, label: 'q'),
      ],
      outputs: const [
        PortSpec(kind: PatchPortKind.control, label: 'coefficients'),
        PortSpec(kind: PatchPortKind.control, label: 'frequency'),
        PortSpec(kind: PatchPortKind.control, label: 'gain'),
        PortSpec(kind: PatchPortKind.control, label: 'q'),
        PortSpec(kind: PatchPortKind.control, label: 'bandwidth'),
        PortSpec(kind: PatchPortKind.control, label: 'query'),
        PortSpec(kind: PatchPortKind.control, label: 'band'),
      ],
      buildBody: (ctx, node, controller) =>
          FilterGraphNodeBody(node: node, controller: controller),
      readsGuiValue: true,
    ),
  );

  registry.register(
    NodeDescriptor(
      type: PatchObjectTypes.dZplane,
      defaultSize: _zPlaneSize,
      defaultArgs: '',
      inputs: const [
        PortSpec(kind: PatchPortKind.control),
        ...coefficientInputs,
      ],
      outputs: const [
        PortSpec(kind: PatchPortKind.control, label: 'coefficients'),
        PortSpec(kind: PatchPortKind.control, label: 'zeroes'),
        PortSpec(kind: PatchPortKind.control, label: 'poles'),
        PortSpec(kind: PatchPortKind.control, label: 'gains'),
      ],
      buildBody: (ctx, node, controller) =>
          ZPlaneNodeBody(node: node, controller: controller),
      readsGuiValue: true,
    ),
  );
}

/// A `~filtergraph` at creation (issue #485): a response plot wide enough for
/// three decades and tall enough for ±24 dB, over its band strip.
const Size _filterGraphSize = Size(280, 160);

/// A `~zplane` at creation (issue #485): a square plane over its strip.
const Size _zPlaneSize = Size(160, 184);

/// A `~playlist` at creation (issue #637): five rows of clips, wide enough for
/// a name, its length and a selection to drag.
const Size _playlistSize = Size(
  280,
  PatchPlaylist.rowHeight * 5 + 2 * PatchPlaylist.inset,
);

/// Height of a `~ezdac` / `~ezadc` button (issue #624).
const double _audioSwitchHeight = 40;

/// Height of a `~meter` / `~levelmeter` bar (issue #571) — a fader's throw.
const double _meterHeight = 120;

/// Width of one `~gridmeter` cell at creation (issue #571).
const double _gridMeterCell = 20;

/// A `~scope` screen at creation (issue #571).
const Size _scopeSize = Size(160, 100);

/// A `~spectroscope` or `~plot` graph at creation (issue #571).
const Size _graphSize = Size(200, 110);

/// A `~waveform` view at creation (issue #571): wide enough to select in.
const Size _waveformSize = Size(240, 100);

/// The [index]th whitespace-separated argument of [args] as a count from 1 to
/// [max] — [fallback] when it is missing or not a number.
int _countAt(
  String args,
  int index, {
  required int fallback,
  required int max,
}) {
  final words = args.trim().split(RegExp(r'\s+'));
  final n = index < words.length ? num.tryParse(words[index]) : null;
  return n == null ? fallback : n.truncate().clamp(1, max);
}

/// The first argument of [args] as a count, as [_countAt] reads it.
int _firstCount(String args, {required int fallback, required int max}) =>
    _countAt(args, 0, fallback: fallback, max: max);

/// A `.preset` slot's side at creation (issue #477): room for its number.
const double _presetSlotSide = 20;

/// The widest and tallest a `.preset` opens at, however many slots it has.
const double _presetMaxSide = 384;

/// A `.preset` of [slots] at creation: [PresetGrid]'s rows and columns of
/// [_presetSlotSide] slots, within the canvas's bounds.
Size _presetSize(int slots) => Size(
  (PresetGrid.columnsFor(slots) * _presetSlotSide).clamp(
    PatchCanvasConstants.minWidthForPorts(2),
    _presetMaxSide,
  ),
  (PresetGrid.rowsFor(slots) * _presetSlotSide).clamp(
    _presetSlotSide,
    _presetMaxSide,
  ),
);

/// A `.function` editor's size at creation (issue #475): wide enough to draw
/// an envelope into, a Max-ish 200 by 100.
const Size _functionSize = Size(200, 100);

/// A `.nodes` field's size at creation (issue #476): square, as the field is.
const Size _nodesSize = Size(160, 160);

/// A `.matrixctrl` cell's side at creation (issue #474).
const double _gridCellSide = 14;

/// The widest and tallest a `.matrixctrl` opens at, however many cells it has.
const double _gridMaxSide = 384;

/// Width of one `.kslider` white key (issue #473).
const double _whiteKeyWidth = 12;

/// A `.kslider` at creation: 22 white keys (C3–C6) at 12 px (issue #473).
const double _keyboardWidth = 22 * _whiteKeyWidth;

/// A `.kslider` sized to the range its [gui] decoration shows (issue #515),
/// white keys keeping their width — the default range gives the creation size.
Size _keyboardSize(Map<String, String> gui) {
  final layout = KeyboardLayout.fromGui(
    gui[PatchGuiProperty.keyLow] ?? '',
    gui[PatchGuiProperty.keyHigh] ?? '',
  );
  return Size(layout.whiteCount * _whiteKeyWidth, _keyboardHeight);
}

/// Height of a `.kslider` — long enough to play by depth.
const double _keyboardHeight = 60;

/// Width of a `.nslider` staff (issue #473).
const double _staffWidth = 72;

/// Height of a `.nslider`: 30 half-spaces at 4.5 px.
const double _staffHeight = 135;

/// Side of a `.xyslider` pad (issue #472).
const double _xyPadSize = 120;

/// Width of one `.multislider` bar at creation (issue #472).
const double _bankBarWidth = 14;

/// The widest a `.multislider` opens at, however many cells it is built with.
const double _bankMaxWidth = 384;

/// Height of a `.multislider` — a fader's throw.
const double _bankHeight = 110;

/// The width the longest of [items]' names needs on one line — measured the
/// way an object box measures its line, padding and border included, so a name
/// fits wherever the box allowed it to (issue #471).
double _itemLabelWidth(ItemListArgs items) {
  var widest = 0.0;
  for (final label in items.labels) {
    widest = math.max(
      widest,
      PatchObjectBoxMetrics.sizeFor(text: label, inputs: 0, outputs: 0).width,
    );
  }
  return widest;
}

/// Room a `.umenu` keeps right of its name for the drop-down chevron.
const double _menuChevronWidth = 24;

/// Width a bare number box opens at — room for a few digits and their sign
/// before the cut corner, and no more: a readout that says `0.5` has no use for
/// the 110px the old `NUMBER · F` frame spent (issue #381).
const double _numberBoxWidth = 64;

/// Width a bare message box opens at — wider than a number box, because what
/// goes in it is words rather than digits — and keeps for a short message; a
/// longer one widens it ([_messageBoxWidthFor]). A `.l` opens at the same width
/// ([PatchListBox.defaultWidth]), but can be widened (issue #533).
const double _messageBoxWidth = 96;

/// The width a message box holding [text] needs: [_messageBoxWidth], or more
/// when the text is longer — measured the way an object box measures its line,
/// plus the extra padding the box keeps clear of its notched right edge
/// (`PatchMessageBox`), and capped where an object box is.
double _messageBoxWidthFor(String text) {
  if (text.trim().isEmpty) return _messageBoxWidth;
  final line = PatchObjectBoxMetrics.sizeFor(
    text: text.trim(),
    inputs: 0,
    outputs: 0,
  ).width;
  return math.max(
    _messageBoxWidth,
    math.min(
      line + PatchCanvasConstants.objectBoxPaddingH,
      PatchCanvasConstants.objectBoxMaxWidth,
    ),
  );
}

/// Side of a `.dial` — room for the knob and, in the gap at its foot, a
/// readout of a few digits (issue #470).
const double _dialSize = 56;

/// Width a `.led` / `.textbutton` opens at — a short label's worth beside the
/// lamp, or across the button.
const double _labelledControlWidth = 96;

/// Width a `.textedit` opens at — a few words.
const double _textFieldWidth = 128;

/// Height of the one-line GUI controls — the two number boxes and the message
/// box (issue #381), and since #470 the `.led`, `.textbutton`, `.textedit` and
/// `.l`.
///
/// **Measured**, not chosen: it is exactly what an object box spends on its own
/// single line, so a row of mixed nodes sits on one baseline instead of stepping
/// — and so the readout inside a number box is guaranteed the height its font
/// actually needs, whatever font the app resolves at runtime.
double _guiLineBoxHeight() =>
    PatchObjectBoxMetrics.sizeFor(text: '0', inputs: 1, outputs: 1).height;
