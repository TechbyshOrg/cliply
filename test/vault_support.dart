import 'dart:async';
import 'dart:convert';

import 'package:cliply/vault/vault_api.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Stands in for the native vault: same channel, same rules about locking, no
/// encryption. The real one has its own tests in `android/app/src/test`.
class FakeVault {
  FakeVault(this.tester) {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      VaultApi.channel,
      _handle,
    );
  }

  static const master = 'copper lantern tidal fox';
  static const backupPassword = 'marble canyon violin oak';

  final WidgetTester tester;
  final List<MethodCall> calls = [];

  String? password;
  bool unlocked = false;
  bool protected = false;
  String? problem;
  final Map<String, (VaultType, Map<String, String>)> items = {};
  final Map<String, Object?> settings = {
    'autoLock': 60,
    'clear': 30,
    'lockAfterCopy': false,
    'hideDetails': false,
    'tapToReveal': false,
    'lastBackup': null,
  };
  Map<String, Object?>? draft;
  String? copied;
  int waitMs = 0;
  int damaged = 0;
  bool rebuilt = false;
  int _ids = 0;

  String? biometricKind;
  bool biometrics = false;
  bool biometricsReset = false;
  bool passwordDue = false;

  /// Null means that Android's prompt succeeds.
  String? biometricFailure;

  /// What the file picker returns. Null means cancelled.
  Map<String, Object?>? backupPlan;
  bool _pending = false;
  bool saveCancelled = false;

  /// Makes a password change wait, as real encryption does.
  Completer<void>? changing;
  bool dropDraftFails = false;
  bool saveDraftFails = false;
  String clearOutcome = 'cleared';
  int _checks = 0;

  Iterable<MethodCall> named(String method) =>
      calls.where((call) => call.method == method);

  String add(VaultType type, Map<String, String> fields) {
    final id = 'id${_ids++}';
    items[id] = (type, fields);
    return id;
  }

  void setUp({bool open = false}) {
    password = master;
    unlocked = open;
  }

  void addExamples() {
    add(VaultType.login, {
      'title': 'Harbor Mail',
      'username': 'sam.rivera@example.com',
      'password': 'Teal-Kite-Orbit-52',
      'website': 'mail.example.com',
      'note': 'Recovery word: heron',
    });
    add(VaultType.wifi, {
      'title': 'Studio Wi-Fi',
      'network': 'Northwind-Guest',
      'password': 'paper-lantern-9',
      'security': 'WPA2 or WPA3',
    });
    add(VaultType.text, {'title': 'Locker 214', 'text': '31-7-22'});
  }

  /// Like Android, doesn't wait for Flutter to finish handling the event.
  Future<void> send(String method, [Object? arguments]) async {
    unawaited(
      tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        VaultApi.channel.name,
        const StandardMethodCodec().encodeMethodCall(
          MethodCall(method, arguments),
        ),
        (_) {},
      ),
    );
  }

  /// What the native side does when Cliply is left.
  Future<void> leaveApp({int cover = 1}) async {
    unlocked = false;
    await send('locked', {'reason': 'left', 'cover': cover});
    await tester.pumpAndSettle();
  }

  Never _fail(String code, {String? reason, int wait = 0}) =>
      throw PlatformException(code: code, message: reason, details: wait);

  void _check(Object? bytes, {String? against}) {
    if (utf8.decode(bytes! as List<int>) != (against ?? password)) {
      _fail(against == null ? 'auth' : 'backup_auth');
    }
  }

  Map<String, String> _fields(Object? map) => {
    for (final MapEntry(:key, :value) in (map! as Map).entries)
      key as String: utf8.decode(value as List<int>),
  };

  static Map<String, Uint8List> _bytes(Map<String, String> fields) =>
      fields.map((key, value) => MapEntry(key, utf8.encode(value)));

  Future<Object?> _handle(MethodCall call) async {
    calls.add(call);
    final args = (call.arguments as Map<Object?, Object?>?) ?? const {};
    switch (call.method) {
      case 'enter':
        protected = true;
        return null;
      case 'leave':
        unlocked = protected = false;
        return null;
      case 'uncover' || 'touch' || 'cancelBiometrics':
        return null;
    }
    if (!protected) _fail('locked');
    switch (call.method) {
      case 'status':
        if (problem case final code?) _fail(code);
        return {
          'exists': password != null,
          'unlocked': unlocked,
          'waitMs': waitMs,
          'biometrics': biometrics,
          'biometricsReset': biometricsReset,
          'passwordDue': passwordDue,
          'biometricKind': biometricKind,
          'pendingBackup': _pending,
        };
      case 'clip':
        return null;
      case 'checkPassword':
        final text = utf8.decode(args['password']! as List<int>);
        final problem = text.length < 15
            ? 'short'
            : text.startsWith('password')
            ? 'common'
            : null;
        return {
          'length': text.length,
          'problem': problem,
          'score': problem == null ? 4 : 1,
        };
      case 'create':
        password = utf8.decode(args['password']! as List<int>);
        unlocked = true;
        return null;
      case 'unlock':
        if (waitMs > 0) _fail('wait', wait: waitMs);
        _check(args['password']);
        unlocked = true;
        return null;
      case 'unlockWithBiometrics':
        if (biometricFailure case final reason?) {
          if (reason == 'invalidated') {
            biometrics = false;
            biometricsReset = true;
          }
          _fail('biometrics', reason: reason);
        }
        unlocked = true;
        return null;
      case 'dropBackup':
        _pending = false;
        return null;
      case 'pickBackup':
        await send('locked', {'reason': 'left', 'cover': 1});
        unlocked = false;
        if (backupPlan == null) return null;
        _pending = true;
        return {'name': 'vault-2026-12-08.cliplyvault'};
      case 'openBackup':
        _check(args['password'], against: backupPassword);
        return backupPlan;
      case 'replaceWithBackup':
        password = utf8.decode(args['password']! as List<int>);
        items.clear();
        add(VaultType.text, {'title': 'From backup', 'text': 'x'});
        problem = null;
        _pending = false;
        unlocked = true;
        return 1;
      case 'destroy':
        password = null;
        unlocked = false;
        items.clear();
        problem = null;
        return null;
    }
    if (!unlocked) _fail('locked');
    switch (call.method) {
      case 'lock':
        unlocked = false;
        await send('locked', {'reason': 'manual', 'cover': 0});
        return null;
      case 'entries':
        return {
          'items': [
            for (final MapEntry(key: id, value: (type, fields))
                in items.entries)
              {
                'id': id,
                'type': type.name,
                'title': fields['title'],
                'detail': fields['username'] ?? fields['network'] ?? '',
                'website': fields['website'] ?? '',
                'updated': 0,
                'present': fields.keys.toList(),
              },
          ],
          'damaged': damaged,
          'rebuilt': rebuilt,
        };
      case 'check':
        // In parts, as for a large vault.
        return ++_checks % 3 == 0 ? damaged : null;
      case 'deleteDamaged':
        damaged = 0;
        return null;
      case 'view':
        const secret = {'password', 'note', 'text'};
        return _bytes(
          Map.of(items[args['id']]!.$2)
            ..removeWhere((key, _) => secret.contains(key)),
        );
      case 'reveal':
        return utf8.encode(items[args['id']]!.$2[args['field']]!);
      case 'edit':
        return _bytes(items[args['id']]!.$2);
      case 'save':
        final type = VaultType.values.byName(args['type']! as String);
        final fields = _fields(args['fields']);
        draft = null;
        if (args['id'] case final String id) {
          items[id] = (type, fields);
          return id;
        }
        return add(type, fields);
      case 'import':
        if (problem == 'import') _fail('storage');
        if (problem == 'full') _fail('too_large');
        add(VaultType.text, _fields(args['fields']));
        return null;
      case 'delete':
        items.remove(args['id']);
        return null;
      case 'saveDraft':
        if (saveDraftFails) _fail('storage');
        draft = {
          'id': args['id'],
          'type': args['type'],
          'fields': args['fields'],
        };
        return null;
      case 'dropDraft':
        if (dropDraftFails) _fail('storage');
        draft = null;
        return null;
      case 'draft':
        return draft;
      case 'copy':
        copied = items[args['id']]!.$2[args['field']];
        final locks = args['lock'] == true || settings['lockAfterCopy'] == true;
        if (locks) {
          unlocked = false;
          await send('locked', {'reason': 'copied', 'cover': 0});
        }
        if (settings['clear'] != 0) {
          await send('clip', {'left': 30000, 'total': 30000});
        }
        return locks;
      case 'clearClip':
        if (clearOutcome == 'cleared') copied = null;
        if (clearOutcome == 'cleared' || clearOutcome == 'replaced') {
          await send('clip');
        }
        return clearOutcome;
      case 'generate':
        return utf8.encode('mV7-tqRe-94xk-Lup2aa'.substring(0, 20));
      case 'settings':
        return settings;
      case 'changeSettings':
        final weaker =
            (args['autoLock']! as int) > (settings['autoLock']! as int) ||
            (args['clear'] == 0 && settings['clear'] != 0) ||
            (settings['lockAfterCopy'] == true &&
                args['lockAfterCopy'] != true) ||
            (settings['tapToReveal'] != true && args['tapToReveal'] == true);
        if (weaker) _check(args['password'] ?? const <int>[]);
        for (final key in settings.keys.toList()) {
          if (args.containsKey(key)) settings[key] = args[key];
        }
        return null;
      case 'changePassword':
        _check(args['password']);
        await changing?.future;
        password = utf8.decode(args['new']! as List<int>);
        biometrics = false;
        return null;
      case 'enableBiometrics':
        _check(args['password']);
        if (biometricFailure case final reason?) {
          _fail('biometrics', reason: reason);
        }
        biometrics = true;
        return null;
      case 'disableBiometrics':
        biometrics = false;
        return null;
      case 'backup':
        _check(args['password']);
        await send('locked', {'reason': 'left', 'cover': 1});
        unlocked = false;
        return saveCancelled ? null : true;
      case 'mergeBackup':
        _pending = false;
        add(VaultType.text, {'title': 'From backup', 'text': 'x'});
        return 1;
    }
    throw MissingPluginException(call.method);
  }
}
