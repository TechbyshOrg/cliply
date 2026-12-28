import 'dart:convert';
import 'dart:typed_data';

import 'package:cliply/models/clip_type.dart';
import 'package:cliply/models/item.dart';

class BackupException implements Exception {
  const BackupException(this.message);

  /// Safe to show to the user.
  final String message;

  @override
  String toString() => message;
}

/// What an import would do, computed before anything is written.
class ImportPlan {
  const ImportPlan({
    required this.newClips,
    required this.duplicates,
    required this.unreadable,
  });

  final List<Item> newClips;
  final int duplicates;
  final int unreadable;

  int get total => newClips.length + duplicates + unreadable;
}

abstract final class ClipBackup {
  static const String format = 'cliply-backup';
  static const int version = 1;

  static Uint8List encode(
    Iterable<Item> items, {
    required DateTime now,
    String? appVersion,
  }) {
    final json = const JsonEncoder.withIndent('  ').convert({
      'format': format,
      'version': version,
      'exportedAt': now.toUtc().toIso8601String(),
      'appVersion': ?appVersion,
      'clips': [
        for (final item in items)
          {
            'id': item.id,
            'type': item.itemType,
            'title': item.title,
            'content': item.content,
            'pinned': item.pinned,
            'favorite': item.favorite,
            'updatedAt': item.updatedAt?.toUtc().toIso8601String(),
          },
      ],
    });
    return utf8.encode(json);
  }

  static String fileName(DateTime now) {
    String two(int n) => n.toString().padLeft(2, '0');
    return 'cliply-backup-${now.year}-${two(now.month)}-${two(now.day)}.json';
  }

  /// Validates a backup and compares it with [existing]. Throws
  /// [BackupException] if the file as a whole cannot be trusted; individual bad
  /// entries are counted so the user can decide before importing.
  static ImportPlan plan(List<int> bytes, Iterable<Item> existing) {
    final Object? root;
    try {
      var text = utf8.decode(bytes);
      if (text.startsWith('\uFEFF')) text = text.substring(1);
      root = jsonDecode(text);
    } on FormatException {
      throw const BackupException(
        'This file is damaged or isn’t a Cliply backup.',
      );
    }
    if (root is! Map<String, dynamic> || root['format'] != format) {
      throw const BackupException('This file isn’t a Cliply backup.');
    }
    final fileVersion = root['version'];
    if (fileVersion is! int || fileVersion < 1) {
      throw const BackupException('This backup has an unknown format.');
    }
    if (fileVersion > version) {
      throw const BackupException(
        'This backup was made by a newer version of Cliply. '
        'Update the app, then try again.',
      );
    }
    final entries = root['clips'];
    if (entries is! List) {
      throw const BackupException('This backup is incomplete.');
    }

    // Compared by count, so clips deliberately saved twice survive a restore
    // while importing the same file again adds nothing.
    final available = <(String, String, String), int>{};
    for (final item in existing) {
      final key = _identity(item);
      available[key] = (available[key] ?? 0) + 1;
    }

    final fresh = <Item>[];
    var duplicates = 0;
    var unreadable = 0;
    for (final entry in entries) {
      final item = _decode(entry);
      if (item == null) {
        unreadable++;
        continue;
      }
      final key = _identity(item);
      final count = available[key] ?? 0;
      if (count > 0) {
        available[key] = count - 1;
        duplicates++;
      } else {
        fresh.add(item);
      }
    }
    return ImportPlan(
      newClips: fresh,
      duplicates: duplicates,
      unreadable: unreadable,
    );
  }

  static (String, String, String) _identity(Item item) =>
      (item.itemType, item.title, item.content);

  static Item? _decode(Object? entry) {
    if (entry is! Map<String, dynamic>) return null;
    final id = entry['id'];
    final title = entry['title'] ?? '';
    final content = entry['content'];
    final type = entry['type'] ?? ClipType.text.key;
    final pinned = entry['pinned'] ?? false;
    final favorite = entry['favorite'] ?? false;
    final date = entry['updatedAt'];
    if (content is! String || content.trim().isEmpty) return null;
    if (title is! String || type is! String) return null;
    if (pinned is! bool || favorite is! bool) return null;
    if (date != null && date is! String) return null;
    final updatedAt = date == null ? null : DateTime.tryParse(date as String);
    if (date != null && updatedAt == null) return null;
    return Item(
      // Hive stores integers as doubles, so ids must stay exactly representable.
      id: id is int && id > 0 && id < 0x1FFFFFFFFFFFFF ? id : 0,
      title: title,
      content: content,
      type: ClipType.fromKey(type).key,
      isPinned: pinned,
      isFavorite: favorite,
      updatedAt: updatedAt?.toLocal(),
    );
  }
}
