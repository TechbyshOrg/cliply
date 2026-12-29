import 'dart:async';
import 'dart:io';

import 'package:cliply/models/item.dart';
import 'package:flutter/foundation.dart';
import 'package:hive/hive.dart';

/// A deleted clip, with everything needed to put it back unchanged.
class DeletedClip {
  const DeletedClip(this.storageKey, this.item);
  final dynamic storageKey;
  final Item item;
}

/// The only place that reads or writes clips.
///
/// Every mutation is awaited and throws if the write fails. Listeners are only
/// notified after the data is on disk.
class ClipStore extends ChangeNotifier {
  ClipStore(this._box) : _highestId = _maxId(_box.values) {
    for (final key in _box.keys) {
      final item = _box.get(key);
      if (item != null) _keys[item] = key as Object;
    }
  }

  static const String boxName = 'itemsBox';

  final Box<Item> _box;

  /// Includes ids deleted this session, so undo never collides with a clip
  /// created in between.
  int _highestId;

  /// Hive clears `item.key` when a record is replaced, even if that write then
  /// fails and is rolled back, so keys are tracked separately.
  final Expando<Object> _keys = Expando();

  static int _maxId(Iterable<Item> items) =>
      items.fold(0, (max, item) => item.id > max ? item.id : max);

  /// Opens the clip database without Hive's default crash recovery, which would
  /// silently truncate a damaged file. See [recover].
  static Future<ClipStore> open({String? path}) =>
      _open(path: path, recover: false);

  /// Copies the damaged database aside, then opens whatever is still readable.
  /// Does not touch the original unless the copy succeeded.
  static Future<ClipStore> recover(String directory) async {
    final file = File('$directory/${boxName.toLowerCase()}.hive');
    if (await file.exists()) {
      final stamp = DateTime.now().millisecondsSinceEpoch;
      await file.copy('$directory/${boxName.toLowerCase()}-damaged-$stamp.bak');
    }
    return _open(path: directory, recover: true);
  }

  static Future<ClipStore> _open({String? path, required bool recover}) {
    if (!Hive.isAdapterRegistered(0)) Hive.registerAdapter(ItemAdapter());
    final result = Completer<ClipStore>();
    // Hive also reports a failed open through an internal future that nobody
    // listens to; the guarded zone keeps that from surfacing as a crash.
    runZonedGuarded(
      () async {
        try {
          final box = await Hive.openBox<Item>(
            boxName,
            path: path,
            crashRecovery: recover,
          );
          result.complete(ClipStore(box));
        } catch (error, stack) {
          result.completeError(error, stack);
        }
      },
      (error, stack) {
        if (!result.isCompleted) result.completeError(error, stack);
      },
    );
    return result.future;
  }

  Iterable<Item> get items => _box.values;
  int get length => _box.length;
  bool get isEmpty => _box.isEmpty;

  Item? byKey(Object? key) => _box.get(key);

  /// The permanent identity of a stored clip.
  Object? keyOf(Item item) => _keys[item];

  Future<Item> create({
    required String title,
    required String content,
    required String type,
    bool isPinned = false,
    bool isFavorite = false,
  }) async {
    final item = Item(
      id: _highestId + 1,
      title: title.trim(),
      content: content,
      type: type,
      isPinned: isPinned,
      isFavorite: isFavorite,
      updatedAt: DateTime.now(),
    );
    _keys[item] = await _box.add(item);
    _highestId = item.id;
    notifyListeners();
    return item;
  }

  /// Replaces the clip stored under [key]. The modified time only moves when
  /// the text or type changed, not for pinning or favouriting.
  Future<Item> update(
    dynamic key, {
    String? title,
    String? content,
    String? type,
    bool? isPinned,
    bool? isFavorite,
  }) async {
    final current = _box.get(key);
    if (current == null) throw StateError('Clip no longer exists');
    final edited =
        (title != null && title.trim() != current.title) ||
        (content != null && content != current.content) ||
        (type != null && type != current.itemType);
    final next = current.copyWith(
      title: title?.trim(),
      content: content,
      type: type,
      isPinned: isPinned,
      isFavorite: isFavorite,
      updatedAt: edited ? DateTime.now() : null,
    );
    await _box.put(key, next);
    _keys[next] = key as Object;
    notifyListeners();
    return next;
  }

  Future<DeletedClip> delete(dynamic key) async {
    final item = _box.get(key);
    if (item == null) throw StateError('Clip no longer exists');
    final deleted = DeletedClip(key, item.copyWith());
    await _box.delete(key);
    notifyListeners();
    return deleted;
  }

  /// Deletes a clip for good, if it still has exactly this [content]. Rewrites
  /// the file as well, because deleting alone leaves the text in it.
  Future<bool> purge(dynamic key, String content) async {
    if (_box.get(key)?.content != content) return false;
    await _box.delete(key);
    notifyListeners();
    try {
      await _box.compact();
    } catch (_) {
      // The clip is gone from the app; Hive compacts again later by itself.
    }
    return true;
  }

  /// Restores a deleted clip exactly, once. Repeated calls are ignored.
  Future<void> restore(DeletedClip deleted) async {
    final occupant = _box.get(deleted.storageKey);
    final item = deleted.item.copyWith();
    if (occupant != null) {
      if (occupant.id == item.id) return;
      _keys[item] = await _box.add(item);
    } else {
      await _box.put(deleted.storageKey, item);
      _keys[item] = deleted.storageKey as Object;
    }
    notifyListeners();
  }

  /// Finds a clip with exactly the same content. No normalisation: in code,
  /// whitespace and case are significant.
  Item? findDuplicate(String content, {dynamic excludeKey}) {
    for (final item in _box.values) {
      if (keyOf(item) != excludeKey && item.content == content) return item;
    }
    return null;
  }

  /// Adds [incoming] in one all-or-nothing write. Existing clips are never
  /// changed; an incoming clip whose id is taken gets a new one.
  Future<void> addAll(List<Item> incoming) async {
    if (incoming.isEmpty) return;
    // 0 marks an entry whose original id was unusable.
    final used = {0, for (final item in _box.values) item.id};
    var highest = [
      _highestId,
      _maxId(incoming),
    ].reduce((a, b) => a > b ? a : b);
    final prepared = [
      for (final item in incoming)
        used.add(item.id) ? item.copyWith() : item.copyWith(id: ++highest),
    ];
    final keys = await _box.addAll(prepared);
    for (final (i, key) in keys.indexed) {
      _keys[prepared[i]] = key;
    }
    _highestId = highest;
    notifyListeners();
  }
}
