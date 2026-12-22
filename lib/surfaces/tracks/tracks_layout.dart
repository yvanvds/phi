import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../design/tokens/phi_type.dart';
import '../../domain/session/session_state.dart';
import '../../engine/engine.dart';
import '../../engine/state/tracks/tracks_controller.dart';
import '../../engine/state/tracks/tracks_detail.dart';
import 'browser/browser_model.dart';
import 'browser/tracks_browser.dart';
import 'clip/clip_detail.dart';
import 'clip/clip_files.dart';
import 'detail_header.dart';
import 'devices/device_line_view.dart';
import 'devices/device_tools.dart';
import 'devices/preset_saved.dart';
import 'min_size_viewport.dart';
import 'track_columns.dart';
import 'tracks_browser_area.dart';
import 'tracks_detail_area.dart';
import 'tracks_header.dart';

/// The regions of the Tracks surface: a header, the browser at the left of the
/// columns, and the detail area below them with the clip in the selected slot
/// or the device line of the selected track. Selecting another of either opens the
/// detail area.
class TracksLayout extends StatefulWidget {
  const TracksLayout({
    required this.engine,
    required this.session,
    required this.controller,
    required this.files,
    required this.tools,
    super.key,
  });

  final PhiEngine engine;
  final SessionState session;
  final TracksController controller;
  final ClipFiles files;
  final DeviceTools tools;

  @override
  State<TracksLayout> createState() => _TracksLayoutState();
}

class _TracksLayoutState extends State<TracksLayout> {
  bool _browserOpen = false;
  bool _detailOpen = false;
  double _detailHeight = 300;
  final BrowserModel _browser = BrowserModel();

  /// The last [_shown] track or slot.
  Object? _lastShown;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onControllerChanged);
    _lastShown = _shown;
  }

  @override
  void didUpdateWidget(TracksLayout oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.controller == oldWidget.controller) return;
    oldWidget.controller.removeListener(_onControllerChanged);
    widget.controller.addListener(_onControllerChanged);
    _lastShown = _shown;
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    _browser.dispose();
    super.dispose();
  }

  /// Which track's devices or which slot's clip there is to see, or `null`. It
  /// stays equal through a rename or a move of the track.
  Object? get _shown {
    final controller = widget.controller;
    final strip = controller.selected;
    if (strip == null) return null;
    if (controller.detail == TracksDetail.devices) return strip;
    final slot = controller.selectedSlot;
    return slot == null ? null : (strip, slot.slotId);
  }

  void _onControllerChanged() {
    final shown = _shown;
    if (shown == _lastShown) return;
    setState(() {
      _lastShown = shown;
      if (shown != null) _detailOpen = true;
    });
  }

  /// Shows a new preset in the browser, to give it a name.
  bool _onPresetSaved(PresetSaved saved) {
    setState(() => _browserOpen = true);
    _browser.nameNew(saved.preset, heading: BrowserModel.presets);
    return true;
  }

  void _showDetail(TracksDetail detail) {
    widget.controller.showDetail(detail);
    setState(() => _detailOpen = true);
  }

  @override
  Widget build(BuildContext context) => NotificationListener<PresetSaved>(
    onNotification: _onPresetSaved,
    child: _regions(),
  );

  Widget _regions() => MinSizeViewport(
    minSize: const Size(160, 140),
    child: LayoutBuilder(
      builder: (context, constraints) {
        final maxDetail = math.max(
          TracksDetailArea.minHeight,
          constraints.maxHeight * 0.6,
        );
        final detailHeight = math.min(_detailHeight, maxDetail);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TracksHeader(controller: widget.controller),
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TracksBrowserArea(
                    open: _browserOpen,
                    width: math.min(
                      TracksBrowserArea.openWidth,
                      constraints.maxWidth / 2,
                    ),
                    onToggle: () =>
                        setState(() => _browserOpen = !_browserOpen),
                    child: TracksBrowser(
                      controller: widget.controller,
                      model: _browser,
                      tools: widget.tools,
                    ),
                  ),
                  Expanded(
                    child: TrackColumns(
                      engine: widget.engine,
                      session: widget.session,
                      controller: widget.controller,
                      files: widget.files,
                    ),
                  ),
                ],
              ),
            ),
            ListenableBuilder(
              listenable: Listenable.merge([
                widget.controller,
                widget.controller.live.tree,
                widget.controller.live.returns,
              ]),
              builder: (context, _) {
                return TracksDetailArea(
                  header: DetailHeader(
                    controller: widget.controller,
                    onPicked: _showDetail,
                  ),
                  open: _detailOpen,
                  height: detailHeight,
                  onToggle: () => setState(() => _detailOpen = !_detailOpen),
                  onResize: (delta) => setState(
                    () => _detailHeight = (detailHeight + delta).clamp(
                      TracksDetailArea.minHeight,
                      maxDetail,
                    ),
                  ),
                  child: _detail(),
                );
              },
            ),
          ],
        );
      },
    ),
  );

  Widget _detail() {
    final controller = widget.controller;
    if (controller.detail == TracksDetail.clip) {
      return ClipDetail(
        controller: controller,
        files: widget.files,
        tools: widget.tools,
      );
    }
    final selected = controller.selected;
    return selected == null
        ? Center(
            child: Text(
              'select a track to see its devices',
              style: PhiType.caption(),
            ),
          )
        : DeviceLineView(
            key: ObjectKey(selected),
            controller: controller,
            strip: selected,
            tools: widget.tools,
          );
  }
}
