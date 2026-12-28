import 'package:cliply/logic/clip_query.dart';
import 'package:flutter/material.dart';

/// Horizontally scrolling filters. The trailing edge fades while more filters
/// are off screen, and the selected one is always scrolled into view.
class FilterChipsBar extends StatefulWidget {
  const FilterChipsBar({
    super.key,
    required this.active,
    required this.onChanged,
  });

  final ClipFilter active;
  final ValueChanged<ClipFilter> onChanged;

  @override
  State<FilterChipsBar> createState() => _FilterChipsBarState();
}

class _FilterChipsBarState extends State<FilterChipsBar> {
  final Map<ClipFilter, GlobalKey> _keys = {
    for (final filter in ClipFilter.values) filter: GlobalKey(),
  };
  bool _moreBefore = false;
  bool _moreAfter = true;

  @override
  void didUpdateWidget(FilterChipsBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active == widget.active) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = _keys[widget.active]?.currentContext;
      if (target == null || !target.mounted) return;
      // Leave it alone when it is already clear of the faded edges.
      final chip = target.findRenderObject()! as RenderBox;
      final bar = context.findRenderObject()! as RenderBox;
      final left = chip.localToGlobal(Offset.zero, ancestor: bar).dx;
      if (left >= 16 && left + chip.size.width <= bar.size.width * 0.88) return;
      Scrollable.ensureVisible(
        target,
        alignment: 0.5,
        duration: const Duration(milliseconds: 200),
      );
    });
  }

  bool _onMetrics(ScrollMetrics metrics) {
    final before = metrics.extentBefore > 4;
    final after = metrics.extentAfter > 4;
    if (before != _moreBefore || after != _moreAfter) {
      setState(() {
        _moreBefore = before;
        _moreAfter = after;
      });
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (n) => _onMetrics(n.metrics),
      child: NotificationListener<ScrollUpdateNotification>(
        onNotification: (n) => _onMetrics(n.metrics),
        child: ShaderMask(
          blendMode: BlendMode.dstIn,
          shaderCallback: (rect) => LinearGradient(
            colors: [
              _moreBefore ? Colors.transparent : Colors.black,
              Colors.black,
              Colors.black,
              _moreAfter ? Colors.transparent : Colors.black,
            ],
            stops: const [0, 0.06, 0.88, 1],
          ).createShader(rect),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                for (final filter in ClipFilter.values)
                  Padding(
                    key: _keys[filter],
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(filter.label),
                      selected: filter == widget.active,
                      onSelected: (_) => widget.onChanged(filter),
                      labelStyle: TextStyle(
                        fontWeight: FontWeight.w500,
                        color: filter == widget.active
                            ? scheme.onPrimary
                            : scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
