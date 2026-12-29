import 'dart:async';

import 'package:cliply/data/draft_store.dart';
import 'package:cliply/logic/clip_query.dart';
import 'package:flutter/material.dart';
import 'package:hive/hive.dart';

/// Display preferences and the unsaved draft. Losing these is an annoyance, not
/// data loss, so failures fall back to defaults instead of blocking the app.
class AppPrefs extends ChangeNotifier {
  AppPrefs(this._box, {DraftStore? drafts})
    : _drafts = drafts ?? DraftStore.memory();

  static const String boxName = 'settingsBox';

  final Box<dynamic>? _box;
  final DraftStore _drafts;
  final Map<String, Object?> _session = {};

  static Future<AppPrefs> open(String directory) async {
    final drafts = DraftStore.inDirectory(directory);
    try {
      final box = await Hive.openBox<dynamic>(boxName, path: directory);
      await _moveDraftOut(box, drafts);
      return AppPrefs(box, drafts: drafts);
    } catch (_) {
      return AppPrefs(null, drafts: drafts);
    }
  }

  /// Early 1.3.0 previews kept the draft among the preferences, which Android
  /// backs up. It is only removed from there once it is stored in its new place.
  static Future<void> _moveDraftOut(Box<dynamic> box, DraftStore drafts) async {
    if (!box.containsKey('draft')) return;
    final old = ClipDraft.fromMap(box.get('draft'));
    if (old != null && drafts.draft == null && !drafts.save(old)) return;
    try {
      await box.delete('draft');
      await box.compact(); // Deleting alone leaves the text in the file.
    } catch (_) {
      // Tried again at the next launch.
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

  /// The lock button on the home screen. Settings always has a way in.
  bool get showVault => _read('showVault') != false;
  Future<bool> setShowVault(bool show) => _write('showVault', show);

  ClipDraft? get draft => _drafts.draft;
  void saveDraft(ClipDraft? draft) => _drafts.save(draft);
}
