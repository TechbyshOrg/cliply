import 'package:hive/hive.dart';

part 'item.g.dart';

@HiveType(typeId: 0)
class Item extends HiveObject {
  @HiveField(0)
  int id;

  @HiveField(1)
  String title;

  @HiveField(2)
  String content;

  @HiveField(3)
  bool? isPinned;

  @HiveField(4)
  bool? isFavorite;

  /// Null for clips written before this field existed. Those must stay null:
  /// defaulting to "now" makes them look freshly edited on every launch.
  @HiveField(5)
  DateTime? updatedAt;

  @HiveField(6)
  String? type;

  Item({
    required this.id,
    required this.title,
    required this.content,
    this.isPinned = false,
    this.isFavorite = false,
    this.updatedAt,
    this.type = 'note',
  });

  bool get pinned => isPinned ?? false;
  bool get favorite => isFavorite ?? false;
  String get itemType => type ?? 'note';

  /// A detached copy. [Item]s in the store are never mutated in place, so a
  /// failed write can never leave the UI showing data that was not saved.
  Item copyWith({
    int? id,
    String? title,
    String? content,
    bool? isPinned,
    bool? isFavorite,
    DateTime? updatedAt,
    String? type,
  }) => Item(
    id: id ?? this.id,
    title: title ?? this.title,
    content: content ?? this.content,
    isPinned: isPinned ?? this.isPinned,
    isFavorite: isFavorite ?? this.isFavorite,
    updatedAt: updatedAt ?? this.updatedAt,
    type: type ?? this.type,
  );
}
