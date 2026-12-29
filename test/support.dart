import 'package:cliply/data/app_prefs.dart';
import 'package:cliply/data/clip_store.dart';
import 'package:cliply/data/draft_store.dart';
import 'package:cliply/main.dart';
import 'package:cliply/models/item.dart';
import 'package:cliply/platform/platform_bridge.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

import 'vault_support.dart';

int _boxes = 0;

/// An in-memory box, so widget tests need no file access.
Future<Box<T>> memoryBox<T>() {
  if (!Hive.isAdapterRegistered(0)) Hive.registerAdapter(ItemAdapter());
  return Hive.openBox<T>('test${_boxes++}', bytes: Uint8List(0));
}

/// Forwards to a real box but fails writes while [failing] is true.
class FlakyBox implements Box<Item> {
  FlakyBox(this._inner);
  final Box<Item> _inner;
  bool failing = false;
  int writes = 0;

  Future<T> _write<T>(Future<T> Function() write) {
    writes++;
    if (failing) return Future.error(const FormatException('disk full'));
    return write();
  }

  @override
  Iterable<Item> get values => _inner.values;
  @override
  Iterable<dynamic> get keys => _inner.keys;
  @override
  int get length => _inner.length;
  @override
  bool get isEmpty => _inner.isEmpty;
  @override
  Item? get(dynamic key, {Item? defaultValue}) => _inner.get(key);
  @override
  Future<int> add(Item value) => _write(() => _inner.add(value));
  @override
  Future<Iterable<int>> addAll(Iterable<Item> values) =>
      _write(() => _inner.addAll(values));
  @override
  Future<void> compact() async => compactions++;
  int compactions = 0;
  @override
  Future<void> put(dynamic key, Item value) =>
      _write(() => _inner.put(key, value));
  @override
  Future<void> delete(dynamic key) => _write(() => _inner.delete(key));
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Records calls to the Android channel and lets tests simulate shares.
class FakePlatform {
  FakePlatform(this.tester) {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      calls.add(call);
      switch (call.method) {
        case 'takeShare':
          return shares.isEmpty ? null : shares.removeAt(0);
        case 'systemConfirmsCopy':
          return systemConfirmsCopy;
        case 'clipboardHoldsSecret':
          return clipboardHoldsSecret;
        case 'appVersion':
          return '1.3.0 (6)';
        case 'exportFile':
          exported = (call.arguments as Map)['bytes'] as Uint8List;
          return true;
        case 'pickFile':
          return fileToPick;
      }
      return null;
    });
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboard = (call.arguments as Map)['text'] as String?;
        } else if (call.method == 'Clipboard.getData') {
          return clipboard == null ? null : {'text': clipboard};
        }
        return null;
      },
    );
  }

  static const channel = MethodChannel('cliply/platform');

  final WidgetTester tester;
  final List<MethodCall> calls = [];
  final List<Map<String, String?>> shares = [];
  String? clipboard;
  bool systemConfirmsCopy = false;
  bool clipboardHoldsSecret = false;
  Uint8List? exported;
  Uint8List? fileToPick;

  Iterable<MethodCall> named(String method) =>
      calls.where((call) => call.method == method);

  Future<void> share(String text, {String? subject}) async {
    shares.add({'text': text, 'subject': subject});
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      channel.name,
      const StandardMethodCodec().encodeMethodCall(
        const MethodCall('shareReceived'),
      ),
      (_) {},
    );
    await tester.pumpAndSettle();
  }
}

/// The running app plus handles to everything behind it.
class Harness {
  Harness(
    this.tester,
    this.box,
    this.store,
    this.prefsBox,
    this.platform,
    this.vault,
  );
  final WidgetTester tester;
  final FlakyBox box;
  final ClipStore store;
  final Box<dynamic> prefsBox;
  final FakePlatform platform;
  final FakeVault vault;
  final DraftStore drafts = DraftStore.memory();

  static Future<Harness> start(
    WidgetTester tester, {
    List<Item> items = const [],
    Map<String, Object?> prefs = const {},
    Map<String, String?>? share,
    List<Map<String, String?>> moreShares = const [],
    ClipDraft? draft,
    void Function(FakeVault vault)? vault,
  }) async {
    final inner = await memoryBox<Item>();
    for (final item in items) {
      await inner.add(item.copyWith());
    }
    final prefsBox = await memoryBox<dynamic>();
    await prefsBox.putAll(prefs);
    final box = FlakyBox(inner);
    final platform = FakePlatform(tester)
      ..shares.addAll([?share, ...moreShares]);
    final fake = FakeVault(tester);
    vault?.call(fake);
    final harness = Harness(
      tester,
      box,
      ClipStore(box),
      prefsBox,
      platform,
      fake,
    );
    harness.drafts.save(draft);
    await harness.launch();
    return harness;
  }

  /// (Re)starts the UI on the same storage, like relaunching the app.
  Future<void> launch() async {
    await tester.pumpWidget(
      CliplyApp(
        key: UniqueKey(),
        store: ClipStore(box),
        prefs: AppPrefs(prefsBox, drafts: drafts),
        platform: PlatformBridge(),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(Object target) async {
    await tester.tap(
      target is Finder ? target : find.text(target as String).last,
    );
    await tester.pumpAndSettle();
  }

  Future<void> tapTooltip(String tooltip) =>
      tap(find.byTooltip(tooltip).hitTestable().first);

  /// Types into the editor's title (0) or content (1) field.
  Future<void> type(int field, String text) async {
    await tester.enterText(find.byType(EditableText).at(field), text);
    await tester.pumpAndSettle();
  }

  Future<void> back() async {
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
  }

  Iterable<Item> get saved => box.values;
}

Item clip(
  int id,
  String title,
  String content, {
  String type = 'note',
  bool pinned = false,
  bool favorite = false,
  DateTime? updatedAt,
}) => Item(
  id: id,
  title: title,
  content: content,
  type: type,
  isPinned: pinned,
  isFavorite: favorite,
  updatedAt: updatedAt ?? DateTime(2026, 12, 1, 10).add(Duration(minutes: id)),
);
