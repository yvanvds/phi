import 'dart:async';
import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;

import '../../../design/gestures/phi_drag_devices.dart';
import '../../../design/widgets/patcher/patch_playlist.dart';
import '../../../domain/patcher/patch_file_importer.dart';
import '../../../domain/patcher/patch_node.dart';
import '../../../domain/patcher/playlist_append.dart';
import '../../../domain/patcher/playlist_move_drag.dart';
import '../../../domain/patcher/playlist_select_drag.dart';
import '../../../domain/patcher/playlist_state.dart';
import '../../../domain/patcher/sound_file_name.dart';
import '../../../engine/state/patcher_controller.dart';
import 'gui_value_link.dart';

/// Body for the `~playlist` node — its clips as a live [PatchPlaylist]
/// (issue #637).
///
/// The object's GUI value ([PlaylistState]) is read whole and followed
/// through a [GuiValueLink], so the rows redraw when the list changes (its
/// serial moves) and the playhead moves while a clip plays.
///
/// **In run mode** the mouse does what it does on Max's `playlist~`, sent as
/// the messages the object takes on its left inlet:
///
/// - a click on a clip plays it (its number, as an int);
/// - a drag across a clip selects that part of its file
///   (`selection <clip> <start> <end>`, sent once on release);
/// - a drag on a row's grip moves the clip to the row it is dropped on
///   (`move <clip> <place>`);
/// - the wheel scrolls a list longer than the panel;
/// - sound files dropped on it from the desktop go in before the clip they
///   are dropped on, or at the end below the last one
///   (`append <file> <place>`, issue #654). A file that is not in the patch's
///   file folder yet is copied there first ([PatchFileImporter]), so the patch
///   finds it by name when it is opened again.
///
/// A file drop is not a pointer event, so the canvas's edit mode cannot switch
/// it off the way it does a press. The body checks instead that the point the
/// files are dropped on reaches it by hit test: in edit mode, or under a panel
/// drawn over it, it does not.
///
/// The object does the list work in the background, so a selection or a move
/// stays drawn as dropped until the list reports a change, or for
/// [holdFor] when it never does (a selection the object refused).
class PlaylistNodeBody extends StatefulWidget {
  const PlaylistNodeBody({
    required this.node,
    required this.controller,
    super.key,
  });

  final PatchNode node;
  final PatcherController controller;

  /// How long a dropped selection or move stays drawn while the list has not
  /// changed.
  static const Duration holdFor = Duration(seconds: 1);

  /// What the patch says when files that are not sound files are dropped.
  static const String notSoundText =
      'Only sound files can be dropped on a ~playlist';

  /// What the patch says when files are dropped while it has no file folder.
  static const String noFolderText =
      'Save the project first: a sound file dropped on a ~playlist is kept in '
      'its files folder';

  @override
  State<PlaylistNodeBody> createState() => _PlaylistNodeBodyState();
}

class _PlaylistNodeBodyState extends State<PlaylistNodeBody> {
  late final GuiValueLink _gui;
  late PlaylistState _state;

  /// The index of the clip in the top row.
  int _first = 0;

  /// How far two fingers on a touchpad moved past the last whole row.
  double _scrolled = 0;

  /// Where the pointer went down, in the body.
  Offset? _down;

  PlaylistSelectDrag? _selecting;
  PlaylistMoveDrag? _moving;

  /// Whether the gesture drawn is dropped and waits for the list to change,
  /// and the serial it waits to move from.
  bool _dropped = false;
  int _droppedSerial = 0;
  Timer? _hold;

  /// The place sound files dragged over the list would go in at, while they
  /// are.
  int? _dropAt;

  @override
  void initState() {
    super.initState();
    _gui = GuiValueLink(
      node: widget.node,
      controller: widget.controller,
      onInbound: _follow,
    );
    _state = PlaylistState.parse(_gui.value);
  }

  @override
  void didUpdateWidget(PlaylistNodeBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    _gui.rebind(widget.node);
  }

  @override
  void dispose() {
    _hold?.cancel();
    _gui.dispose();
    super.dispose();
  }

  void _follow(String raw) {
    final next = PlaylistState.parse(raw);
    if (next == _state) return;
    setState(() {
      if (_dropped && next.serial != _droppedSerial) _clearDropped();
      _state = next;
    });
  }

  void _clearDropped() {
    _hold?.cancel();
    _hold = null;
    _dropped = false;
    _selecting = null;
    _moving = null;
  }

  /// The index of the clip at [dy], or null for none.
  int? _indexAt(double dy) {
    final i = PatchPlaylist.indexAt(dy, _first);
    return i >= 0 && i < _state.count ? i : null;
  }

  void _press(Offset at) {
    if (_dropped) setState(_clearDropped);
    _down = at;
  }

  void _tap(Offset at) {
    final index = _indexAt(at.dy);
    if (index == null) return;
    widget.controller.setControlInt(widget.node.id, inlet: 0, value: index + 1);
  }

  void _start(double width) {
    final down = _down;
    if (down == null) return;
    final index = _indexAt(down.dy);
    if (index == null) return;
    setState(() {
      if (PatchPlaylist.onGrip(down.dx)) {
        _moving = PlaylistMoveDrag(clip: index + 1, count: _state.count);
      } else {
        _selecting = PlaylistSelectDrag(
          clip: index + 1,
          at: PatchPlaylist.fractionAt(down.dx, width),
        );
      }
    });
  }

  void _drag(Offset at, double width) {
    final moving = _moving;
    final selecting = _selecting;
    if (moving == null && selecting == null) return;
    setState(() {
      moving?.update(PatchPlaylist.indexAt(at.dy, _first) + 1);
      selecting?.update(PatchPlaylist.fractionAt(at.dx, width));
    });
  }

  void _drop() {
    final moving = _moving;
    final selecting = _selecting;
    _down = null;
    String? message;
    if (moving != null && moving.moves) message = moving.message;
    if (selecting != null && !selecting.isEmpty) message = selecting.message;
    if (message == null) {
      if (moving != null || selecting != null) setState(_clearDropped);
      return;
    }
    widget.controller.sendControlMessage(
      widget.node.id,
      inlet: 0,
      message: message,
    );
    setState(() {
      _dropped = true;
      _droppedSerial = _state.serial;
      _hold?.cancel();
      _hold = Timer(PlaylistNodeBody.holdFor, () {
        if (mounted) setState(_clearDropped);
      });
    });
  }

  void _cancel() {
    if (_dropped || (_moving == null && _selecting == null)) return;
    setState(_clearDropped);
  }

  void _scroll(PointerSignalEvent event, double height) {
    if (event is! PointerScrollEvent) return;
    final most = _state.count - PatchPlaylist.visibleRows(height);
    if (most <= 0 || event.scrollDelta.dy == 0) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (e) {
      final dy = (e as PointerScrollEvent).scrollDelta.dy;
      final next = (_first + (dy > 0 ? 1 : -1)).clamp(0, most);
      if (next != _first) setState(() => _first = next);
    });
  }

  /// Two fingers on a touchpad moved the rows by [dy]: a row at a time, once
  /// they have moved a row's height (issue #735).
  void _touchpadScroll(double dy, int most) {
    _scrolled -= dy;
    final rows = (_scrolled / PatchPlaylist.rowHeight).truncate();
    if (rows == 0) return;
    _scrolled -= rows * PatchPlaylist.rowHeight;
    final next = (_first + rows).clamp(0, most);
    if (next != _first) setState(() => _first = next);
  }

  /// Whether a pointer at [global] would reach this body: not in edit mode,
  /// not under something drawn over it.
  bool _reaches(Offset global) {
    if (!mounted) return false;
    final box = context.findRenderObject();
    if (box == null) return false;
    final result = HitTestResult();
    WidgetsBinding.instance.hitTestInView(
      result,
      global,
      View.of(context).viewId,
    );
    return result.path.any((entry) => entry.target == box);
  }

  /// The place files dropped at [local] go in at; `null` for the end.
  int? _placeAt(Offset local) => PlaylistAppend.placeAt(
    PatchPlaylist.indexAt(local.dy, _first),
    _state.count,
  );

  void _hover(DropEventDetails details) {
    final at = _reaches(details.globalPosition)
        ? _placeAt(details.localPosition) ?? _state.count + 1
        : null;
    if (at != _dropAt) setState(() => _dropAt = at);
  }

  void _leave(DropEventDetails _) {
    if (_dropAt != null) setState(() => _dropAt = null);
  }

  Future<void> _dropFiles(DropDoneDetails details) async {
    if (_dropAt != null) setState(() => _dropAt = null);
    if (!_reaches(details.globalPosition)) return;
    final place = _placeAt(details.localPosition);
    final controller = widget.controller;
    final sounds = [
      for (final file in details.files)
        if (SoundFileName.matches(file.path)) file.path,
    ];
    if (sounds.isEmpty) {
      controller.announce(PlaylistNodeBody.notSoundText);
      return;
    }
    final importer = controller.fileImporter;
    if (importer == null) {
      controller.announce(PlaylistNodeBody.noFolderText);
      return;
    }
    final names = <String>[];
    for (final path in sounds) {
      try {
        names.add(await importer.import(path));
      } on FileSystemException catch (e) {
        if (!mounted) return;
        controller.announce(
          'Could not copy ${p.basename(path)} into the patch\'s files: '
          '${e.osError?.message ?? e.message}',
        );
      }
    }
    if (!mounted) return;
    for (final message in PlaylistAppend.messages(names, place)) {
      widget.controller.sendControlMessage(
        widget.node.id,
        inlet: 0,
        message: message,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return DropTarget(
      onDragEntered: _hover,
      onDragUpdated: _hover,
      onDragExited: _leave,
      onDragDone: _dropFiles,
      child: _body(),
    );
  }

  Widget _body() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        // A list that shrank keeps its last row at the bottom.
        final most = _state.count - PatchPlaylist.visibleRows(size.height);
        _first = _first.clamp(0, most < 0 ? 0 : most);
        return Listener(
          onPointerSignal: (e) => _scroll(e, size.height),
          // Two fingers on a touchpad. Only a list longer than the panel takes
          // them from the canvas, and only up and down.
          child: GestureDetector(
            supportedDevices: const {PointerDeviceKind.trackpad},
            excludeFromSemantics: true,
            // Counts the way to the slop too, or the rows lag behind the fingers.
            dragStartBehavior: DragStartBehavior.down,
            onVerticalDragStart: most > 0 ? (_) => _scrolled = 0 : null,
            onVerticalDragUpdate: most > 0
                ? (d) => _touchpadScroll(d.delta.dy, most)
                : null,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              excludeFromSemantics: true,
              supportedDevices: PhiDragDevices.editing,
              onTapUp: (d) => _tap(d.localPosition),
              onPanDown: (d) => _press(d.localPosition),
              onPanStart: (_) => _start(size.width),
              onPanUpdate: (d) => _drag(d.localPosition, size.width),
              onPanEnd: (_) => _drop(),
              onPanCancel: _cancel,
              child: PatchPlaylist(
                state: _state,
                voice: widget.node.voice,
                first: _first,
                selecting: _selecting,
                moving: _moving,
                dropAt: _dropAt,
              ),
            ),
          ),
        );
      },
    );
  }
}
