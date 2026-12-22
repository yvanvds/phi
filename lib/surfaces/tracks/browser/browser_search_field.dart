import 'package:material_ui/material_ui.dart';

import '../../../design/tokens/phi_colors.dart';
import '../../../design/tokens/phi_spacing.dart';
import '../../../design/tokens/phi_type.dart';
import '../../../design/widgets/button/phi_mini_button.dart';

/// The field that searches the whole browser, with a `×` to empty it.
class BrowserSearchField extends StatelessWidget {
  const BrowserSearchField({required this.controller, super.key});

  final TextEditingController controller;

  static const Key fieldKey = Key('BrowserSearchField.field');
  static const Key clearKey = Key('BrowserSearchField.clear');

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 24,
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: TextField(
            key: fieldKey,
            controller: controller,
            style: PhiType.monoS().copyWith(color: PhiColors.fg0),
            cursorColor: PhiColors.voice1,
            textAlignVertical: TextAlignVertical.center,
            decoration: InputDecoration(
              isDense: true,
              visualDensity: VisualDensity.standard,
              filled: true,
              fillColor: PhiColors.bg2,
              hintText: 'search…',
              hintStyle: PhiType.monoS().copyWith(color: PhiColors.fg3),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: PhiSpacing.s1,
                vertical: PhiSpacing.s1 + 1,
              ),
              border: InputBorder.none,
            ),
          ),
        ),
        ValueListenableBuilder(
          valueListenable: controller,
          builder: (context, value, _) => value.text.isEmpty
              ? const SizedBox.shrink()
              : Center(
                  child: PhiMiniButton(
                    key: clearKey,
                    label: '×',
                    tooltip: 'Clear the search',
                    onPressed: controller.clear,
                  ),
                ),
        ),
      ],
    ),
  );
}
