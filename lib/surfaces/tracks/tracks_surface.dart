import 'package:material_ui/material_ui.dart';

import '../../design/tokens/phi_colors.dart';
import '../../domain/midi/custom_transform_registry.dart';
import '../../domain/project/entity_address.dart';
import '../../domain/session/session_state.dart';
import '../../domain/synth/fm_bank_reader.dart';
import '../../engine/engine.dart';
import '../../engine/state/tracks/tracks_controller.dart';
import '../midi/file_selector_midi_file_io.dart';
import '../midi/midi_file_io.dart';
import '../racks/rack_asset_source.dart';
import '../surface.dart';
import 'clip/clip_files.dart';
import 'devices/device_tools.dart';
import 'tracks_layout.dart';

/// The Tracks surface (design `docs/design/tracks.md` §7): one column per track
/// with its mixer strip, groups as frames around their tracks, and the returns
/// and master at the right. Below them is the clip in the selected slot, or the
/// device line of the selected track.
///
/// [controller] is `null` only without a project, in tests of the bare shell.
class TracksSurface extends Surface {
  const TracksSurface({
    required this.engine,
    required this.session,
    required this.controller,
    this.assetSource,
    this.bankReader,
    this.customTransforms,
    this.onOpenPatch,
    this.midiFileIo,
    this.onNotice,
    super.key,
  });

  final PhiEngine engine;
  final SessionState session;
  final TracksController? controller;

  /// Imports the banks and samples of instruments into the project. `null`
  /// disables those buttons.
  final RackAssetSource? assetSource;

  /// Lists the patches in an FM bank.
  final FmBankReader? bankReader;

  /// The live-coded MIDI effects to offer.
  final CustomTransformRegistry? customTransforms;

  /// Shows a patch in the Patcher. `null` disables that button.
  final ValueChanged<EntityAddress>? onOpenPatch;

  /// Picks the MIDI files to import and export. `null` uses the system dialogs.
  final MidiFileIo? midiFileIo;

  /// Tells the user something that went wrong.
  final ValueChanged<String>? onNotice;

  @override
  Widget build(BuildContext context) {
    final controller = this.controller;
    return ColoredBox(
      color: PhiColors.bg0,
      child: controller == null
          ? const Center(
              child: Text(
                'no project loaded',
                style: TextStyle(color: PhiColors.fg3),
              ),
            )
          : TracksLayout(
              engine: engine,
              session: session,
              controller: controller,
              files: ClipFiles(
                controller: controller,
                io: midiFileIo ?? const FileSelectorMidiFileIo(),
                onNotice: onNotice,
              ),
              tools: DeviceTools(
                assetSource: assetSource,
                bankReader: bankReader,
                customTransforms: customTransforms,
                stateMachine: engine.stateMachineOrNull,
                runtimeVariables: engine.runtimeVariablesOrNull,
                openPatch: onOpenPatch,
              ),
            ),
    );
  }
}
