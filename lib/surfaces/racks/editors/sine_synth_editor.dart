import 'package:material_ui/material_ui.dart';

import '../../../domain/synth/sine_synth.dart';
import 'editor_number_row.dart';
import 'editor_section.dart';

/// The editor panel for a [SineSynth] definition (design
/// `docs/design/racks-and-voices.md` §4 — "sine — voice count only; the
/// zero-config starter").
///
/// The sine recipe carries nothing but its polyphony, so the panel is a single
/// voice-count field. Every edit is reported through [onChanged].
class SineSynthEditor extends StatelessWidget {
  const SineSynthEditor({
    required this.definition,
    required this.onChanged,
    super.key,
  });

  final SineSynth definition;

  /// Receives the edited definition: once per discrete edit, and once per slider
  /// drag.
  final ValueChanged<SineSynth> onChanged;

  @override
  Widget build(BuildContext context) {
    return ListView(
      children: [
        EditorSection(
          title: 'voices',
          children: [
            EditorNumberRow(
              label: 'voice count',
              value: definition.voiceCount,
              min: 1,
              max: 64,
              onCommit: (v) => onChanged(definition.copyWith(voiceCount: v)),
            ),
          ],
        ),
      ],
    );
  }
}
