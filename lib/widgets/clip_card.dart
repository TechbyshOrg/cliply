import 'dart:math' as math;

import 'package:cliply/logic/clip_text.dart';
import 'package:cliply/models/clip_type.dart';
import 'package:cliply/models/item.dart';
import 'package:cliply/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

enum ClipAction { copy, use, openLink, edit, share, pin, favorite, delete }

typedef ClipActionHandler = void Function(Object? clipKey, ClipAction action);

/// One clip in the list or grid.
///
/// Always give this a `ValueKey` of the clip's storage key. [openCard] holds the
/// key of the one card whose swipe actions are open, so the owner can close it
/// whenever the visible collection changes.
class ClipCard extends StatelessWidget {
  const ClipCard({
    super.key,
    required this.item,
    required this.clipKey,
    required this.onAction,
    required this.openCard,
    this.isGrid = false,
    this.showLength = false,
  });

  final Item item;
  final Object? clipKey;
  final ClipActionHandler onAction;
  final ValueNotifier<Object?> openCard;
  final bool isGrid;
  final bool showLength;

  @override
  Widget build(BuildContext context) {
    final body = _CardBody(
      item: item,
      isGrid: isGrid,
      showLength: showLength,
      onAction: (action) {
        openCard.value = null;
        onAction(clipKey, action);
      },
      onTap: () {
        if (openCard.value != null) {
          openCard.value = null;
        } else {
          onAction(clipKey, ClipAction.edit);
        }
      },
    );
    if (isGrid) return body;
    return _SwipeActions(
      item: item,
      clipKey: clipKey,
      openCard: openCard,
      onAction: (action) => onAction(clipKey, action),
      child: body,
    );
  }
}

class _CardBody extends StatelessWidget {
  const _CardBody({
    required this.item,
    required this.isGrid,
    required this.showLength,
    required this.onAction,
    required this.onTap,
  });

  final Item item;
  final bool isGrid;
  final bool showLength;
  final ValueChanged<ClipAction> onAction;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final type = ClipType.fromKey(item.type);
    final preview = previewText(item);
    final isCode = type == ClipType.code;
    final titled = item.title.trim().isNotEmpty;

    final previewWidget = Text(
      isCode ? preview.replaceAll('\t', '    ') : preview,
      softWrap: !isCode,
      maxLines: isGrid ? 4 : 3,
      overflow: isCode ? TextOverflow.clip : TextOverflow.ellipsis,
      style: isCode
          ? AppTheme.mono.copyWith(
              fontSize: 13,
              height: 1.45,
              color: scheme.onSurfaceVariant,
            )
          : theme.textTheme.bodyMedium?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
    );

    final label = Text(
      displayLabel(item),
      maxLines: titled || isGrid ? 1 : 2,
      overflow: TextOverflow.ellipsis,
      style: theme.textTheme.titleMedium,
    );

    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      color: scheme.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Icon(
                    type.icon,
                    size: 18,
                    semanticLabel: type.label,
                    color: AppTheme.typeColor(context, type),
                  ),
                  if (isGrid)
                    const Spacer()
                  else ...[
                    const SizedBox(width: 8),
                    Expanded(child: label),
                  ],
                  if (item.pinned)
                    Padding(
                      padding: const EdgeInsets.only(left: 6),
                      child: Icon(
                        Icons.push_pin_rounded,
                        size: 16,
                        semanticLabel: 'Pinned',
                        color: scheme.primary,
                      ),
                    ),
                  if (item.favorite)
                    Padding(
                      padding: const EdgeInsets.only(left: 6),
                      child: Icon(
                        Icons.star_rounded,
                        size: 18,
                        semanticLabel: 'Favorite',
                        color: AppTheme.favoriteColor(context),
                      ),
                    ),
                  _CardMenu(item: item, type: type, onAction: onAction),
                ],
              ),
              if (isGrid)
                Padding(
                  padding: const EdgeInsets.only(right: 12, bottom: 4),
                  child: label,
                ),
              if (isGrid)
                Expanded(
                  child: ClipRect(
                    child: Padding(
                      padding: const EdgeInsets.only(right: 12),
                      child: Align(
                        alignment: Alignment.topLeft,
                        child: previewWidget,
                      ),
                    ),
                  ),
                )
              else if (preview.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: previewWidget,
                ),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _metadata(context),
                      maxLines: isGrid ? 2 : 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                  if (type == ClipType.link && !isGrid)
                    IconButton(
                      tooltip: 'Open link',
                      onPressed: () => onAction(ClipAction.openLink),
                      icon: const Icon(Icons.open_in_new_rounded, size: 20),
                      color: scheme.onSurfaceVariant,
                    ),
                  _PrimaryAction(
                    type: type,
                    compact: isGrid,
                    onAction: onAction,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _metadata(BuildContext context) {
    final date = item.updatedAt;
    final parts = [
      if (date != null)
        dateLabel(
          date,
          now: DateTime.now(),
          time: isGrid ? null : TimeOfDay.fromDateTime(date).format(context),
        ),
      if (showLength) '${item.content.length} characters',
    ];
    return parts.join(' · ');
  }
}

/// Copy for ordinary clips; "Use" for templates, which need values first.
class _PrimaryAction extends StatelessWidget {
  const _PrimaryAction({
    required this.type,
    required this.compact,
    required this.onAction,
  });

  final ClipType type;
  final bool compact;
  final ValueChanged<ClipAction> onAction;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isTemplate = type == ClipType.template;
    final action = isTemplate ? ClipAction.use : ClipAction.copy;
    final icon = Icon(
      isTemplate ? Icons.edit_note_rounded : Icons.copy_rounded,
      size: isTemplate ? 22 : 18,
    );
    final style = FilledButton.styleFrom(
      backgroundColor: scheme.primaryContainer,
      foregroundColor: scheme.onPrimaryContainer,
      minimumSize: const Size(48, 40),
      padding: const EdgeInsets.symmetric(horizontal: 14),
      tapTargetSize: MaterialTapTargetSize.padded,
    );
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: compact
          ? IconButton(
              tooltip: isTemplate ? 'Use template' : 'Copy',
              onPressed: () => onAction(action),
              icon: icon,
              style: IconButton.styleFrom(
                backgroundColor: scheme.primaryContainer,
                foregroundColor: scheme.onPrimaryContainer,
              ),
            )
          : FilledButton.icon(
              onPressed: () => onAction(action),
              style: style,
              icon: icon,
              label: Text(isTemplate ? 'Use' : 'Copy'),
            ),
    );
  }
}

class _CardMenu extends StatelessWidget {
  const _CardMenu({
    required this.item,
    required this.type,
    required this.onAction,
  });

  final Item item;
  final ClipType type;
  final ValueChanged<ClipAction> onAction;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    PopupMenuItem<ClipAction> entry(
      ClipAction action,
      IconData icon,
      String label, {
      Color? color,
    }) => PopupMenuItem(
      value: action,
      child: Row(
        children: [
          Icon(icon, size: 20, color: color ?? scheme.onSurfaceVariant),
          const SizedBox(width: 12),
          Flexible(
            child: Text(label, style: TextStyle(color: color)),
          ),
        ],
      ),
    );

    return PopupMenuButton<ClipAction>(
      tooltip: 'More actions',
      icon: Icon(Icons.more_vert_rounded, color: scheme.onSurfaceVariant),
      iconSize: 20,
      onSelected: onAction,
      itemBuilder: (context) => [
        if (type == ClipType.template) ...[
          entry(ClipAction.use, Icons.edit_note_rounded, 'Use template'),
          entry(ClipAction.copy, Icons.copy_rounded, 'Copy original'),
        ],
        if (type == ClipType.link)
          entry(ClipAction.openLink, Icons.open_in_new_rounded, 'Open link'),
        entry(ClipAction.edit, Icons.edit_outlined, 'Edit'),
        entry(ClipAction.share, Icons.share_outlined, 'Share'),
        entry(
          ClipAction.pin,
          item.pinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
          item.pinned ? 'Unpin' : 'Pin',
        ),
        entry(
          ClipAction.favorite,
          item.favorite ? Icons.star_rounded : Icons.star_outline_rounded,
          item.favorite ? 'Remove from favorites' : 'Add to favorites',
        ),
        entry(
          ClipAction.delete,
          Icons.delete_outline_rounded,
          'Delete',
          color: scheme.error,
        ),
      ],
    );
  }
}

class _SwipeActions extends StatefulWidget {
  const _SwipeActions({
    required this.item,
    required this.clipKey,
    required this.openCard,
    required this.onAction,
    required this.child,
  });

  final Item item;
  final Object? clipKey;
  final ValueNotifier<Object?> openCard;
  final ValueChanged<ClipAction> onAction;
  final Widget child;

  @override
  State<_SwipeActions> createState() => _SwipeActionsState();
}

class _SwipeActionsState extends State<_SwipeActions>
    with SingleTickerProviderStateMixin {
  static const double _buttonWidth = 64;
  static const double _extent = _buttonWidth * 4;

  late final AnimationController _slide = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 200),
  );

  Object? get _key => widget.clipKey;

  @override
  void initState() {
    super.initState();
    widget.openCard.addListener(_syncWithOpenCard);
  }

  @override
  void didUpdateWidget(_SwipeActions oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Defensive: if this state is ever reused for another clip, start closed.
    if (oldWidget.clipKey != widget.clipKey) _slide.value = 0;
  }

  @override
  void dispose() {
    widget.openCard.removeListener(_syncWithOpenCard);
    _slide.dispose();
    super.dispose();
  }

  void _syncWithOpenCard() {
    if (widget.openCard.value != _key && _slide.value > 0) _slide.reverse();
  }

  void _onDragEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    final open = velocity < -300 || (velocity <= 300 && _slide.value > 0.5);
    if (open) {
      _slide.forward();
      if (widget.openCard.value != _key) HapticFeedback.lightImpact();
      widget.openCard.value = _key;
    } else {
      _slide.reverse();
      if (widget.openCard.value == _key) widget.openCard.value = null;
    }
  }

  void _run(ClipAction action) {
    widget.openCard.value = null;
    widget.onAction(action);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final item = widget.item;
    return GestureDetector(
      onHorizontalDragStart: (_) {
        if (widget.openCard.value != _key) widget.openCard.value = null;
      },
      onHorizontalDragUpdate: (details) =>
          _slide.value -= (details.primaryDelta ?? 0) / _extent,
      onHorizontalDragEnd: _onDragEnd,
      onHorizontalDragCancel: () {
        if (widget.openCard.value != _key) _slide.reverse();
      },
      child: AnimatedBuilder(
        animation: _slide,
        child: widget.child,
        builder: (context, child) => Stack(
          children: [
            // Only built while visible; the overflow menu offers the same
            // actions to screen readers and keyboards.
            if (_slide.value > 0)
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      _button(
                        item.pinned
                            ? Icons.push_pin_rounded
                            : Icons.push_pin_outlined,
                        item.pinned ? 'Unpin' : 'Pin',
                        ClipAction.pin,
                      ),
                      _button(Icons.edit_outlined, 'Edit', ClipAction.edit),
                      _button(Icons.share_outlined, 'Share', ClipAction.share),
                      _button(
                        Icons.delete_outline_rounded,
                        'Delete',
                        ClipAction.delete,
                        color: scheme.error,
                      ),
                    ],
                  ),
                ),
              ),
            Transform.translate(
              offset: Offset(-_extent * math.min(_slide.value, 1), 0),
              child: child,
            ),
          ],
        ),
      ),
    );
  }

  Widget _button(
    IconData icon,
    String label,
    ClipAction action, {
    Color? color,
  }) {
    final tint = color ?? Theme.of(context).colorScheme.onSurface;
    return SizedBox(
      width: _buttonWidth,
      height: double.infinity,
      child: InkWell(
        onTap: () => _run(action),
        borderRadius: BorderRadius.circular(16),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 22, color: tint),
            const SizedBox(height: 4),
            Text(
              label,
              textScaler: MediaQuery.textScalerOf(
                context,
              ).clamp(maxScaleFactor: 1.3),
              style: TextStyle(fontSize: 12, color: tint),
            ),
          ],
        ),
      ),
    );
  }
}
