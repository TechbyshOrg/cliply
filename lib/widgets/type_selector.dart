import 'package:cliply/models/clip_type.dart';
import 'package:cliply/theme/app_theme.dart';
import 'package:flutter/material.dart';

/// All clip types side by side, or two by two when large text needs the room.
class TypeSelector extends StatelessWidget {
  const TypeSelector({
    super.key,
    required this.selected,
    required this.onChanged,
  });

  final ClipType selected;
  final ValueChanged<ClipType> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final style = Theme.of(context).textTheme.labelMedium!;
    final painter = TextPainter(
      text: TextSpan(text: ClipType.template.label, style: style), // Widest.
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final label = painter.width.ceilToDouble() + 10;
    painter.dispose();

    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(Corner.control),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          const types = ClipType.values;
          final perRow = constraints.maxWidth / types.length >= label ? 4 : 2;
          final width = constraints.maxWidth / perRow;
          return Column(
            children: [
              for (var row = 0; row < types.length; row += perRow)
                Row(
                  children: [
                    for (final type in types.sublist(row, row + perRow))
                      Expanded(
                        child: _segment(
                          context,
                          type,
                          style,
                          showIcon: width >= label + 20,
                        ),
                      ),
                  ],
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _segment(
    BuildContext context,
    ClipType type,
    TextStyle style, {
    required bool showIcon,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    final active = type == selected;
    final fill = dark ? const Color(0xFF3B3B45) : Colors.white;
    return Semantics(
      button: true,
      selected: active,
      inMutuallyExclusiveGroup: true,
      child: InkWell(
        onTap: () => onChanged(type),
        borderRadius: BorderRadius.circular(Corner.control),
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            curve: Curves.easeOut,
            constraints: const BoxConstraints(minHeight: 40),
            decoration: BoxDecoration(
              color: active ? fill : fill.withAlpha(0),
              borderRadius: BorderRadius.circular(Corner.small + 1),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (showIcon) ...[
                  Icon(
                    type.icon,
                    size: 16,
                    color: active
                        ? AppTheme.typeColor(context, type)
                        : scheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 4),
                ],
                Flexible(
                  child: Text(
                    type.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: style.copyWith(
                      color: active
                          ? scheme.onSurface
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
