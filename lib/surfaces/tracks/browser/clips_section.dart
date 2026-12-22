import 'package:material_ui/material_ui.dart';

import '../../../design/tokens/phi_colors.dart';
import '../../../design/tokens/phi_spacing.dart';
import '../../../design/widgets/dialog/confirm_dialog.dart';
import '../../../design/widgets/dialog/delete_impact_dialog.dart';
import '../../../domain/project/entity_address.dart';
import '../../../engine/state/tracks/tracks_controller.dart';
import '../../../engine/state/tracks/tracks_library.dart';
import 'browser_heading.dart';
import 'browser_hint.dart';
import 'browser_model.dart';
import 'browser_row.dart';
import 'clip_drag.dart';
import 'clip_drop_target.dart';

/// The clips in the browser, with their groups. A clip goes to a slot, and into
/// another group, by dragging.
class ClipsSection extends StatelessWidget {
  const ClipsSection({
    required this.controller,
    required this.model,
    required this.clips,
    super.key,
  });

  final TracksController controller;
  final BrowserModel model;

  /// What to show: a part of [TracksLibrary.clips] while searching.
  final List<(EntityAddress, {bool isGroup})> clips;

  static const String newGroupLabel = 'new group';
  static const String deleteUnusedLabel = 'delete unused clips';

  /// How many names the question before deleting the unused clips has.
  static const int _namesInQuestion = 8;

  TracksLibrary get _library => controller.library;

  /// Whether every group around [address] is open.
  bool _isVisible(EntityAddress address) {
    for (var group = address.parent; group != null; group = group.parent) {
      if (!model.isOpen(group)) return false;
    }
    return true;
  }

  Future<void> _deleteUnused(BuildContext context) async {
    final names = [
      for (final clip in _library.unusedClips) clip.segments.join('.'),
    ];
    final more = names.length - _namesInQuestion;
    final confirmed = await ConfirmDialog.show(
      context,
      title: ClipsSection.deleteUnusedLabel,
      message:
          'No slot or state uses ${names.length == 1 ? 'this clip' : 'these '
                    '${names.length} clips'}: '
          '${names.take(_namesInQuestion).join(', ')}'
          '${more > 0 ? ' and $more more' : ''}. '
          'Live code can no longer play a clip that is deleted.',
      confirmLabel: 'delete',
    );
    if (confirmed) _library.deleteUnusedClips();
  }

  /// Deletes a clip or a group, after a warning when something still uses it.
  Future<void> _delete(BuildContext context, EntityAddress address) async {
    final impact = controller.impactOfDeleting(address);
    if (impact.hasReferrers) {
      final confirmed = await DeleteImpactDialog.show(
        context,
        title: 'delete ${address.name}',
        message:
            '${address.name} is still used by the items below. A slot that uses '
            'it stays, without a clip to play.',
        referrers: [for (final referrer in impact.referrers) '$referrer'],
      );
      if (!confirmed) return;
    }
    _library.delete(address);
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ClipDropTarget(
        library: _library,
        group: null,
        child: BrowserHeading(
          model: model,
          title: BrowserModel.clips,
          menu: {
            newGroupLabel: () => model.nameNew(
              _library.addClipGroup(),
              heading: BrowserModel.clips,
            ),
            deleteUnusedLabel: _library.unusedClips.isEmpty
                ? null
                : () => _deleteUnused(context),
          },
        ),
      ),
      if (model.isOpen(BrowserModel.clips)) ...[
        if (clips.isEmpty)
          const BrowserHint('no clips yet: press + in a slot to make one'),
        for (final (address, :isGroup) in clips)
          if (_isVisible(address))
            ClipDropTarget(
              key: ValueKey(address),
              library: _library,
              group: isGroup ? address : address.parent,
              child: _row(context, address, isGroup: isGroup),
            ),
      ],
    ],
  );

  Widget _row(
    BuildContext context,
    EntityAddress address, {
    required bool isGroup,
  }) {
    final uses = _library.slotCountOf(address);
    final isUnused = _library.unusedClips.contains(address);
    return BrowserRow(
      key: BrowserRow.keyFor(address),
      label: address.name,
      drag: ClipDrag(address),
      depth: address.segments.length,
      leading: isGroup
          ? Icon(
              model.isOpen(address) ? Icons.folder_open : Icons.folder,
              size: 12,
              color: PhiColors.fg2,
            )
          : const SizedBox(width: PhiSpacing.s1),
      tooltip: [
        '$address',
        if (isUnused)
          'no slot or state uses it'
        else if (!isGroup)
          'used in ${uses == 1 ? '1 slot' : '$uses slots'}',
      ].join('\n'),
      note: isGroup
          ? null
          : isUnused
          ? 'unused'
          : '×$uses',
      isDimmed: isUnused,
      onTap: isGroup ? () => model.toggle(address) : null,
      menu: {
        'rename': () => model.renaming = address,
        'delete': () => _delete(context, address),
      },
      renaming: model.renaming == address,
      onRename: (name) => _library.rename(address, name),
      onRenameDone: () => model.renaming = null,
    );
  }
}
