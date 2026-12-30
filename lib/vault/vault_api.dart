import 'dart:convert';

import 'package:flutter/services.dart';

/// Item types and fields, named as in `VaultRecords.kt`.
enum VaultType { login, wifi, text }

enum VaultField {
  title,
  username,
  password,
  website,
  note,
  network,
  security,
  text,
}

typedef VaultFields = Map<VaultField, String>;

/// One row of the list. Has no secret values, only which of them exist.
class VaultEntry {
  VaultEntry._(Map<Object?, Object?> map)
    : id = map['id']! as String,
      type = VaultType.values.byName(map['type']! as String),
      title = map['title']! as String,
      detail = map['detail']! as String,
      website = map['website']! as String,
      present = {
        for (final name in map['present']! as List<Object?>)
          VaultField.values.byName(name! as String),
      };

  final String id;
  final VaultType type;
  final String title;

  /// The username or network name.
  final String detail;
  final String website;
  final Set<VaultField> present;

  /// What search looks at. A search word never contains the line break, so it
  /// can't match across two fields. In memory only, like the entry itself.
  late final String searchText = '$title\n$detail\n$website'.toLowerCase();

  /// What the list's copy button copies: the main secret, or failing that the
  /// username.
  VaultField? get mainField => switch (type) {
    VaultType.text => VaultField.text,
    _ when present.contains(VaultField.password) => VaultField.password,
    _ when present.contains(VaultField.username) => VaultField.username,
    _ => null,
  };
}

class VaultStatus {
  const VaultStatus({
    required this.exists,
    this.unlocked = false,
    this.wait = Duration.zero,
    this.biometrics = false,
    this.biometricsReset = false,
    this.passwordDue = false,
    this.biometricKind,
    this.pendingBackup = false,
  });

  final bool exists;
  final bool unlocked;
  final Duration wait;

  /// Turned on for this vault. Only usable if [biometricKind] is also set.
  final bool biometrics;
  final bool biometricsReset;
  final bool passwordDue;

  /// "fingerprint" or "biometrics"; null if this phone has nothing suitable.
  final String? biometricKind;
  final bool pendingBackup;

  bool get canUseBiometrics =>
      biometrics && biometricKind != null && !passwordDue;
}

class VaultSettings {
  const VaultSettings({
    this.autoLock = 60,
    this.clear = 30,
    this.lockAfterCopy = false,
    this.hideDetails = false,
    this.tapToReveal = false,
    this.lastBackup,
  });

  final int autoLock;

  /// Seconds, or 0 for never.
  final int clear;
  final bool lockAfterCopy;
  final bool hideDetails;
  final bool tapToReveal;
  final DateTime? lastBackup;

  VaultSettings copyWith({
    int? autoLock,
    int? clear,
    bool? lockAfterCopy,
    bool? hideDetails,
    bool? tapToReveal,
  }) => VaultSettings(
    autoLock: autoLock ?? this.autoLock,
    clear: clear ?? this.clear,
    lockAfterCopy: lockAfterCopy ?? this.lockAfterCopy,
    hideDetails: hideDetails ?? this.hideDetails,
    tapToReveal: tapToReveal ?? this.tapToReveal,
    lastBackup: lastBackup,
  );
}

class VaultDraft {
  const VaultDraft({this.id, required this.type, required this.fields});
  final String? id;
  final VaultType type;
  final VaultFields fields;
}

class PasswordVerdict {
  const PasswordVerdict(this.length, this.problem, this.score);
  final int length;

  /// "short", "long", "common", "pattern", or null if acceptable.
  final String? problem;
  final int score;
}

class RestorePlan {
  const RestorePlan({
    required this.created,
    required this.total,
    required this.added,
    required this.identical,
    required this.conflicts,
  });
  final DateTime created;
  final int total;
  final int added;
  final int identical;
  final int conflicts;
}

enum ClearOutcome {
  cleared,

  /// The copy was no longer there. Whatever is there now was left alone.
  replaced,

  /// Android didn't let Cliply look, before or after clearing.
  unknown,

  /// Cliply asked for it, but the copy is still there.
  failed,

  /// No copy was waiting to be cleared.
  none,
}

class ClipCountdown {
  const ClipCountdown(this.left, this.total);
  final Duration left;
  final Duration total;
}

/// [code] matches `VaultError` in the native code, in lower case.
class VaultFailure implements Exception {
  const VaultFailure(this.code, {this.reason, this.wait = Duration.zero});
  final String code;

  /// Why biometrics didn't work.
  final String? reason;
  final Duration wait;

  /// Safe to show. Says what to do next and never includes content.
  String get message => switch (code) {
    'auth' => 'That password didn’t open the vault.',
    'wait' => 'Several wrong attempts. Wait a moment, then try again.',
    'damaged' =>
      'Some of the vault can’t be read. Nothing was changed or deleted.',
    'newer' => 'This vault was made by a newer version of Cliply.',
    'memory' =>
      'Your phone is short of memory. Close other apps, then try again.',
    'weak_password' => 'Choose a longer or less common password.',
    'too_large' => 'That’s too long, or the vault is full.',
    'missing' => 'That item is no longer in the vault.',
    'locked' => 'The vault is locked.',
    'clipboard' => 'Couldn’t copy. Try again.',
    'picker' => 'This device has no file picker that Cliply can use.',
    'not_a_backup' => 'That file isn’t a Cliply vault backup.',
    'backup_damaged' =>
      'This backup file is damaged or incomplete. Try another copy.',
    'backup_newer' =>
      'This backup was made by a newer version of Cliply. Update the app first.',
    'backup_auth' =>
      'That password didn’t open the backup. Check it and try again.',
    'biometrics' => 'That didn’t work. Use your master password.',
    _ => 'Something went wrong with storage. Nothing was lost; try again.',
  };
}

/// The vault's own channel. Text travels as bytes, which the native side can
/// erase after use.
class VaultApi {
  static const MethodChannel channel = MethodChannel('cliply/vault');

  Future<T?> _call<T>(String method, [Map<String, Object?>? arguments]) async {
    try {
      return await channel.invokeMethod<T>(method, arguments);
    } on PlatformException catch (e) {
      final wait = e.details;
      throw VaultFailure(
        e.code,
        reason: e.message,
        wait: Duration(milliseconds: wait is int ? wait : 0),
      );
    } on MissingPluginException {
      throw const VaultFailure('storage');
    }
  }

  static Uint8List _bytes(String text) => utf8.encode(text);
  static String _text(Object? bytes) =>
      utf8.decode(bytes! as List<int>, allowMalformed: true);

  static Map<String, Uint8List> _encode(VaultFields fields) => {
    for (final MapEntry(:key, :value) in fields.entries)
      if (value.isNotEmpty) key.name: _bytes(value),
  };

  static VaultFields _decode(Object? map) => {
    for (final MapEntry(:key, :value) in (map! as Map).entries)
      VaultField.values.byName(key as String): _text(value),
  };

  Future<void> enter() => _call('enter');
  Future<void> leave() => _call('leave');
  Future<void> uncover(int cover) => _call('uncover', {'cover': cover});
  Future<void> lock() => _call('lock');
  Future<void> touch() => _call('touch');

  Future<VaultStatus> status() async {
    final map = (await _call<Map<Object?, Object?>>('status'))!;
    return VaultStatus(
      exists: map['exists']! as bool,
      unlocked: map['unlocked']! as bool,
      wait: Duration(milliseconds: map['waitMs']! as int),
      biometrics: map['biometrics']! as bool,
      biometricsReset: map['biometricsReset']! as bool,
      passwordDue: map['passwordDue']! as bool,
      biometricKind: map['biometricKind'] as String?,
      pendingBackup: map['pendingBackup']! as bool,
    );
  }

  Future<PasswordVerdict> checkPassword(String password) async {
    final map = (await _call<Map<Object?, Object?>>('checkPassword', {
      'password': _bytes(password),
    }))!;
    return PasswordVerdict(
      map['length']! as int,
      map['problem'] as String?,
      map['score']! as int,
    );
  }

  Future<void> create(String password) =>
      _call('create', {'password': _bytes(password)});
  Future<void> unlock(String password) =>
      _call('unlock', {'password': _bytes(password)});
  Future<void> unlockWithBiometrics() => _call('unlockWithBiometrics');
  Future<void> cancelBiometrics() => _call('cancelBiometrics');
  Future<void> enableBiometrics(String password) =>
      _call('enableBiometrics', {'password': _bytes(password)});
  Future<void> disableBiometrics() => _call('disableBiometrics');
  Future<void> changePassword(String current, String next) => _call(
    'changePassword',
    {'password': _bytes(current), 'new': _bytes(next)},
  );

  /// `rebuilt` means that the list was unreadable and made again from the items.
  Future<(List<VaultEntry>, int damaged, bool rebuilt)> entries() async {
    final map = (await _call<Map<Object?, Object?>>('entries'))!;
    return (
      [
        for (final item in map['items']! as List<Object?>)
          VaultEntry._(item! as Map<Object?, Object?>),
      ],
      map['damaged']! as int,
      map['rebuilt'] == true,
    );
  }

  /// Checks a few more items. Null while some are left, then how many are damaged.
  Future<int?> check() => _call<int>('check');
  Future<void> deleteDamaged() => _call('deleteDamaged');

  /// The values that may be shown at once.
  Future<VaultFields> view(String id) async =>
      _decode(await _call<Object>('view', {'id': id}));

  Future<String> reveal(String id, VaultField field) async => _text(
    await _call<Object>('reveal', {'id': id, 'field': field.name}) ?? const [],
  );

  Future<VaultFields> edit(String id) async =>
      _decode(await _call<Object>('edit', {'id': id}));

  Future<String> save(String? id, VaultType type, VaultFields fields) async =>
      (await _call<String>('save', {
        'id': id,
        'type': type.name,
        'fields': _encode(fields),
      }))!;

  Future<void> delete(String id) => _call('delete', {'id': id});

  /// Returns only once the vault holds a copy that has been read back.
  Future<void> import(String title, String text) => _call('import', {
    'fields': _encode({VaultField.title: title, VaultField.text: text}),
  });

  Future<void> saveDraft(VaultDraft draft) => _call('saveDraft', {
    'id': draft.id,
    'type': draft.type.name,
    'fields': _encode(draft.fields),
  });
  Future<void> dropDraft() => _call('dropDraft');

  Future<VaultDraft?> draft() async {
    final map = await _call<Map<Object?, Object?>>('draft');
    if (map == null) return null;
    return VaultDraft(
      id: map['id'] as String?,
      type: VaultType.values.byName(map['type']! as String),
      fields: _decode(map['fields']),
    );
  }

  /// Copies without the value ever reaching Flutter. Returns whether the vault
  /// locked itself afterwards.
  Future<bool> copy(String id, VaultField field, {bool lock = false}) async =>
      await _call<bool>('copy', {
        'id': id,
        'field': field.name,
        'lock': lock,
      }) ??
      false;

  Future<ClipCountdown?> clip() async =>
      decodeClip(await _call<Object>('clip'));

  static ClipCountdown? decodeClip(Object? value) {
    if (value is! Map) return null;
    return ClipCountdown(
      Duration(milliseconds: value['left'] as int),
      Duration(milliseconds: value['total'] as int),
    );
  }

  Future<ClearOutcome> clearClip() async =>
      ClearOutcome.values.byName((await _call<String>('clearClip'))!);

  Future<String> generate({
    required int length,
    required bool upper,
    required bool lower,
    required bool digits,
    required bool symbols,
    required bool avoidAmbiguous,
  }) async => _text(
    await _call<Object>('generate', {
      'length': length,
      'upper': upper,
      'lower': lower,
      'digits': digits,
      'symbols': symbols,
      'avoidAmbiguous': avoidAmbiguous,
    }),
  );

  Future<VaultSettings> settings() async {
    final map = (await _call<Map<Object?, Object?>>('settings'))!;
    final backup = map['lastBackup'] as int?;
    return VaultSettings(
      autoLock: map['autoLock']! as int,
      clear: map['clear']! as int,
      lockAfterCopy: map['lockAfterCopy']! as bool,
      hideDetails: map['hideDetails']! as bool,
      tapToReveal: map['tapToReveal']! as bool,
      lastBackup: backup == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(backup),
    );
  }

  Future<void> changeSettings(VaultSettings settings, {String? password}) =>
      _call('changeSettings', {
        'autoLock': settings.autoLock,
        'clear': settings.clear,
        'lockAfterCopy': settings.lockAfterCopy,
        'hideDetails': settings.hideDetails,
        'tapToReveal': settings.tapToReveal,
        if (password != null) 'password': _bytes(password),
      });

  /// True once the file was saved, read back and found identical; false if the
  /// person cancelled.
  Future<bool> backup({
    required String password,
    required String backupPassword,
    required String name,
  }) async =>
      await _call<bool>('backup', {
        'password': _bytes(password),
        'backupPassword': _bytes(backupPassword),
        'name': name,
      }) ??
      false;

  /// The chosen file's name, or null if cancelled.
  Future<String?> pickBackup() async {
    final map = await _call<Map<Object?, Object?>>('pickBackup');
    return map == null ? null : map['name'] as String? ?? 'Vault backup';
  }

  Future<RestorePlan> openBackup(String password) async {
    final map = (await _call<Map<Object?, Object?>>('openBackup', {
      'password': _bytes(password),
    }))!;
    return RestorePlan(
      created: DateTime.fromMillisecondsSinceEpoch(map['created']! as int),
      total: map['total']! as int,
      added: map['added']! as int,
      identical: map['identical']! as int,
      conflicts: map['conflicts']! as int,
    );
  }

  Future<int> mergeBackup() async => (await _call<int>('mergeBackup'))!;
  Future<int> replaceWithBackup(
    String password, {
    required bool replaceExisting,
  }) async => (await _call<int>('replaceWithBackup', {
    'password': _bytes(password),
    'replaceExisting': replaceExisting,
  }))!;
  Future<void> dropBackup() => _call('dropBackup');
  Future<void> destroy() => _call('destroy');
}
