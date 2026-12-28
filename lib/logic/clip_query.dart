import 'package:cliply/logic/clip_text.dart';
import 'package:cliply/models/clip_type.dart';
import 'package:cliply/models/item.dart';

enum ClipFilter {
  all('All'),
  favorites('Favorites'),
  text('Text'),
  links('Links'),
  code('Code'),
  templates('Templates'),
  recent('Recent');

  const ClipFilter(this.label);
  final String label;

  bool matches(Item item, DateTime now) => switch (this) {
    ClipFilter.all => true,
    ClipFilter.favorites => item.favorite,
    ClipFilter.text => ClipType.fromKey(item.type) == ClipType.text,
    ClipFilter.links => ClipType.fromKey(item.type) == ClipType.link,
    ClipFilter.code => ClipType.fromKey(item.type) == ClipType.code,
    ClipFilter.templates => ClipType.fromKey(item.type) == ClipType.template,
    ClipFilter.recent =>
      item.updatedAt != null &&
          now.difference(item.updatedAt!) <= const Duration(hours: 48),
  };
}

/// Names are persisted in preferences; do not rename.
enum SortOption {
  lastUpdated('Last updated'),
  titleAsc('Name (A–Z)'),
  charCountDesc('Longest first');

  const SortOption(this.label);
  final String label;
}

class ClipView {
  const ClipView(this.pinned, this.others);
  final List<Item> pinned;
  final List<Item> others;
  bool get isEmpty => pinned.isEmpty && others.isEmpty;
}

// Stored items are immutable in practice (edits replace the instance), so the
// lower-cased text can be cached per instance and is collected along with it.
final Expando<String> _searchText = Expando();
final Expando<String> _sortLabel = Expando();

String _searchable(Item item) =>
    _searchText[item] ??= '${item.title}\n${item.content}'.toLowerCase();

String _sortable(Item item) =>
    _sortLabel[item] ??= displayLabel(item).toLowerCase();

ClipView queryClips(
  Iterable<Item> items, {
  required ClipFilter filter,
  required SortOption sort,
  required String search,
  required DateTime now,
}) {
  final query = search.trim().toLowerCase();
  final visible = [
    for (final item in items)
      if (filter.matches(item, now) &&
          (query.isEmpty || _searchable(item).contains(query)))
        item,
  ];

  int newestFirst(Item a, Item b) {
    final (x, y) = (a.updatedAt, b.updatedAt);
    if (x != null && y != null) {
      final order = y.compareTo(x);
      if (order != 0) return order;
    } else if (x != null || y != null) {
      return x != null ? -1 : 1; // Clips without a date go last.
    }
    return b.id.compareTo(a.id);
  }

  visible.sort((a, b) {
    final order = switch (sort) {
      SortOption.lastUpdated => 0,
      SortOption.titleAsc => _sortable(a).compareTo(_sortable(b)),
      SortOption.charCountDesc => b.content.length.compareTo(a.content.length),
    };
    return order != 0 ? order : newestFirst(a, b);
  });

  return ClipView(
    [
      for (final item in visible)
        if (item.pinned) item,
    ],
    [
      for (final item in visible)
        if (!item.pinned) item,
    ],
  );
}
