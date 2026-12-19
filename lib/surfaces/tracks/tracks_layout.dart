import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../domain/session/session_state.dart';
import '../../engine/engine.dart';
import '../../engine/state/tracks/tracks_controller.dart';
import 'min_size_viewport.dart';
import 'track_columns.dart';
import 'tracks_browser_area.dart';
import 'tracks_detail_area.dart';
import 'tracks_header.dart';

/// The regions of the Tracks surface: a header, the browser area at the left of
/// the columns, and the detail area below them.
class TracksLayout extends StatefulWidget {
  const TracksLayout({
    required this.engine,
    required this.session,
    required this.controller,
    super.key,
  });

  final PhiEngine engine;
  final SessionState session;
  final TracksController controller;

  @override
  State<TracksLayout> createState() => _TracksLayoutState();
}

class _TracksLayoutState extends State<TracksLayout> {
  bool _browserOpen = false;
  bool _detailOpen = false;
  double _detailHeight = 220;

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
            TracksDetailArea(
              open: _detailOpen,
              height: detailHeight,
              onToggle: () => setState(() => _detailOpen = !_detailOpen),
              onResize: (delta) => setState(
                () => _detailHeight = (detailHeight + delta).clamp(
                  TracksDetailArea.minHeight,
                  maxDetail,
                ),
              ),
            ),
          ],
        );
      },
    ),
  );
}
