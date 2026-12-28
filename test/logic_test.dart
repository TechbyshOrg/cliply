import 'package:cliply/logic/clip_query.dart';
import 'package:cliply/logic/clip_text.dart';
import 'package:cliply/logic/template.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

void main() {
  group('templates', () {
    test('repeated placeholders share one value and keep their order', () {
      final t = ClipTemplate.parse(
        'Hi {{name}}, #{{order_id}}\nBye {{ name }}',
      );
      expect(t.placeholders, ['name', 'order_id']);
      expect(
        t.render({'name': 'Asha', 'order_id': '42'}),
        'Hi Asha, #42\nBye Asha',
      );
      expect(t.hasMalformed, isFalse);
    });

    test('malformed placeholders stay as literal text', () {
      for (final source in [
        '{{}}',
        '{{ }}',
        '{{name',
        'name}}',
        '{{a+b}}',
        '{{{name}}}',
        '{{na\nme}}',
        '{{${'x' * 41}}}',
      ]) {
        final t = ClipTemplate.parse(source);
        expect(t.placeholders, isEmpty, reason: source);
        expect(t.render({'name': 'X'}), source);
        expect(t.hasMalformed, isTrue, reason: source);
      }
      final mixed = ClipTemplate.parse('{{ok}} and {{bad!}}');
      expect(mixed.placeholders, ['ok']);
      expect(mixed.render({'ok': '1'}), '1 and {{bad!}}');
    });

    test('values are inserted literally, never expanded or evaluated', () {
      final t = ClipTemplate.parse('{{a}} {{b}}');
      expect(t.render({'a': '{{b}}', 'b': r'$1 ${x}'}), r'{{b}} $1 ${x}');
    });

    test('supports Malayalam and other scripts', () {
      final t = ClipTemplate.parse('നമസ്കാരം {{പേര്}}, {{名前}} {{prénom}}');
      expect(t.placeholders, ['പേര്', '名前', 'prénom']);
      expect(t.render({'പേര്': 'അനു'}), 'നമസ്കാരം അനു, {{名前}} {{prénom}}');
      expect(ClipTemplate.isValidName('അവൻ\u200D'), isTrue);
    });

    test('single braces and ordinary code are untouched', () {
      const code = 'if (a) { b({c: 1}); }';
      expect(ClipTemplate.parse(code).placeholders, isEmpty);
      expect(ClipTemplate.parse(code).hasMalformed, isFalse);
    });

    test('field labels are readable', () {
      const labels = {
        'name': 'Name',
        'order_id': 'Order ID',
        'orderId': 'Order ID',
        'orderID': 'Order ID',
        'website url': 'Website URL',
        'api_key_ids': 'API key IDs',
        'iPhone model': 'IPhone model',
        'video': 'Video', // Not “vIDeo”.
        'follow-up_date': 'Follow-up date',
        'പേര്': 'പേര്',
        '_': '_',
      };
      labels.forEach(
        (name, label) => expect(ClipTemplate.fieldLabel(name), label),
      );
      // Display only: the source and its names stay as written.
      final template = ClipTemplate.parse('#{{order_id}}');
      expect(template.placeholders, ['order_id']);
      expect(template.render({}), '#{{order_id}}');
    });
  });

  group('links', () {
    test('accepts standalone http and https addresses only', () {
      for (final ok in [
        'https://example.com',
        ' http://example.com/a?b=c#d \n',
        'https://xn--bcher-kva.example/x',
        'http://localhost:8080',
      ]) {
        expect(parseWebLink(ok), isNotNull, reason: ok);
      }
      for (final bad in [
        '',
        'example.com',
        'see https://example.com',
        'https://a.com https://b.com',
        'javascript:alert(1)',
        'file:///etc/passwd',
        'intent://x#Intent;end',
        'content://x',
        'https://',
        'https://nodots',
        'https://.com',
      ]) {
        expect(parseWebLink(bad), isNull, reason: bad);
      }
    });
  });

  group('labels and previews', () {
    test('untitled clips use their first line, and preview the rest', () {
      final item = clip(1, '', '\n  First   line\n\n    second\n \n\nthird');
      expect(displayLabel(item), 'First line');
      expect(previewText(item), '    second\nthird');
      expect(item.title, '');
    });

    test('long text is cut without splitting an emoji', () {
      expect(safeTruncate('ab😀', 3), 'ab');
      expect(labelFromContent('😀' * 300).endsWith('…'), isTrue);
      expect(labelFromContent('   '), 'Untitled clip');
    });
  });

  test('date labels follow calendar days', () {
    final now = DateTime(2026, 12, 28, 0, 30);
    String label(DateTime d) => dateLabel(d, now: now);
    expect(label(DateTime(2026, 12, 28)), 'Today');
    expect(label(DateTime(2026, 12, 27, 23, 59)), 'Yesterday');
    // The old code called this "Yesterday": under 48 hours, but two days ago.
    expect(label(DateTime(2026, 12, 26, 1)), '26 Dec');
    expect(label(DateTime(2025, 12, 28)), '28 Dec 2025');
  });

  group('query', () {
    final now = DateTime(2026, 12, 28, 12);
    final items = [
      clip(1, 'Beta', 'short', updatedAt: now),
      clip(2, '', 'alpha text', type: 'code', pinned: true),
      clip(3, 'Gamma', 'https://x.com', type: 'link', favorite: true),
      clip(4, 'Reply', 'Hi {{name}}', type: 'template'),
      clip(5, 'Old', 'from an old version')..updatedAt = null,
      clip(6, 'Future', 'unknown type', type: 'something-new'),
    ];
    List<int> ids(
      ClipFilter filter, {
      SortOption sort = SortOption.lastUpdated,
      String search = '',
    }) {
      final v = queryClips(
        items,
        filter: filter,
        sort: sort,
        search: search,
        now: now,
      );
      return [...v.pinned, ...v.others].map((i) => i.id).toList();
    }

    test('filters', () {
      expect(ids(ClipFilter.favorites), [3]);
      expect(ids(ClipFilter.links), [3]);
      expect(ids(ClipFilter.code), [2]);
      expect(ids(ClipFilter.templates), [4]);
      expect(ids(ClipFilter.recent), [1]);
      expect(ids(ClipFilter.text), [1, 6, 5]);
    });

    test('sorts, with pinned first and undated last', () {
      expect(ids(ClipFilter.all), [2, 1, 6, 4, 3, 5]);
      expect(ids(ClipFilter.all, sort: SortOption.titleAsc), [
        2,
        1,
        6,
        3,
        5,
        4,
      ]);
      expect(ids(ClipFilter.all, sort: SortOption.charCountDesc).last, 1);
    });

    test('searches titles and content, ignoring case', () {
      expect(ids(ClipFilter.all, search: ' ALPHA '), [2]);
      expect(ids(ClipFilter.all, search: 'gam'), [3]);
      expect(ids(ClipFilter.code, search: 'gam'), isEmpty);
    });
  });
}
