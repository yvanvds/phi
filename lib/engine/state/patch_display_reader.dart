import '../../domain/patcher/display/patch_display_state.dart';
import '../bridge/patcher_gateway.dart';

/// One of [PatcherGateway]'s typed display reads (`readMeter`, `readScope`,
/// ...), as a display node's descriptor names it (issue #571): the state of
/// [handleId]'s object, or null for an unknown handle or another type.
typedef PatchDisplayReader = PatchDisplayState? Function(
  PatcherGateway gateway,
  int instanceId,
  int handleId,
);
