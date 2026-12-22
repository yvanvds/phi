import 'package:flutter/widgets.dart';

import '../../../design/tokens/phi_spacing.dart';
import '../../../design/tokens/phi_type.dart';

/// What the browser says where there is nothing to list.
class BrowserHint extends StatelessWidget {
  const BrowserHint(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(
      horizontal: PhiSpacing.s3,
      vertical: PhiSpacing.s1,
    ),
    child: Text(text, style: PhiType.caption()),
  );
}
