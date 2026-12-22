import 'package:flutter/widgets.dart';

import '../../design/widgets/dialog/confirm_dialog.dart';
import '../../domain/midi/note_editor.dart';
import 'clip_transport_row.dart';

/// The [ClipTransportRow] of the clip in [editor]: sets its length, after a
/// question when notes would fall outside, and the auto-extend switch.
class ClipLengthRow extends StatefulWidget {
  const ClipLengthRow({required this.editor, this.transport, super.key});

  final NoteEditor editor;

  /// The transport buttons, or `null` for none.
  final ClipTransportControls? transport;

  @override
  State<ClipLengthRow> createState() => _ClipLengthRowState();
}

class _ClipLengthRowState extends State<ClipLengthRow> {
  /// Slack so a note ending exactly on the clip's end doesn't read as outside it.
  static const double _epsilon = 1e-9;

  /// Guards against re-entrancy while the shrink-warning dialog is open: showing
  /// it blurs the length field, whose commit-on-blur would otherwise fire a
  /// second [_apply] and stack a duplicate dialog.
  bool _dialogOpen = false;

  /// Apply an edited clip length. Growing (or a same-size meter change) applies
  /// at once; shrinking below where notes live first warns — some notes would
  /// fall outside the loop window and never play (design §5). A rejected shrink
  /// leaves the length untouched and snaps the field back.
  Future<void> _apply({int? bars, int? beatsPerBar}) async {
    if (_dialogOpen) return;
    // Another clip can be selected while the dialog is open.
    final editor = widget.editor;
    final clip = editor.clip;
    final newBars = bars ?? clip.bars;
    final newBeatsPerBar = beatsPerBar ?? clip.beatsPerBar;
    final newTotal = newBars * newBeatsPerBar;
    final strands = clip.notes.any(
      (n) => n.start + n.duration > newTotal + _epsilon,
    );
    if (newTotal < clip.totalBeats && strands) {
      _dialogOpen = true;
      final confirmed = await ConfirmDialog.show(
        context,
        title: 'shrink clip',
        message:
            'Some notes fall outside the new length and won\'t play in the '
            'loop. Shrink anyway?',
        confirmLabel: 'shrink',
      );
      _dialogOpen = false;
      if (!confirmed) {
        if (mounted) setState(() {}); // snap the field back to the old length
        return;
      }
    }
    editor.setLength(bars: newBars, beatsPerBar: newBeatsPerBar);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final editor = widget.editor;
    return ClipTransportRow(
      bars: editor.clip.bars,
      beatsPerBar: editor.clip.beatsPerBar,
      autoExtend: editor.autoExtend,
      onBarsChanged: (value) => _apply(bars: value),
      onBeatsPerBarChanged: (value) => _apply(beatsPerBar: value),
      onAutoExtendChanged: (value) => setState(() => editor.autoExtend = value),
      transport: widget.transport,
    );
  }
}
