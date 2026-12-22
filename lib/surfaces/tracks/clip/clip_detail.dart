import 'package:material_ui/material_ui.dart';

import '../../../design/tokens/phi_spacing.dart';
import '../../../design/tokens/phi_type.dart';
import '../../../design/widgets/button/phi_pill_button.dart';
import '../../../engine/state/tracks/tracks_controller.dart';
import '../../midi/midi_file_drop_target.dart';
import '../devices/device_tools.dart';
import '../min_size_viewport.dart';
import 'clip_files.dart';
import 'slot_clip_view.dart';

/// The clip in the selected row (design `docs/design/tracks.md` §7), or what can
/// be put there. A MIDI file dropped on it goes into that row.
///
/// Build it again when the controller notifies.
class ClipDetail extends StatelessWidget {
  const ClipDetail({
    required this.controller,
    required this.files,
    required this.tools,
    super.key,
  });

  final TracksController controller;
  final ClipFiles files;
  final DeviceTools tools;

  static const Key newKey = Key('ClipDetail.new');
  static const Key importKey = Key('ClipDetail.import');

  @override
  Widget build(BuildContext context) {
    final cell = controller.selectedCell;
    final strip = cell == null ? null : controller.live.stripAt(cell.track);
    if (cell == null || strip == null) {
      return _message('select a slot to see its clip');
    }
    final slot = controller.slotIn(cell);
    final editor = controller.clipEditor;
    return MidiFileDropTarget(
      onFile: (bytes, name, _) => files.importInto(cell, bytes, name),
      child: slot != null && editor != null
          ? MinSizeViewport(
              minSize: const Size(680, 180),
              child: SlotClipView(
                key: ObjectKey(editor),
                controller: controller,
                cell: cell,
                slot: slot,
                strip: strip,
                editor: editor,
                files: files,
                tools: tools,
              ),
            )
          : _message(
              slot == null ? 'this slot is empty' : '${slot.clip} is gone',
              actions: [
                PhiPillButton(
                  key: newKey,
                  label: 'new clip',
                  onTap: () => controller.createClip(cell),
                ),
                PhiPillButton(
                  key: importKey,
                  label: 'import',
                  onTap: () => files.pickInto(cell),
                ),
              ],
            ),
    );
  }

  static Widget _message(String text, {List<Widget> actions = const []}) =>
      Center(
        child: SingleChildScrollView(
          child: Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: PhiSpacing.s2,
            runSpacing: PhiSpacing.s1,
            children: [
              Text(text, style: PhiType.caption()),
              ...actions,
            ],
          ),
        ),
      );
}
