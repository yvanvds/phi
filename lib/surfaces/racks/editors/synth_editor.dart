import 'package:flutter/widgets.dart';

import '../../../domain/synth/fm_bank_reader.dart';
import '../../../domain/synth/fm_synth.dart';
import '../../../domain/synth/sampler_synth.dart';
import '../../../domain/synth/sine_synth.dart';
import '../../../domain/synth/synth_definition.dart';
import '../../../domain/synth/va_synth.dart';
import '../rack_asset_source.dart';
import 'fm_synth_editor.dart';
import 'sampler_synth_editor.dart';
import 'sine_synth_editor.dart';
import 'va_synth_editor.dart';

/// The editor of any synth [definition]: the panel of its kind.
class SynthEditor extends StatelessWidget {
  const SynthEditor({
    required this.definition,
    required this.onChanged,
    this.assetSource,
    this.bankReader,
    super.key,
  });

  final SynthDefinition definition;

  /// Receives the edited definition, once per edit or slider drag.
  final ValueChanged<SynthDefinition> onChanged;

  /// Imports banks and samples. `null` disables those buttons.
  final RackAssetSource? assetSource;

  /// Lists the patches in an FM bank.
  final FmBankReader? bankReader;

  @override
  Widget build(BuildContext context) => switch (definition) {
    final SineSynth sine => SineSynthEditor(
      definition: sine,
      onChanged: onChanged,
    ),
    final VaSynth va => VaSynthEditor(definition: va, onChanged: onChanged),
    final FmSynth fm => FmSynthEditor(
      definition: fm,
      onChanged: onChanged,
      assetSource: assetSource,
      bankReader: bankReader,
    ),
    final SamplerSynth sampler => SamplerSynthEditor(
      definition: sampler,
      onChanged: onChanged,
      assetSource: assetSource,
    ),
    _ => throw ArgumentError.value(definition, 'definition', 'has no editor'),
  };
}
