import '../bridge/fx_chain.dart';
import '../bridge/fx_gateway.dart';
import '../bridge/materialised_fx.dart';

/// The insert effects placed on one bus. Re-places them in the engine only when
/// the bus, the order or one of the handles changed, so an unrelated edit never
/// touches a sounding chain.
///
/// Borrows the handles: their owner disposes them, after taking them off here.
class InsertChain {
  InsertChain(this._gateway);

  final FxGateway _gateway;
  FxChain? _chain;
  List<MaterialisedFx> _placed = const [];

  /// Puts [handles] on the bus [busChannelId] in order. An empty list takes the
  /// chain off. Pass [rebuilt] when a handle in it got a new engine effect, so
  /// the links are made again.
  void place(
    int busChannelId,
    List<MaterialisedFx> handles, {
    bool rebuilt = false,
  }) {
    if (handles.isEmpty) {
      remove();
      return;
    }
    var chain = _chain;
    if (chain == null || chain.busChannelId != busChannelId) {
      chain?.dispose();
      chain = _chain = _gateway.createChain(busChannelId: busChannelId);
    } else if (!rebuilt && _isPlaced(handles)) {
      return;
    }
    chain.setInserts(handles);
    _placed = List.unmodifiable(handles);
  }

  /// Takes the chain off its bus and frees it. [place] starts a new one.
  void remove() {
    _chain?.setInserts(const []);
    _chain?.dispose();
    _chain = null;
    _placed = const [];
  }

  bool _isPlaced(List<MaterialisedFx> handles) {
    if (handles.length != _placed.length) return false;
    for (var i = 0; i < handles.length; i++) {
      if (!identical(handles[i], _placed[i])) return false;
    }
    return true;
  }
}
