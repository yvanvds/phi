import 'package:flutter/widgets.dart';
import 'package:phi/domain/shell_layout/layout_node.dart';
import 'package:phi/domain/shell_layout/shell_layout.dart';
import 'package:phi/shell/layout/shell_layout_controller.dart';
import 'package:phi/shell/layout/workstation_pane.dart';

/// Puts [child] in a real pane, which takes the focus on every pointer down, as in
/// the app (issue #741).
class SurfaceInPane extends StatefulWidget {
  const SurfaceInPane({required this.child, super.key});

  final Widget child;

  @override
  State<SurfaceInPane> createState() => _SurfaceInPaneState();
}

class _SurfaceInPaneState extends State<SurfaceInPane> {
  static const LayoutPane _pane = LayoutPane(
    id: 'p1',
    tabs: ['tracks'],
    active: 'tracks',
  );

  final ShellLayoutController _controller = ShellLayoutController(
    layout: const ShellLayout(root: _pane),
    activePaneId: _pane.id,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => WorkstationPane(
    pane: _pane,
    isActivePane: true,
    controller: _controller,
    contentFor: (_, {required active}) => widget.child,
    labelFor: (id) => id,
  );
}
