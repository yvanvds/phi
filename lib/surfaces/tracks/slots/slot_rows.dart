import 'package:flutter/widgets.dart';

import 'slot_grid_scope.dart';

/// One column of the slot grid: [rowCount] rows of the same height, which scroll
/// together with the other columns.
class SlotRows extends StatefulWidget {
  const SlotRows({
    required this.rowCount,
    required this.rowBuilder,
    this.scrollbar = false,
    super.key,
  });

  final int rowCount;
  final Widget Function(BuildContext context, int row) rowBuilder;
  final bool scrollbar;

  static const double rowHeight = 22;

  @override
  State<SlotRows> createState() => _SlotRowsState();
}

class _SlotRowsState extends State<SlotRows> {
  late final _linked = SlotGridScope.of(context).scroll;
  late final ScrollController _scroll = _linked.add();

  @override
  void dispose() {
    _linked.remove(_scroll);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ScrollConfiguration(
    behavior: ScrollConfiguration.of(context)
        .copyWith(scrollbars: widget.scrollbar),
    child: SingleChildScrollView(
      controller: _scroll,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var row = 0; row < widget.rowCount; row++)
            SizedBox(
              height: SlotRows.rowHeight,
              child: widget.rowBuilder(context, row),
            ),
        ],
      ),
    ),
  );
}
