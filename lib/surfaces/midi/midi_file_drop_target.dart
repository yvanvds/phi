import 'dart:typed_data';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/widgets.dart';

/// Takes a MIDI file that is dragged in from the desktop and dropped on [child].
/// Other files are ignored, and of several MIDI files only the first counts.
///
/// It is off in a tab that is not in front: the desktop does not know which one
/// is, and would drop the file on all of them.
class MidiFileDropTarget extends StatelessWidget {
  const MidiFileDropTarget({
    required this.onFile,
    required this.child,
    this.onHover,
    super.key,
  });

  /// Called with the contents, the name and the global position of the drop.
  final void Function(Uint8List bytes, String name, Offset position) onFile;

  /// Called with the global position while files are over [child], and with `null`
  /// when they no longer are.
  final ValueChanged<Offset?>? onHover;

  final Widget child;

  static bool _isMidiName(String name) {
    final lower = name.toLowerCase();
    return lower.endsWith('.mid') || lower.endsWith('.midi');
  }

  Future<void> _onDrop(DropDoneDetails details) async {
    for (final file in details.files) {
      if (!_isMidiName(file.name)) continue;
      onFile(await file.readAsBytes(), file.name, details.globalPosition);
      return;
    }
  }

  @override
  Widget build(BuildContext context) => DropTarget(
    enable: Visibility.of(context),
    onDragEntered: (details) => onHover?.call(details.globalPosition),
    onDragUpdated: (details) => onHover?.call(details.globalPosition),
    onDragExited: (_) => onHover?.call(null),
    onDragDone: _onDrop,
    child: child,
  );
}
