import 'package:flutter/widgets.dart';

import '../../../design/widgets/select/phi_select.dart';
import '../../../design/widgets/select/phi_select_option.dart';
import '../../../domain/midi/graph/always_condition.dart';
import '../../../domain/midi/graph/edge_condition.dart';
import '../../../domain/midi/graph/runtime_variable_condition.dart';
import '../../../domain/midi/graph/state_match_condition.dart';
import '../../../domain/runtime/runtime_variable.dart';
import '../../../domain/state_machine/state_node_data.dart';
import 'device_tools.dart';

/// Chooses when a chain of a MIDI rack plays: always, while a state is live, or
/// while a runtime variable has a value.
class ChainConditionPicker extends StatelessWidget {
  const ChainConditionPicker({
    required this.condition,
    required this.tools,
    required this.onChanged,
    super.key,
  });

  final EdgeCondition condition;
  final DeviceTools tools;
  final ValueChanged<EdgeCondition> onChanged;

  @override
  Widget build(BuildContext context) => PhiSelect<EdgeCondition>.flat(
    dense: true,
    value: condition,
    // A state or variable that is gone.
    placeholder: condition.label,
    options: [
      for (final option in <EdgeCondition>[
        const AlwaysCondition(),
        for (final state
            in tools.stateMachine?.states ?? const <StateNodeData>[])
          StateMatchCondition(state.address),
        for (final variable
            in tools.runtimeVariables?.variables ?? const <RuntimeVariable>[])
          for (final value in variable.values)
            RuntimeVariableCondition(name: variable.name, expected: value),
      ])
        PhiSelectOption(value: option, label: option.label),
    ],
    onChanged: onChanged,
  );
}
