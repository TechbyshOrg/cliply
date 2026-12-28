import 'dart:convert';
import 'dart:io';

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

/// Holds the one unsaved draft in its own file, which the Android backup rules
/// (`res/xml/backup_rules.xml` and `data_extraction_rules.xml`) exclude. Keep
/// [fileName] in step with them.
class DraftStore {
  DraftStore(File? file) : _file = file;

  /// In memory only, for tests and for when storage is unavailable.
  DraftStore.memory() : _file = null;

  factory DraftStore.inDirectory(String directory) =>
      DraftStore(File('$directory/$fileName'));

  static const String fileName = 'draft.json';

  final File? _file;
  ClipDraft? _draft;
  bool _loaded = false;

  ClipDraft? get draft {
    if (_loaded) return _draft;
    _loaded = true;
    try {
      final file = _file;
      if (file != null && file.existsSync()) {
        _draft = ClipDraft.fromMap(jsonDecode(file.readAsStringSync()));
      }
    } catch (_) {
      // An unreadable draft must never stop the app from opening.
    }
    return _draft;
  }

  /// Returns whether the draft is safely stored. Written synchronously because
  /// Android may end the process right after the app leaves the screen.
  bool save(ClipDraft? draft) {
    _loaded = true;
    _draft = draft;
    final file = _file;
    if (file == null) return false;
    try {
      if (draft == null) {
        if (file.existsSync()) file.deleteSync();
      } else {
        // Replaced in one step, so a crash cannot leave half a draft.
        File('${file.path}.tmp')
          ..writeAsStringSync(jsonEncode(draft.toMap()), flush: true)
          ..renameSync(file.path);
      }
      return true;
    } catch (_) {
      return false; // Best effort: the content is still in the open editor.
    }
  }
}
