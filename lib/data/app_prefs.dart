import 'dart:async';

import 'package:cliply/logic/clip_query.dart';
import 'package:flutter/material.dart';
import 'package:hive/hive.dart';

/// Unsaved editor content, kept so it survives the system closing the app.
class ClipDraft {
  const ClipDraft({
    required this.title,
    required this.content,
    required this.type,
    required this.isPinned,
    required this.isFavorite,
    this.clipKey,
  });

  final String title;
  final String content;
  final String type;
  final bool isPinned;
  final bool isFavorite;

  /// Storage key of the clip being edited, or null for a new clip.
  final int? clipKey;

  Map<String, Object?> toMap() => {
    'title': title,
    'content': content,
    'type': type,
    'pinned': isPinned,
    'favorite': isFavorite,
    'key': clipKey,
  };

  static ClipDraft? fromMap(Object? value) {
    if (value is! Map) return null;
    final content = value['content'];
    if (content is! String) return null;
    final (title, type, key) = (value['title'], value['type'], value['key']);
    return ClipDraft(
      title: title is String ? title : '',
      content: content,
      type: type is String ? type : 'note',
      isPinned: value['pinned'] == true,
      isFavorite: value['favorite'] == true,
      clipKey: key is int ? key : null,
    );
  }
}

/// Display preferences and the unsaved draft. Losing these is an annoyance, not
/// data loss, so failures fall back to defaults instead of blocking the app.
class AppPrefs extends ChangeNotifier {
  AppPrefs(this._box);

  static const String boxName = 'settingsBox';

  final Box<dynamic>? _box;
  final Map<String, Object?> _session = {};

  static Future<AppPrefs> open({String? path}) async {
    try {
      return AppPrefs(await Hive.openBox<dynamic>(boxName, path: path));
    } catch (_) {
      return AppPrefs(null);
    }
  }

  Object? _read(String key) =>
      _session.containsKey(key) ? _session[key] : _box?.get(key);

  Future<bool> _write(String key, Object? value) async {
    _session[key] = value;
    notifyListeners();
    try {
      await _box?.put(key, value);
      return _box != null;
    } catch (_) {
      return false; // Still applies for this session.
    }
  }

  T _enum<T extends Enum>(String key, List<T> values, T fallback) {
    final name = _read(key);
    for (final value in values) {
      if (value.name == name) return value;
    }
    return fallback;
  }

  ThemeMode get themeMode => _enum('theme', ThemeMode.values, ThemeMode.system);
  Future<bool> setThemeMode(ThemeMode mode) => _write('theme', mode.name);

  SortOption get sort =>
      _enum('sort', SortOption.values, SortOption.lastUpdated);
  Future<bool> setSort(SortOption sort) => _write('sort', sort.name);

  bool get isGrid => _read('grid') == true;
  Future<bool> setGrid(bool grid) => _write('grid', grid);

  ClipDraft? get draft => ClipDraft.fromMap(_box?.get('draft'));

  Future<void> saveDraft(ClipDraft? draft) async {
    final box = _box;
    if (box == null) return;
    try {
      if (draft != null) {
        await box.put('draft', draft.toMap());
      } else if (box.containsKey('draft')) {
        await box.delete('draft');
      }
    } catch (_) {
      // Best effort: the content is still in the open editor.
    }
  }
}
