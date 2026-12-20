import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../design/tokens/phi_type.dart';
import '../../domain/session/session_state.dart';
import '../../engine/engine.dart';
import '../../engine/state/tracks/track_strip.dart';
import '../../engine/state/tracks/tracks_controller.dart';
import 'devices/device_line_view.dart';
import 'devices/device_tools.dart';
import 'min_size_viewport.dart';
import 'track_columns.dart';
import 'tracks_browser_area.dart';
import 'tracks_detail_area.dart';
import 'tracks_header.dart';

/// The regions of the Tracks surface: a header, the browser area at the left of
/// the columns, and the detail area below them with the device line of the
/// selected track. Selecting another track opens the detail area.
class TracksLayout extends StatefulWidget {
  const TracksLayout({
    required this.engine,
    required this.session,
    required this.controller,
    required this.tools,
    super.key,
  });

  final PhiEngine engine;
  final SessionState session;
  final TracksController controller;
  final DeviceTools tools;

  @override
  State<TracksLayout> createState() => _TracksLayoutState();
}

class _TracksLayoutState extends State<TracksLayout> {
  bool _browserOpen = false;
  bool _detailOpen = false;
  double _detailHeight = 300;
  TrackStrip? _selected;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onControllerChanged);
    _selected = widget.controller.selected;
  }

  @override
  void didUpdateWidget(TracksLayout oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.controller == oldWidget.controller) return;
    oldWidget.controller.removeListener(_onControllerChanged);
    widget.controller.addListener(_onControllerChanged);
    _selected = widget.controller.selected;
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    super.dispose();
  }

  void _onControllerChanged() {
    final selected = widget.controller.selected;
    if (identical(selected, _selected)) return;
    setState(() {
      _selected = selected;
      if (selected != null) _detailOpen = true;
    });
  }

  @override
  Widget build(BuildContext context) => MinSizeViewport(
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
                  ),
                  Expanded(
                    child: TrackColumns(
                      engine: widget.engine,
                      session: widget.session,
                      controller: widget.controller,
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
                final selected = widget.controller.selected;
                return TracksDetailArea(
                  title: selected == null
                      ? 'DEVICES'
                      : 'DEVICES · ${selected.name}',
                  open: _detailOpen,
                  height: detailHeight,
                  onToggle: () => setState(() => _detailOpen = !_detailOpen),
                  onResize: (delta) => setState(
                    () => _detailHeight = (detailHeight + delta).clamp(
                      TracksDetailArea.minHeight,
                      maxDetail,
                    ),
                  ),
                  child: selected == null
                      ? Center(
                          child: Text(
                            'select a track to see its devices',
                            style: PhiType.caption(),
                          ),
                        )
                      : DeviceLineView(
                          key: ObjectKey(selected),
                          controller: widget.controller,
                          strip: selected,
                          tools: widget.tools,
                        ),
                );
              },
            ),
          ],
        );
      },
    ),
  );
}
