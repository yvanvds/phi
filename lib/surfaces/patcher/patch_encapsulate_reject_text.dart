import '../../engine/state/patch_encapsulate_result.dart';

/// The banner text for a selection that cannot be encapsulated, naming the
/// reason in [result] — or null when there is nothing to say: it can, or
/// nothing is selected.
String? patchEncapsulateRejectText(PatchEncapsulateResult result) =>
    switch (result) {
      PatchEncapsulateResult.boundaryObject =>
        'inlets and outlets cannot be encapsulated',
      PatchEncapsulateResult.cutsLink =>
        'a ~tapin and its ~tapout have to stay together',
      PatchEncapsulateResult.ok || PatchEncapsulateResult.noSelection => null,
    };
