import 'package:flutter/widgets.dart';

import '../../../design/tokens/phi_spacing.dart';
import '../../../domain/project/entity_address.dart';
import '../../../domain/tracks/devices/device_catalog.dart';
import '../../../domain/tracks/devices/device_section.dart';
import '../../../engine/state/tracks/tracks_controller.dart';
import '../devices/device_tools.dart';
import '../press_focus.dart';
import 'browser_hint.dart';
import 'browser_model.dart';
import 'browser_search_field.dart';
import 'clips_section.dart';
import 'devices_section.dart';
import 'patches_section.dart';
import 'presets_section.dart';

/// The browser of the Tracks surface (issue #692, design `docs/design/tracks.md`
/// §7): the clips, devices, presets and patches to drag to the tracks, and one
/// field that searches them all.
class TracksBrowser extends StatefulWidget {
  const TracksBrowser({
    required this.controller,
    required this.model,
    required this.tools,
    super.key,
  });

  final TracksController controller;
  final BrowserModel model;
  final DeviceTools tools;

  static const String nothingFound = 'nothing found';

  @override
  State<TracksBrowser> createState() => _TracksBrowserState();
}

class _TracksBrowserState extends State<TracksBrowser> {
  final FocusNode _focus = FocusNode(debugLabel: 'tracks browser');

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  /// Takes the focus from the slots: `Delete` must not empty one after a click here.
  void _onPointerDown(PointerDownEvent event) {
    if (!_focus.hasFocus) _focus.requestAfterPress();
  }

  /// The clips that match, and the groups around them.
  List<(EntityAddress, {bool isGroup})> _clips() {
    final clips = widget.controller.library.clips;
    if (!widget.model.isSearching) return clips;
    final shown = <EntityAddress>{};
    for (final (address, isGroup: _) in clips) {
      if (!widget.model.matches(address.segments.join('.'))) continue;
      for (EntityAddress? at = address; at != null; at = at.parent) {
        shown.add(at);
      }
    }
    return [
      for (final clip in clips)
        if (shown.contains(clip.$1)) clip,
    ];
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: _onPointerDown,
    child: Focus(
      focusNode: _focus,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          BrowserSearchField(controller: widget.model.search),
          const SizedBox(height: PhiSpacing.s1),
          Expanded(
            child: SingleChildScrollView(
              child: ListenableBuilder(
                listenable: Listenable.merge([
                  widget.controller,
                  widget.model,
                  widget.tools.customTransforms,
                ]),
                builder: (context, _) => _sections(),
              ),
            ),
          ),
        ],
      ),
    ),
  );

  Widget _sections() {
    final controller = widget.controller;
    final model = widget.model;
    final clips = _clips();
    final devices = {
      for (final section in DeviceSection.values)
        section: [
          for (final choice in DeviceCatalog.forSection(
            section,
            customTransforms: widget.tools.customTransforms,
          ))
            if (model.matches(choice.label)) choice,
        ],
    };
    final presets = [
      for (final preset in controller.library.presets)
        if (model.matches(preset.$1.segments.join('.'))) preset,
    ];
    final patches = [
      for (final patch in controller.patches)
        if (model.matches(patch.segments.join('.'))) patch,
    ];
    final sections = [
      if (!model.isSearching || clips.isNotEmpty)
        ClipsSection(controller: controller, model: model, clips: clips),
      if (devices.values.any((choices) => choices.isNotEmpty))
        DevicesSection(model: model, devices: devices),
      if (!model.isSearching || presets.isNotEmpty)
        PresetsSection(
          library: controller.library,
          model: model,
          presets: presets,
        ),
      if (!model.isSearching || patches.isNotEmpty)
        PatchesSection(
          controller: controller,
          model: model,
          patches: patches,
          openPatch: widget.tools.openPatch,
        ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: sections.isEmpty
          ? const [BrowserHint(TracksBrowser.nothingFound)]
          : sections,
    );
  }
}
