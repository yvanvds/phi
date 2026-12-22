import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../domain/midi/midi_note.dart';
import '../../domain/midi/note_editor.dart';
import 'piano_roll_editor.dart';
import 'piano_roll_view.dart';
import 'velocity_lane.dart';

/// The piano roll of the clip in [editor], with its velocity lane below. They
/// share the [view], so a velocity stays under its note.
class ClipNotesView extends StatelessWidget {
  const ClipNotesView({
    required this.editor,
    required this.ghostNotes,
    required this.showGhost,
    required this.view,
    required this.onViewChanged,
    this.playhead,
    this.onAuditionNote,
    this.velocityHeight = 72,
    super.key,
  });

  final NoteEditor editor;

  /// What is played instead of the notes themselves, drawn dimly behind them.
  final List<MidiNote> ghostNotes;
  final bool showGhost;

  /// The zoom and scroll position, or `null` until there is one.
  final PianoRollView? view;
  final ValueChanged<PianoRollView> onViewChanged;

  /// Where the clip plays, in beats.
  final ValueListenable<double>? playhead;

  /// Called with a note that is clicked or stepped in, to let it be heard.
  final ValueChanged<MidiNote>? onAuditionNote;

  final double velocityHeight;

  @override
  Widget build(BuildContext context) {
    final clip = editor.clip;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: PianoRollEditor(
            editor: editor,
            ghostNotes: ghostNotes,
            showGhost: showGhost,
            bars: clip.bars,
            beatsPerBar: clip.beatsPerBar,
            playhead: playhead,
            view: view,
            onViewChanged: onViewChanged,
            onAuditionNote: onAuditionNote,
          ),
        ),
        const SizedBox(height: 8),
        Padding(
          padding: const EdgeInsets.only(right: PianoRollEditor.scrollbarWidth),
          child: VelocityLane(
            editor: editor,
            notes: clip.notes,
            bars: clip.bars,
            beatsPerBar: clip.beatsPerBar,
            view: view,
            onViewChanged: onViewChanged,
            height: velocityHeight,
          ),
        ),
      ],
    );
  }
}
