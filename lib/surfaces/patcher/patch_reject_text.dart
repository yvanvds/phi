import '../../engine/bridge/patch_connect_result.dart';

/// The banner text for a cable drop that did not work out, naming the reason
/// in [result] (issue #666).
String patchRejectText(PatchConnectResult result) =>
    'cable rejected · ${_reason(result)}';

String _reason(PatchConnectResult result) => switch (result) {
  PatchConnectResult.duplicate => 'already connected',
  PatchConnectResult.incompatible => 'incompatible',
  PatchConnectResult.linkTarget => '~tapin goes only into ~tapout, left inlet',
  PatchConnectResult.linkOccupied => '~tapout already has a ~tapin',
  PatchConnectResult.signalLoop => 'signal loop',
  PatchConnectResult.polyBoundary => 'crosses a ~poly boundary',
  PatchConnectResult.pfftBoundary => 'crosses a ~pfft boundary',
  PatchConnectResult.invalidPin => 'nothing behind that pin',
  PatchConnectResult.ok ||
  PatchConnectResult.failed => 'refused by the audio engine',
};
