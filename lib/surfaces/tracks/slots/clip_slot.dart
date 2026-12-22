import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../../design/tokens/phi_colors.dart';
import '../../../design/tokens/phi_radii.dart';
import '../../../design/tokens/phi_spacing.dart';
import '../../../design/tokens/phi_type.dart';
import '../../../design/widgets/inline_editable_text/inline_editable_text.dart';
import '../../../domain/midi/midi_clip.dart';
import '../../../domain/project/entity_address.dart';
import '../../../domain/tracks/edit/slot_location.dart';
import '../../../domain/tracks/track_slot.dart';
import 'queued_blink.dart';
import 'slot_button.dart';
import 'slot_drag.dart';
import 'slot_drag_feedback.dart';
import 'slot_record_button.dart';
import 'slot_recording.dart';

/// A filled slot: a launch button, and the name and length of its clip, which
/// can be dragged. On the armed track it also has a record button.
///
/// A clip in two or more slots looks like a ghost in all of them: an outline
/// without a fill, and how many there are.
class ClipSlot extends StatelessWidget {
  const ClipSlot({
    required this.location,
    required this.slot,
    required this.clip,
    required this.missingDomain,
    required this.uses,
    required this.color,
    required this.selected,
    required this.highlighted,
    required this.queued,
    required this.position,
    required this.recording,
    required this.renaming,
    required this.onPressed,
    required this.onLaunch,
    required this.onRecord,
    required this.onRename,
    required this.onRenameDone,
    required this.onRenameSubmitted,
    super.key,
  });

  final SlotLocation location;
  final TrackSlot slot;

  /// The clip, or `null` when it is gone.
  final MidiClip? clip;

  /// The time domain of the track when that is gone, or else `null`. Without it the
  /// slot cannot play.
  final EntityAddress? missingDomain;

  /// How many slots use the clip, this one included.
  final int uses;

  /// The colour of the track.
  final Color color;

  final bool selected;

  /// Whether another slot on the same clip is selected or under the pointer.
  final bool highlighted;

  final bool queued;

  /// Where in the clip it plays, in beats. `null` while it does not.
  final ValueListenable<double>? position;

  /// `null` on a track that is not armed.
  final SlotRecording? recording;

  final bool renaming;

  /// Called for a press anywhere but on a button.
  final PointerDownEventListener onPressed;

  final VoidCallback onLaunch;
  final VoidCallback onRecord;
  final ValueChanged<String> onRename;
  final VoidCallback onRenameDone;

  /// Called after [onRenameDone] when `Enter` ended the rename.
  final VoidCallback onRenameSubmitted;

  static const Key launchKey = Key('ClipSlot.launch');
  static const Key recordKey = Key('ClipSlot.record');
  static const Key progressKey = Key('ClipSlot.progress');

  /// On the outline of a slot whose clip is in other slots too.
  static const Key ghostKey = Key('ClipSlot.ghost');

  bool get isGhost => uses > 1;

  bool get _canPlay => clip != null && missingDomain == null;

  String get _launchTooltip => switch (missingDomain) {
    _ when clip == null => '${slot.clip} is gone',
    final domain? =>
      'The time domain $domain is gone.\n'
          'Choose another one at the bottom of the column.',
    null => 'Launch ${slot.clip.name}',
  };

  String get _description {
    final clip = this.clip;
    if (clip == null) return '${slot.clip} is gone';
    final bars = clip.bars == 1 ? '1 bar' : '${clip.bars} bars';
    return [
      '${slot.clip}',
      '$bars of ${clip.beatsPerBar} beats',
      if (isGhost) 'used in $uses slots',
    ].join('\n');
  }

  @override
  Widget build(BuildContext context) => DecoratedBox(
    key: isGhost ? ghostKey : null,
    decoration: BoxDecoration(
      color: isGhost ? null : PhiColors.bg3,
      border: Border.all(
        color: selected
            ? PhiColors.fg1
            : highlighted
            ? PhiColors.lineHot
            : isGhost
            ? color.withValues(alpha: 0.4)
            : PhiColors.line1,
      ),
      borderRadius: PhiRadii.all1,
    ),
    child: Stack(
      fit: StackFit.expand,
      children: [
        if (position case final position? when clip != null)
          _progress(position),
        Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            QueuedBlink(
              active: queued,
              child: SlotButton(
                key: launchKey,
                icon: Icons.play_arrow,
                tooltip: _launchTooltip,
                color: queued || position != null ? color : PhiColors.fg2,
                onPressed: _canPlay ? onLaunch : null,
              ),
            ),
            Expanded(child: renaming ? _editor() : _handle()),
            if (recording case final recording?)
              SlotRecordButton(
                key: recordKey,
                recording: recording,
                onPressed: _canPlay ? onRecord : null,
              ),
          ],
        ),
      ],
    ),
  );

  Widget _progress(ValueListenable<double> position) => Align(
    alignment: Alignment.bottomLeft,
    child: ValueListenableBuilder<double>(
      valueListenable: position,
      builder: (context, beats, _) => FractionallySizedBox(
        key: progressKey,
        widthFactor: (beats / clip!.totalBeats).clamp(0, 1),
        child: Container(height: 2, color: color),
      ),
    ),
  );

  Widget _editor() => Align(
    alignment: Alignment.centerLeft,
    child: InlineEditableText(
      value: slot.clip.name,
      startsEditing: true,
      onChanged: onRename,
      onEditingDone: onRenameDone,
      onSubmitted: onRenameSubmitted,
      style: PhiType.monoS().copyWith(color: PhiColors.fg0),
    ),
  );

  Widget _handle() => Listener(
    onPointerDown: onPressed,
    child: Draggable<SlotDrag>(
      data: SlotDrag(location),
      dragAnchorStrategy: pointerDragAnchorStrategy,
      feedback: SlotDragFeedback(clip: slot.clip.name),
      child: Tooltip(
        message: _description,
        waitDuration: const Duration(milliseconds: 600),
        child: ColoredBox(color: Colors.transparent, child: _label()),
      ),
    ),
  );

  Widget _label() {
    final clip = this.clip;
    final small = PhiType.monoS().copyWith(color: PhiColors.fg2);
    return Padding(
      padding: const EdgeInsets.only(right: PhiSpacing.s0),
      child: Row(
        children: [
          Expanded(
            child: Text(
              slot.clip.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: PhiType.monoS().copyWith(
                color: clip == null
                    ? PhiColors.fg3
                    : position != null
                    ? color
                    : PhiColors.fg0,
              ),
            ),
          ),
          if (isGhost) ...[
            const SizedBox(width: PhiSpacing.s1),
            Text('×$uses', style: small.copyWith(color: color)),
          ],
          if (clip != null) ...[
            const SizedBox(width: PhiSpacing.s1),
            Text('${clip.bars}b', style: small),
          ],
        ],
      ),
    );
  }
}
