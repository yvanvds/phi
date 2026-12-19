import 'package:flutter/painting.dart';

import '../../design/tokens/phi_colors.dart';
import '../../design/widgets/patcher/patch_cable_stroke.dart';
import '../../engine/bridge/patch_object_descriptor.dart';

/// Colour an outlet's data type paints its cable with, under the pointer and
/// once dropped alike (design `docs/design/patcher.md` §6). Signal (`buffer`)
/// wears the cool audio accent that DSP object names also use; control types
/// get distinct, legible hues. A delay-line link carries no data, so it stays
/// neutral.
Color patchOutletColor(PatchOutletType type) {
  switch (type) {
    case PatchOutletType.buffer:
      return PhiColors.cool;
    case PatchOutletType.float:
      return PhiColors.voice4;
    case PatchOutletType.integer:
      return PhiColors.voice3;
    case PatchOutletType.bang:
      return PhiColors.voice1;
    case PatchOutletType.list:
      return PhiColors.voice5;
    case PatchOutletType.link:
      return PatchCableStroke.linkColor;
    case PatchOutletType.any:
      return PhiColors.fg1;
    case PatchOutletType.invalid:
      return PhiColors.fg3;
  }
}
