import 'package:cliply/logic/clip_query.dart';
import 'package:cliply/models/clip_type.dart';
import 'package:cliply/theme/app_theme.dart';
import 'package:flutter/material.dart';

/// Every filter is visible or one tap away: as many as fit are shown, and the
/// rest sit in a menu whose button shows the choice made there.
class FilterBar extends StatelessWidget {
  const FilterBar({super.key, required this.active, required this.onChanged});

  final ClipFilter active;
  final ValueChanged<ClipFilter> onChanged;

  /// Most useful first; the last ones move to the menu on narrow screens.
  static const List<ClipFilter> _order = [
    ClipFilter.all,
    ClipFilter.favorites,
    ClipFilter.templates,
    ClipFilter.links,
    ClipFilter.code,
    ClipFilter.text,
    ClipFilter.recent,
  ];
  static IconData _icon(ClipFilter filter) => switch (filter) {
    ClipFilter.all => Icons.inbox_outlined,
    ClipFilter.favorites => Icons.star_outline_rounded,
    ClipFilter.templates => ClipType.template.icon,
    ClipFilter.links => ClipType.link.icon,
    ClipFilter.code => ClipType.code.icon,
    ClipFilter.text => ClipType.text.icon,
    ClipFilter.recent => Icons.schedule_rounded,
  };

  static const double _gap = 2;
  static const double _arrow = 18;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => _build(
      context,
      constraints.maxWidth,
      // Tighter on the smallest phones, so that Templates still fits.
      padding: constraints.maxWidth < 320 ? 7 : 11,
    ),
  );

  Widget _build(
    BuildContext context,
    double maxWidth, {
    required double padding,
  }) {
    final style = Theme.of(context).textTheme.labelMedium!;
    final scheme = Theme.of(context).colorScheme;
    final scaler = MediaQuery.textScalerOf(context);
    double widthOf(String label) {
      final painter = TextPainter(
        text: TextSpan(text: label, style: style),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
      )..layout();
      final width = painter.width.ceilToDouble() + 2 * padding;
      painter.dispose();
      return width < 48 ? 48 : width; // Minimum touch target.
    }

    final widths = {for (final f in _order) f: widthOf(f.label)};
    var shown = _order;
    double total(Iterable<ClipFilter> filters) =>
        filters.fold(0, (sum, f) => sum + widths[f]! + _gap);
    if (total(shown) > maxWidth) {
      // Room for the widest thing the menu button may have to show.
      double menuWidth(int from) => _order
          .skip(from)
          .fold(widthOf('More'), (w, f) => widths[f]! > w ? widths[f]! : w);
      var count = _order.length - 1;
      while (count > 1 &&
          total(_order.take(count)) + menuWidth(count) + _arrow > maxWidth) {
        count--;
      }
      shown = _order.sublist(0, count);
    }
    final hidden = _order.sublist(shown.length);
    final inMenu = hidden.contains(active);
    return Row(
      children: [
        for (final filter in shown)
          Padding(
            padding: const EdgeInsets.only(right: _gap),
            child: _FilterLabel(
              label: filter.label,
              selected: filter == active,
              width: widths[filter]!,
              onTap: () => onChanged(filter),
            ),
          ),
        if (hidden.isNotEmpty)
          Flexible(
            child: PopupMenuButton<ClipFilter>(
              tooltip: 'More filters',
              position: PopupMenuPosition.under,
              borderRadius: BorderRadius.circular(Corner.control),
              constraints: const BoxConstraints(minWidth: 184),
              onSelected: onChanged,
              itemBuilder: (context) => [
                for (final filter in hidden)
                  PopupMenuItem(
                    value: filter,
                    child: Row(
                      children: [
                        Icon(
                          _icon(filter),
                          size: 20,
                          color: scheme.onSurfaceVariant,
                        ),
                        const SizedBox(width: Space.m),
                        Expanded(child: Text(filter.label)),
                        if (filter == active)
                          Icon(
                            Icons.check_rounded,
                            size: 20,
                            semanticLabel: 'Selected',
                            color: scheme.primary,
                          ),
                      ],
                    ),
                  ),
              ],
              child: _FilterLabel(
                label: inMenu ? active.label : 'More',
                selected: inMenu,
                trailing: Icons.expand_more_rounded,
                padding: padding,
              ),
            ),
          ),
      ],
    );
  }
}

class _FilterLabel extends StatelessWidget {
  const _FilterLabel({
    required this.label,
    required this.selected,
    this.width,
    this.trailing,
    this.padding = 0,
    this.onTap,
  });

  final String label;
  final bool selected;
  final double? width;
  final IconData? trailing;

  /// Before the label, when [width] is not given.
  final double padding;

  /// Null when a parent already handles taps.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final color = selected
        ? scheme.onPrimaryContainer
        : scheme.onSurfaceVariant;
    final body = SizedBox(
      width: width,
      child: Padding(
        // The visible shape is smaller than the touch target around it.
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          curve: Curves.easeOut,
          constraints: const BoxConstraints(minHeight: 34),
          padding: width == null
              ? EdgeInsets.only(left: padding, right: 4)
              : EdgeInsets.zero,
          decoration: BoxDecoration(
            color: selected
                ? scheme.primaryContainer
                : scheme.primaryContainer.withAlpha(0),
            borderRadius: BorderRadius.circular(Corner.small),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(color: color),
                ),
              ),
              if (trailing != null) Icon(trailing, size: 18, color: color),
            ],
          ),
        ),
      ),
    );
    final tap = onTap;
    return Semantics(
      selected: selected,
      button: tap != null,
      child: tap == null
          ? body
          : InkWell(
              onTap: tap,
              borderRadius: BorderRadius.circular(Corner.control),
              child: body,
            ),
    );
  }
}
