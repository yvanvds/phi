import 'package:flutter/foundation.dart';

import '../../../domain/midi/custom_transform_registry.dart';
import '../../../domain/midi/graph/graph_eval_context.dart';
import '../../../domain/project/entity_address.dart';
import '../../../domain/runtime/runtime_variable_registry.dart';
import '../../../domain/synth/fm_bank_reader.dart';
import '../../../engine/state/state_machine_controller.dart';
import '../../racks/rack_asset_source.dart';

/// What the devices in a device line need from outside the track. Everything may
/// be missing; the matching controls are then disabled or left out.
class DeviceTools {
  const DeviceTools({
    this.assetSource,
    this.bankReader,
    this.customTransforms,
    this.stateMachine,
    this.runtimeVariables,
    this.openPatch,
  });

  /// Imports FM banks, SFZ instruments and samples into the project.
  final RackAssetSource? assetSource;

  /// Lists the patches in an FM bank.
  final FmBankReader? bankReader;

  /// The live-coded MIDI transforms.
  final CustomTransformRegistry? customTransforms;

  /// The states a rack chain can wait for.
  final StateMachineController? stateMachine;

  /// The variables a rack chain can wait for.
  final RuntimeVariableRegistry? runtimeVariables;

  /// Opens a patch in the Patcher.
  final ValueChanged<EntityAddress>? openPatch;

  /// Notifies when a device may look different without its track changing.
  Listenable get changes =>
      Listenable.merge([customTransforms, stateMachine, runtimeVariables]);

  /// What rack chain conditions are checked against now.
  GraphEvalContext get context => GraphEvalContext(
    activeState: stateMachine?.activeStateAddress,
    variables: runtimeVariables?.snapshot() ?? const {},
  );
}
