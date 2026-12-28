import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cliply/data/backup.dart';
import 'package:cliply/data/app_prefs.dart';
import 'package:cliply/data/clip_store.dart';
import 'package:cliply/data/draft_store.dart';
import 'package:cliply/models/item.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

import 'support.dart';

/// Writes records exactly as the first Cliply versions did: three fields.
class _LegacyAdapter extends TypeAdapter<Item> {
  @override
  int get typeId => 0;
  @override
  Item read(BinaryReader reader) => throw UnimplementedError();
  @override
  void write(BinaryWriter writer, Item obj) => writer
    ..writeByte(3)
    ..writeByte(0)
    ..write(obj.id)
    ..writeByte(1)
    ..write(obj.title)
    ..writeByte(2)
    ..write(obj.content);
}

void main() {
  late Directory dir;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('cliply_test');
    Hive.init(dir.path);
  });

  tearDown(() async {
    await Hive.close();
    try {
      dir.deleteSync(recursive: true);
    } on FileSystemException {
      // Windows can hold the lock file briefly after a failed open.
    }
  });

  group('existing data', () {
    test(
      'records from the first version load without a made-up date',
      () async {
        Hive.registerAdapter(_LegacyAdapter(), override: true);
        final old = await Hive.openBox<Item>(ClipStore.boxName);
        await old.add(Item(id: 7, title: 'Old', content: ' keep me '));
        await old.close();
        Hive.registerAdapter(ItemAdapter(), override: true);

        final store = await ClipStore.open();
        final item = store.items.single;
        expect((item.id, item.title, item.content), (7, 'Old', ' keep me '));
        expect(item.updatedAt, isNull);
        expect(
          (item.pinned, item.favorite, item.itemType),
          (false, false, 'note'),
        );

        final key = store.keyOf(item);
        // Pinning keeps the date unknown; editing sets a real one.
        expect((await store.update(key, isPinned: true)).updatedAt, isNull);
        expect((await store.update(key, content: 'x')).updatedAt, isNotNull);
      },
    );

    test('1.2.0 records keep pins, favourites, dates and types', () async {
      Hive.registerAdapter(ItemAdapter(), override: true);
      final date = DateTime(2026, 5, 4, 3, 2);
      final old = await Hive.openBox<Item>(ClipStore.boxName);
      await old.add(
        clip(
          3,
          'Repo',
          'https://x.com',
          type: 'link',
          pinned: true,
          favorite: true,
          updatedAt: date,
        ),
      );
      await old.close();

      final item = (await ClipStore.open()).items.single;
      expect(item.pinned && item.favorite, isTrue);
      expect(item.updatedAt, date);
      expect(item.itemType, 'link');
    });
  });

  test('content survives a restart byte for byte', () async {
    const code = '\tif (x) {\r\n\t\treturn "“a”";  \n\t}\n\n';
    var store = await ClipStore.open();
    await store.create(title: '  T ', content: code, type: 'code');
    await Hive.close();
    store = await ClipStore.open();
    expect(store.items.single.content, code);
    expect(store.items.single.title, 'T');
  });

  test('undo restores the right clips after consecutive deletes', () async {
    final store = await ClipStore.open();
    final a = await store.create(
      title: 'A',
      content: 'a',
      type: 'code',
      isPinned: true,
      isFavorite: true,
    );
    final b = await store.create(title: 'B', content: 'b', type: 'note');
    final (keyA, keyB) = (store.keyOf(a), store.keyOf(b));
    final deletedA = await store.delete(keyA);
    final deletedB = await store.delete(keyB);
    final c = await store.create(title: 'C', content: 'c', type: 'note');
    expect(c.id, isNot(anyOf(a.id, b.id)));

    await store.restore(deletedA);
    await store.restore(deletedA); // A double tap must not duplicate it.
    expect(store.items.map((i) => i.title), unorderedEquals(['A', 'C']));
    final restored = store.byKey(keyA)!;
    expect((restored.id, restored.itemType), (a.id, 'code'));
    expect(restored.pinned && restored.favorite, isTrue);
    expect(restored.updatedAt, a.updatedAt);

    await store.restore(deletedB);
    expect(store.byKey(keyB)!.title, 'B');
    expect(store.items.map((i) => i.id).toSet(), hasLength(3));
  });

  test('duplicates must match exactly, and exclude the edited clip', () async {
    final store = await ClipStore.open();
    final a = await store.create(title: '', content: 'a = 1', type: 'code');
    expect(store.findDuplicate('a = 1'), isNotNull);
    expect(store.findDuplicate('a = 1', excludeKey: store.keyOf(a)), isNull);
    expect(store.findDuplicate('a = 1 '), isNull);
    expect(store.findDuplicate('A = 1'), isNull);
  });

  test('a failed write changes nothing and notifies nobody', () async {
    Hive.registerAdapter(ItemAdapter(), override: true);
    final box = FlakyBox(await Hive.openBox<Item>('flaky'));
    await box.add(clip(1, 'Keep', 'original'));
    final store = ClipStore(box);
    final key = store.keyOf(store.items.single);
    var notified = 0;
    store.addListener(() => notified++);
    box.failing = true;

    await expectLater(store.update(key, content: 'new'), throwsException);
    await expectLater(store.delete(key), throwsException);
    await expectLater(
      store.create(title: '', content: 'x', type: 'note'),
      throwsException,
    );
    await expectLater(store.addAll([clip(9, '', 'y')]), throwsException);
    expect(store.items.single.content, 'original');
    expect(notified, 0);
  });

  test(
    'a damaged database is reported, not truncated, and recoverable',
    () async {
      final store = await ClipStore.open();
      await store.create(title: 'Good', content: 'good', type: 'note');
      await Hive.close();
      final file = File('${dir.path}/itemsbox.hive');
      file.writeAsBytesSync([9, 0, 0, 0, 1, 2, 3], mode: FileMode.append);
      final damaged = file.readAsBytesSync();

      await expectLater(ClipStore.open(), throwsA(anything));
      expect(file.readAsBytesSync(), damaged);

      final recovered = await ClipStore.recover(dir.path);
      expect(recovered.items.single.title, 'Good');
      final copy = dir.listSync().whereType<File>().singleWhere(
        (f) => f.path.endsWith('.bak'),
      );
      expect(copy.readAsBytesSync(), damaged);
    },
  );

  group('unfinished draft', () {
    const draft = ClipDraft(
      title: 'T',
      content: 'private words മലയാളം',
      type: 'code',
      isPinned: true,
      isFavorite: false,
      clipKey: 3,
    );

    test('has its own file and never enters the preferences', () async {
      (await AppPrefs.open(dir.path)).saveDraft(draft);
      final restored = DraftStore.inDirectory(dir.path).draft!;
      expect(restored.toMap(), draft.toMap());
      expect(Hive.box<dynamic>(AppPrefs.boxName).isEmpty, isTrue);
      DraftStore.inDirectory(dir.path).save(null);
      expect(DraftStore.inDirectory(dir.path).draft, isNull);
    });

    test('moves out of the preferences, leaving no trace there', () async {
      final box = await Hive.openBox<dynamic>(AppPrefs.boxName);
      await box.putAll({'theme': 'dark', 'draft': draft.toMap()});
      await box.close();

      final prefs = await AppPrefs.open(dir.path);
      expect(prefs.draft!.content, draft.content);
      expect(prefs.themeMode.name, 'dark');
      await Hive.close();
      final file = dir.listSync().whereType<File>().firstWhere(
        (f) => f.path.toLowerCase().endsWith('settingsbox.hive'),
      );
      expect(
        utf8.decode(file.readAsBytesSync(), allowMalformed: true),
        isNot(contains('private words')),
      );
    });

    test('a damaged file is ignored', () {
      File('${dir.path}/${DraftStore.fileName}').writeAsStringSync('{"con');
      expect(DraftStore.inDirectory(dir.path).draft, isNull);
    });

    test('is excluded from every kind of Android backup', () {
      const xml = 'android/app/src/main/res/xml';
      final rule =
          '<exclude domain="root" path="app_flutter/${DraftStore.fileName}" />';
      int count(String name) =>
          rule.allMatches(File('$xml/$name.xml').readAsStringSync()).length;
      expect(count('backup_rules'), 1);
      expect(count('data_extraction_rules'), 2); // Cloud and device transfer.
    });
  });

  group('backup', () {
    final now = DateTime(2026, 12, 28, 9);
    final items = [
      clip(1, '', 'നമസ്കാരം 😀\n\t"quoted"\\', pinned: true),
      clip(2, 'T', 'Hi {{name}}', type: 'template', favorite: true),
      clip(3, 'Old', 'undated')..updatedAt = null,
    ];
    ImportPlan plan(Object? json, [List<Item> existing = const []]) =>
        ClipBackup.plan(utf8.encode(jsonEncode(json)), existing);
    Map<String, Object?> file(List<Object?> clips) => {
      'format': 'cliply-backup',
      'version': 1,
      'clips': clips,
    };

    test(
      'round trip keeps everything and importing twice adds nothing',
      () async {
        final bytes = ClipBackup.encode(items, now: now, appVersion: '1.3.0');
        final store = await ClipStore.open();
        await store.addAll(ClipBackup.plan(bytes, store.items).newClips);

        final restored = store.items.toList();
        for (final (i, item) in items.indexed) {
          final r = restored[i];
          expect(
            (r.id, r.title, r.content, r.itemType, r.pinned, r.favorite),
            (
              item.id,
              item.title,
              item.content,
              item.itemType,
              item.pinned,
              item.favorite,
            ),
          );
          expect(r.updatedAt, item.updatedAt);
        }
        final again = ClipBackup.plan(bytes, store.items);
        expect((again.newClips.length, again.duplicates), (0, 3));
      },
    );

    test('clips deliberately saved twice both survive a restore', () {
      final bytes = ClipBackup.encode([
        clip(1, 'A', 'same'),
        clip(2, 'A', 'same'),
      ], now: now);
      expect(ClipBackup.plan(bytes, const []).newClips, hasLength(2));
      final partial = ClipBackup.plan(bytes, [clip(9, 'A', 'same')]);
      expect((partial.newClips.length, partial.duplicates), (1, 1));
    });

    test(
      'conflicting and unusable ids get new ones; existing clips stay',
      () async {
        final store = await ClipStore.open();
        final mine = await store.create(
          title: 'Mine',
          content: 'm',
          type: 'note',
        );
        final p = plan(
          file([
            {'id': mine.id, 'content': 'other'},
            {'id': 50, 'content': 'fifty'},
            {'id': -4, 'content': 'negative'},
            {'id': 'x', 'content': 'text id'},
          ]),
          store.items.toList(),
        );
        await store.addAll(p.newClips);
        final ids = store.items.map((i) => i.id).toList();
        expect(ids.toSet(), hasLength(5));
        expect(ids.every((id) => id > 0), isTrue);
        expect(store.byKey(store.keyOf(mine))!.title, 'Mine');
        final next = await store.create(title: '', content: 'n', type: 'note');
        expect(ids, isNot(contains(next.id)));
      },
    );

    test('bad entries are counted instead of dropped silently', () {
      final p = plan(
        file([
          {'id': 1, 'content': 'fine', 'type': 'from-the-future'},
          {'id': 2},
          {'id': 3, 'content': 5},
          {'id': 4, 'content': 'x', 'updatedAt': 'yesterday'},
          'nonsense',
          null,
        ]),
      );
      expect((p.newClips.length, p.unreadable, p.total), (1, 5, 6));
      expect(p.newClips.single.itemType, 'note');
    });

    test('files that are not usable backups are rejected', () {
      void rejects(List<int> bytes) => expect(
        () => ClipBackup.plan(bytes, const []),
        throwsA(isA<BackupException>()),
      );
      rejects([]);
      rejects([0xFF, 0xFE, 0x00]);
      rejects(utf8.encode('{"format":"cliply-backup","version":1,"clips":['));
      for (final json in <Object?>[
        [],
        {'hello': 1},
        {'format': 'cliply-backup', 'version': 2, 'clips': []},
        {'format': 'cliply-backup', 'version': 'x', 'clips': []},
        {'format': 'cliply-backup', 'version': 1},
      ]) {
        rejects(Uint8List.fromList(utf8.encode(jsonEncode(json))));
      }
    });
  });
}
