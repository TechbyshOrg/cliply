import 'dart:async';

import 'package:cliply/vault/vault_api.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

enum VaultPhase {
  loading,

  /// No vault has been set up.
  none,
  locked,
  open,

  /// The vault file can't be opened at all. See [VaultController.problem].
  broken,

  /// Blank while the vault's page slides away.
  closing,
}

/// A normal clip on its way into the vault. The vault never touches the clip
/// store itself: [removeSource] is supplied by the home page.
class VaultImport {
  const VaultImport({
    required this.title,
    required this.text,
    required this.removeSource,
  });
  final String title;
  final String text;

  /// Deletes the clip if it still has exactly this text. False if it didn't.
  final Future<bool> Function() removeSource;
}

/// Something to tell on the next page. [done] marks good news.
class VaultNotice {
  const VaultNotice(this.text, {this.done = false});
  final String text;
  final bool done;
}

enum RestoreMode { merge, replace }

/// What the vault's pages show. Holds decrypted titles only while the vault is
/// open, and secret values never.
///
/// The native side decides when to lock and says so afterwards. Every change of
/// phase gives a new [session], which rebuilds the vault's pages from scratch,
/// so nothing typed or shown before it survives.
class VaultController extends ChangeNotifier {
  VaultController({VaultApi? api}) : api = api ?? VaultApi() {
    VaultApi.channel.setMethodCallHandler(_onEvent);
  }

  final VaultApi api;

  VaultPhase phase = VaultPhase.loading;
  int session = 0;
  VaultStatus status = const VaultStatus(exists: false);
  VaultFailure? problem;

  /// Shown once on the locked page, or after unlocking.
  VaultNotice? notice;

  List<VaultEntry> entries = const [];
  int damaged = 0;
  bool rebuilt = false;
  VaultSettings settings = const VaultSettings();
  VaultDraft? draft;

  VaultImport? pendingImport;
  bool pasteIntoNew = false;
  RestoreMode? restoring;
  String? restoreFile;

  /// The password just chosen, so that setup can offer biometrics without
  /// asking for it twice. Dropped as soon as that page closes.
  String? setupPassword;

  final ValueNotifier<ClipCountdown?> clip = ValueNotifier(null);

  Route<void>? _route;
  bool _promptOnce = false;

  bool get isShowing => _route != null;

  // Opening and closing the vault's page

  Future<void> show(
    BuildContext context, {
    required WidgetBuilder page,
    VaultImport? import,
    bool pasteIntoNew = false,
  }) async {
    if (_route != null) return;
    final navigator = Navigator.of(context, rootNavigator: true);
    final route = _route = MaterialPageRoute<void>(builder: page);
    FocusManager.instance.primaryFocus?.unfocus();
    pendingImport = import;
    this.pasteIntoNew = pasteIntoNew;
    notice = null;
    _promptOnce = true;
    try {
      // Screenshots are blocked before the first vault frame exists.
      await api.enter();
      await _refresh();
      if (!navigator.mounted || _route != route) return;
      unawaited(navigator.push(route));
      await route.completed;
    } on VaultFailure {
      // The page never opened.
    } finally {
      if (_route == route) _route = null;
      _reset(VaultPhase.closing);
      pendingImport = null;
      restoring = null;
      await _framesDrawn();
      if (_route == null) await _quietly(api.leave());
    }
  }

  /// Locks, blanks the page, then closes it.
  void close() {
    final route = _route;
    if (route == null) return;
    unawaited(_quietly(api.lock()));
    _reset(VaultPhase.closing);
    if (route.isActive) route.navigator?.pop();
  }

  /// Removes the vault at once, without an animation, to make way for shared
  /// text.
  void dismiss() {
    final route = _route;
    if (route == null) return;
    unawaited(_quietly(api.lock()));
    _reset(VaultPhase.closing);
    if (route.isActive) route.navigator?.removeRoute(route);
  }

  Future<void> _quietly(Future<void> call) async {
    try {
      await call;
    } on VaultFailure {
      // Locking and closing have already happened on this side.
    }
  }

  // Events from the native side

  Future<void> _onEvent(MethodCall call) async {
    if (call.method == 'clip') {
      clip.value = VaultApi.decodeClip(call.arguments);
    } else if (call.method == 'locked') {
      final arguments = call.arguments as Map<Object?, Object?>;
      final reason = arguments['reason'];
      if (reason == 'left') _promptOnce = true;
      if (_route != null && phase != VaultPhase.closing) {
        if (reason == 'idle' && phase == VaultPhase.open) {
          notice = const VaultNotice('Locked after a period without use.');
        }
        _reset(status.exists ? VaultPhase.locked : phase);
        unawaited(_refreshLocked());
      }
      final cover = arguments['cover']! as int;
      if (cover > 0) {
        await _framesDrawn();
        await _quietly(api.uncover(cover));
      }
    }
  }

  Future<void> _refreshLocked() async {
    final now = session;
    try {
      final next = await api.status();
      if (now != session) return;
      status = next;
      notifyListeners();
    } on VaultFailure {
      // The locked page works without the details.
    }
  }

  /// Completes once a frame without the previous content has left the pipeline,
  /// which is at most two frames deep.
  Future<void> _framesDrawn() async {
    for (var i = 0; i < 3; i++) {
      WidgetsBinding.instance.scheduleFrame();
      await WidgetsBinding.instance.endOfFrame;
    }
  }

  void _reset(VaultPhase next) {
    phase = next;
    session++;
    entries = const [];
    damaged = 0;
    rebuilt = false;
    settings = const VaultSettings();
    draft = null;
    setupPassword = null;
    notifyListeners();
  }

  /// Asks the native side what is there, and shows the matching page.
  Future<void> _refresh() async {
    try {
      status = await api.status();
      problem = null;
      clip.value = await api.clip();
      if (!status.pendingBackup) restoring = null;
      if (status.unlocked) {
        await _load();
      } else {
        _reset(status.exists ? VaultPhase.locked : VaultPhase.none);
      }
    } on VaultFailure catch (e) {
      if (e.code == 'locked') {
        _reset(VaultPhase.locked); // Locked while it was being read.
      } else {
        problem = e;
        _reset(VaultPhase.broken);
      }
    }
  }

  Future<void> retry() => _refresh();

  Future<void> _load() async {
    final now = session;
    final (loaded, unreadable, remade) = await api.entries();
    final loadedSettings = await api.settings();
    final loadedDraft = await api.draft();
    if (now != session) throw const VaultFailure('locked');
    final password = setupPassword;
    _reset(VaultPhase.open);
    if (status.biometricKind != null) setupPassword = password;
    entries = loaded;
    damaged = unreadable;
    rebuilt = remade;
    settings = loadedSettings;
    draft = loadedDraft;
    notifyListeners();
    unawaited(_check());
  }

  /// Reads every item in the background, so damage is found before it matters.
  Future<void> _check() async {
    final now = session;
    try {
      int? found;
      while (found == null) {
        found = await api.check();
        if (now != session) return;
      }
      if (found == damaged) return;
      damaged = found;
      notifyListeners();
    } on VaultFailure {
      // Locked in the meantime.
    }
  }

  // Actions. Each throws a [VaultFailure] that is ready to show.

  Future<void> create(String password) async {
    await api.create(password);
    setupPassword = password;
    await _refresh();
  }

  Future<void> unlock(String password) async {
    try {
      await api.unlock(password);
    } on VaultFailure {
      unawaited(_refreshLocked());
      rethrow;
    }
    await _afterUnlock();
  }

  /// True only once for each visit, so a cancelled prompt never returns by
  /// itself.
  bool takePrompt() {
    if (!_promptOnce || !status.canUseBiometrics) return false;
    _promptOnce = false;
    return true;
  }

  /// Returns a message if there is something to say, or null.
  Future<String?> unlockWithBiometrics() async {
    _promptOnce = false;
    try {
      await api.unlockWithBiometrics();
    } on VaultFailure catch (e) {
      if (e.reason == 'invalidated') {
        await _refreshLocked();
        return null; // The page explains it.
      }
      return switch (e.reason) {
        'cancelled' || 'use_password' => null,
        'locked_out' =>
          'Android has paused ${status.biometricKind ?? 'biometrics'} after '
              'several tries. Use your master password.',
        _ => e.code == 'locked' ? null : e.message,
      };
    }
    await _afterUnlock();
    return null;
  }

  Future<void> _afterUnlock() {
    notice = null;
    return _refresh();
  }

  Future<void> _reloadEntries() async {
    final now = session;
    final (loaded, unreadable, remade) = await api.entries();
    if (now != session) return;
    entries = loaded;
    damaged = unreadable;
    rebuilt = remade;
    notifyListeners();
  }

  Future<void> save(String? id, VaultType type, VaultFields fields) async {
    await api.save(id, type, fields);
    draft = null;
    await _reloadEntries();
  }

  Future<void> delete(String id) async {
    await api.delete(id);
    await _reloadEntries();
  }

  Future<void> deleteDamaged() async {
    await api.deleteDamaged();
    await _reloadEntries();
  }

  Future<void> dropDraft() async {
    await api.dropDraft();
    draft = null;
  }

  /// Returns true if the vault locked itself after copying.
  Future<bool> copy(
    VaultEntry entry,
    VaultField field, {
    bool lock = false,
  }) async {
    final locked = await api.copy(entry.id, field, lock: lock);
    HapticFeedback.lightImpact();
    if (locked) {
      notice = VaultNotice(
        '${fieldLabel(field, entry.type)} copied and vault locked.',
        done: true,
      );
      notifyListeners();
    }
    return locked;
  }

  Future<void> changeSettings(VaultSettings next, {String? password}) async {
    await api.changeSettings(next, password: password);
    settings = next;
    notifyListeners();
  }

  Future<void> enableBiometrics(String password) async {
    try {
      await api.enableBiometrics(password);
    } finally {
      await _refreshLocked();
    }
  }

  Future<void> disableBiometrics() async {
    await api.disableBiometrics();
    await _refreshLocked();
  }

  Future<void> changePassword(String current, String next) async {
    await api.changePassword(current, next);
    await _refreshLocked();
  }

  /// The vault locks while the file picker is open, so the outcome is told on
  /// the locked page.
  Future<void> backup(String password, String backupPassword) async {
    final now = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    VaultNotice result;
    try {
      final saved = await api.backup(
        password: password,
        backupPassword: backupPassword,
        name: 'vault-${now.year}-${two(now.month)}-${two(now.day)}.cliplyvault',
      );
      result = saved
          ? const VaultNotice(
              'Backup saved and checked. Keep its password somewhere safe.',
              done: true,
            )
          : const VaultNotice('No backup was saved.');
    } on VaultFailure catch (e) {
      if (phase == VaultPhase.open) rethrow; // The picker never opened.
      result = VaultNotice(
        e.code == 'picker'
            ? e.message
            : 'The backup couldn’t be saved there, so no file was kept. Try '
                  'another location.',
      );
    }
    notice = result;
    notifyListeners();
  }

  /// Lets the person choose a file. The page that opens it appears by itself.
  Future<void> pickBackup(RestoreMode mode) async {
    try {
      final name = await api.pickBackup();
      if (name == null) return;
      restoring = mode;
      restoreFile = name;
    } on VaultFailure catch (e) {
      notice = VaultNotice(
        e.code == 'storage' ? 'The file couldn’t be read.' : e.message,
      );
    }
    if (_route == null || phase == VaultPhase.closing) return;
    // Rebuilds the pages with the restore page on top, once unlocked if needed.
    session++;
    notifyListeners();
  }

  Future<void> cancelRestore() async {
    restoring = null;
    await _quietly(api.dropBackup());
  }

  Future<int> mergeBackup() async {
    final added = await api.mergeBackup();
    restoring = null;
    await _reloadEntries();
    return added;
  }

  Future<void> replaceWithBackup(String password) async {
    final count = await api.replaceWithBackup(
      password,
      replaceExisting: status.exists || phase == VaultPhase.broken,
    );
    restoring = null;
    notice = VaultNotice('Restored ${countItems(count)}.', done: true);
    setupPassword = password;
    await _refresh();
  }

  Future<void> destroy() async {
    await api.destroy();
    restoring = null;
    notice = const VaultNotice('The vault was deleted.', done: true);
    await _refresh();
  }

  /// The clipboard is read once. Unlocking again must not add another item.
  bool takePaste() {
    final paste = pasteIntoNew;
    pasteIntoNew = false;
    return paste;
  }

  VaultNotice? takeNotice() {
    final taken = notice;
    notice = null;
    return taken;
  }
}

String countItems(int count) => count == 1 ? '1 item' : '$count items';

String fieldLabel(VaultField field, VaultType type) => switch (field) {
  VaultField.title => 'Title',
  VaultField.username => 'Username',
  VaultField.password => 'Password',
  VaultField.website => 'Website',
  VaultField.note => 'Note',
  VaultField.network => 'Network name',
  VaultField.security => 'Security',
  VaultField.text => 'Text',
};
