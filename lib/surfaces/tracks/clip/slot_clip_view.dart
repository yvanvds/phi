import 'package:flutter/widgets.dart';

import '../../../design/tokens/phi_spacing.dart';
import '../../../design/widgets/button/phi_pill_button.dart';
import '../../../domain/midi/midi_note.dart';
import '../../../domain/midi/note_editor.dart';
import '../../../domain/tracks/edit/slot_cell.dart';
import '../../../domain/tracks/edit/slot_location.dart';
import '../../../domain/tracks/slot_preview.dart';
import '../../../domain/tracks/track.dart';
import '../../../domain/tracks/track_slot.dart';
import '../../../engine/state/tracks/track_strip.dart';
import '../../../engine/state/tracks/tracks_controller.dart';
import '../../midi/clip_length_row.dart';
import '../../midi/clip_notes_view.dart';
import '../../midi/piano_roll_view.dart';
import '../../midi/snap_picker.dart';
import '../devices/device_tools.dart';
import 'clip_files.dart';
import 'slot_settings.dart';

/// Edits the [slot] in [cell]: its settings at the left, and the notes of its clip
/// in a piano roll. Behind the notes is what [strip] plays for this slot, and the
/// playhead moves while it does. A note that is clicked or stepped in is heard on
/// the track.
///
/// Give it a key per [editor], so that the zoom stays when a ghost of the same clip
/// is selected.
class SlotClipView extends StatefulWidget {
  const SlotClipView({
    required this.controller,
    required this.cell,
    required this.slot,
    required this.strip,
    required this.editor,
    required this.files,
    required this.tools,
    super.key,
  });

  final TracksController controller;
  final SlotCell cell;
  final TrackSlot slot;

  /// The track of [cell].
  final TrackStrip strip;

  /// Edits the clip of [slot].
  final NoteEditor editor;

  final ClipFiles files;
  final DeviceTools tools;

  static const Key snapKey = Key('SlotClipView.snap');
  static const Key importKey = Key('SlotClipView.import');
  static const Key exportKey = Key('SlotClipView.export');

  static const double _settingsWidth = 212;

  @override
  State<SlotClipView> createState() => _SlotClipViewState();
}

class _SlotClipViewState extends State<SlotClipView> {
  late final SlotPreview _preview = SlotPreview(
    customTransforms: widget.tools.customTransforms,
  );
  PianoRollView? _view;

  SlotLocation get _location => SlotLocation(widget.cell.track, widget.slot.id);

  @override
  Widget build(BuildContext context) {
    final player = widget.controller.live.players.at(widget.cell.track);
    return ListenableBuilder(
      listenable: Listenable.merge([
        widget.editor,
        widget.strip,
        widget.tools.changes,
        player,
        widget.controller.live.recorder,
      ]),
      builder: (context, _) => Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(width: SlotClipView._settingsWidth, child: _settings()),
          const SizedBox(width: PhiSpacing.s3),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _toolbar(),
                const SizedBox(height: PhiSpacing.s1),
                Expanded(
                  child: ClipNotesView(
                    editor: widget.editor,
                    ghostNotes: _playedNotes(),
                    showGhost: true,
                    onAuditionNote: (note) =>
                        widget.controller.previewNote(_location, note),
                    playhead: player?.playing?.id == widget.slot.id
                        ? player?.position
                        : null,
                    view: _view,
                    onViewChanged: (view) => setState(() => _view = view),
                    velocityHeight: 48,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _settings() {
    return SlotSettings(
      key: ValueKey(_location),
      controller: widget.controller,
      location: _location,
      slot: widget.slot,
      clipBeats: widget.editor.clip.totalBeats,
    );
  }

  Widget _toolbar() {
    final editor = widget.editor;
    return Row(
      children: [
        Expanded(child: ClipLengthRow(editor: editor)),
        const SizedBox(width: PhiSpacing.s2),
        SnapPicker(
          key: SlotClipView.snapKey,
          value: editor.gridDivision,
          onChanged: (grid) => setState(() => editor.gridDivision = grid),
        ),
        const SizedBox(width: PhiSpacing.s2),
        PhiPillButton(
          key: SlotClipView.importKey,
          label: 'import',
          onTap: () => widget.files.pickInto(widget.cell),
        ),
        const SizedBox(width: PhiSpacing.s1),
        PhiPillButton(
          key: SlotClipView.exportKey,
          label: 'export',
          onTap: () => widget.files.export(widget.slot.clip),
        ),
      ],
    );
  }

  /// What the track plays for this slot, with what is being recorded.
  List<MidiNote> _playedNotes() {
    final clip = widget.controller.clipAt(widget.slot.clip);
    final track = widget.strip.payload;
    if (clip == null || track is! Track) return const [];
    return _preview.notesOf(
      clip: widget.controller.live.recorder.withTake(widget.slot.clip, clip),
      slot: widget.slot,
      midi: track.midi,
      context: widget.tools.context,
    );
  }
}
