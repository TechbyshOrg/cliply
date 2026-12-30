import 'dart:convert';
import 'dart:io';

import 'package:cliply/data/app_prefs.dart';
import 'package:cliply/data/backup.dart';
import 'package:cliply/data/draft_store.dart';
import 'package:cliply/main.dart';
import 'package:cliply/platform/platform_bridge.dart';
import 'package:cliply/widgets/clip_card.dart';
import 'package:cliply/widgets/clip_text_controller.dart';
import 'package:cliply/widgets/type_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

void main() {
  testWidgets('creates a clip without a title, keeping its exact text', (
    tester,
  ) async {
    final app = await Harness.start(tester);
    expect(find.text('New clip'), findsOneWidget); // No second button below.
    await app.tap('New clip');
    // Fields start right under the app bar, not centred on the screen.
    expect(tester.getTopLeft(find.byType(TypeSelector)).dy, lessThan(80));
    await app.type(1, '  keep\n\tthis  ');
    await app.tap('Save');
    expect(app.saved.single.content, '  keep\n\tthis  ');
    expect(app.saved.single.title, '');
    expect(find.text('Clip saved'), findsOneWidget);
    expect(find.text('keep'), findsOneWidget); // Derived label.
  });

  testWidgets('content is required and the reason is visible', (tester) async {
    final app = await Harness.start(tester);
    await app.tap('New clip');
    await app.type(0, 'Only a title');
    await app.tap('Save');
    expect(app.saved, isEmpty);
    expect(
      find.text('Add some text to save this clip').hitTestable(),
      findsOneWidget,
    );
  });

  testWidgets('a double tap on Save stores one clip', (tester) async {
    final app = await Harness.start(tester);
    await app.tap('New clip');
    await app.type(1, 'once');
    await tester.tap(find.text('Save'));
    await tester.tap(find.text('Save'), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(app.saved, hasLength(1));
  });

  testWidgets('a failed save keeps the text and never claims success', (
    tester,
  ) async {
    final app = await Harness.start(tester);
    await app.tap('New clip');
    await app.type(1, 'precious');
    app.box.failing = true;
    await app.tap('Save');
    expect(find.textContaining('Couldn’t save'), findsOneWidget);
    expect(find.text('Clip saved'), findsNothing);
    expect(find.text('precious'), findsOneWidget);
    app.box.failing = false;
    await app.tap('Save');
    expect(app.saved.single.content, 'precious');
  });

  group('unsaved changes', () {
    testWidgets('Back and Close ask first; Keep editing keeps the text', (
      tester,
    ) async {
      final app = await Harness.start(tester, items: [clip(1, 'A', 'text')]);
      await app.tap('A');
      await app.type(1, 'changed');
      await app.back();
      expect(find.text('Discard changes?'), findsOneWidget);
      await app.tap('Keep editing');
      expect(find.text('changed'), findsOneWidget);
      await app.tapTooltip('Close');
      await app.tap('Discard');
      expect(find.text('Edit clip'), findsNothing);
      expect(app.saved.single.content, 'text');
    });

    testWidgets('no prompt when nothing changed', (tester) async {
      final app = await Harness.start(tester, items: [clip(1, 'A', 'text')]);
      await app.tap('A');
      await app.type(1, 'changed');
      await app.type(1, 'text');
      await app.back();
      expect(find.text('Edit clip'), findsNothing);
      expect(find.byType(AlertDialog), findsNothing);
      expect(app.box.writes, 0);
    });

    testWidgets('a draft survives the app being closed in the background', (
      tester,
    ) async {
      final app = await Harness.start(tester, items: [clip(1, 'A', 'text')]);
      await app.tap('A');
      await app.type(1, 'half finished');
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pump();
      for (final state in [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await app.launch();
      expect(find.text('half finished'), findsOneWidget);
      await app.tap('Save');
      expect(app.saved.single.content, 'half finished');
      await app.launch();
      expect(find.text('Edit clip'), findsNothing);
    });

    testWidgets('a scheduled draft never outlives saving or discarding', (
      tester,
    ) async {
      final app = await Harness.start(tester);
      Future<void> leave(Future<void> Function() how) async {
        await app.tap('New clip');
        await tester.enterText(find.byType(EditableText).at(1), 'short lived');
        await tester.pump(const Duration(milliseconds: 900));
        await how();
        for (final state in [
          AppLifecycleState.inactive,
          AppLifecycleState.hidden,
          AppLifecycleState.paused,
          AppLifecycleState.hidden,
          AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(state);
        }
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();
        expect(app.drafts.draft, isNull);
      }

      await leave(() => tester.tap(find.text('Save')));
      expect(app.saved, hasLength(1));
      await leave(() async {
        await tester.tap(find.byTooltip('Close'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.text('Discard'));
      });
      expect(app.saved, hasLength(1));
    });

    testWidgets('a draft survives a failed save', (tester) async {
      final app = await Harness.start(tester);
      await app.tap('New clip');
      await app.type(1, 'keep me');
      app.box.failing = true;
      await app.tap('Save');
      await tester.pump(const Duration(seconds: 1));
      expect(app.drafts.draft?.content, 'keep me');
      expect(app.saved, isEmpty);
    });

    testWidgets('a draft survives a crash while the editor is open', (
      tester,
    ) async {
      final app = await Harness.start(tester);
      await app.tap('New clip');
      await app.type(1, 'half finished');
      await tester.pump(const Duration(seconds: 1));
      expect(app.drafts.draft?.content, 'half finished');
      await app.launch();
      expect(find.text('half finished'), findsOneWidget);
      await app.tap('Save');
      await tester.pump(const Duration(seconds: 2));
      expect(app.drafts.draft, isNull);
      expect(app.saved.single.content, 'half finished');
    });
  });

  testWidgets('delete names the clip, and Undo brings it back', (tester) async {
    final app = await Harness.start(
      tester,
      items: [clip(1, 'Alpha', 'a'), clip(2, 'Beta', 'b', pinned: true)],
    );
    await app.tapTooltip('More actions'); // Pinned clip comes first.
    await app.tap('Delete');
    expect(find.textContaining('“Beta” will be deleted'), findsOneWidget);
    await app.tap('Delete');
    expect(app.saved.single.title, 'Alpha');
    await app.tap('Undo');
    expect(app.saved.map((i) => i.title), unorderedEquals(['Alpha', 'Beta']));
    expect(app.saved.firstWhere((i) => i.title == 'Beta').pinned, isTrue);
  });

  testWidgets('the keyboard stays closed after leaving the search', (
    tester,
  ) async {
    final app = await Harness.start(tester, items: [clip(1, 'Alpha', 'a')]);
    await tester.tap(find.byType(TextField));
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isTrue);
    await app.tapTooltip('More actions');
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isFalse);
  });

  testWidgets('rapid pin taps toggle the current state without errors', (
    tester,
  ) async {
    final app = await Harness.start(tester, items: [clip(1, 'A', 'a')]);
    final card = tester.widget<ClipCard>(find.byType(ClipCard));
    final key = card.clipKey;
    card.onAction(key, ClipAction.pin);
    await tester.idle();
    card.onAction(key, ClipAction.pin);
    await tester.pumpAndSettle();
    expect(app.saved.single.pinned, isFalse);
    expect(app.box.writes, 2);
    expect(find.byType(SnackBar), findsNothing);
  });

  group('swipe actions', () {
    Future<Harness> openOnFirst(WidgetTester tester) async {
      final app = await Harness.start(
        tester,
        items: [
          clip(3, 'Third', 'one'),
          clip(2, 'Second', 'two', type: 'code'),
          clip(1, 'First', 'three', type: 'code'),
        ],
      );
      await tester.drag(find.text('Third'), const Offset(-300, 0));
      await tester.pumpAndSettle();
      expect(find.text('Delete'), findsOneWidget);
      return app;
    }

    testWidgets('close instead of moving to another clip when filtering', (
      tester,
    ) async {
      final app = await openOnFirst(tester);
      await app.tap('Code');
      expect(find.text('Third'), findsNothing);
      expect(find.text('Second'), findsOneWidget);
      expect(find.text('Delete'), findsNothing);
    });

    testWidgets('close when searching', (tester) async {
      await openOnFirst(tester);
      await tester.enterText(find.byType(EditableText).first, 'th');
      await tester.pumpAndSettle();
      expect(find.text('Delete'), findsNothing);
    });

    testWidgets('act on the swiped clip, and only one stays open', (
      tester,
    ) async {
      final app = await openOnFirst(tester);
      await tester.drag(find.text('Second'), const Offset(-300, 0));
      await tester.pumpAndSettle();
      expect(find.text('Delete'), findsOneWidget);
      await app.tap('Delete');
      expect(find.textContaining('“Second” will be deleted'), findsOneWidget);
    });
  });

  testWidgets('copies exact content; Share opens the system sheet instead', (
    tester,
  ) async {
    const code = '\tgit commit -m "x"  \n';
    final app = await Harness.start(
      tester,
      items: [clip(1, 'Cmd', code, type: 'code')],
    );
    await app.tap('Copy');
    expect(app.platform.clipboard, code);
    app.platform.clipboard = null;
    await app.tapTooltip('More actions');
    await app.tap('Share');
    expect(app.platform.named('shareText').single.arguments, {'text': code});
    expect(app.platform.clipboard, isNull);
  });

  testWidgets('links open only when asked, and unsafe ones never', (
    tester,
  ) async {
    final app = await Harness.start(
      tester,
      items: [
        clip(1, 'Bad', 'javascript:alert(1)', type: 'link'),
        clip(2, 'Good', 'https://example.com/a', type: 'link'),
      ],
    );
    expect(app.platform.named('openLink'), isEmpty);
    await app.tap(find.byTooltip('Open link').at(0));
    expect(app.platform.named('openLink').single.arguments, {
      'url': 'https://example.com/a',
    });
    await app.tap(find.byTooltip('Open link').at(1));
    expect(app.platform.named('openLink'), hasLength(1));
    expect(find.textContaining('isn’t a web link'), findsOneWidget);
  });

  group('editor types', () {
    TextField content(WidgetTester tester) =>
        tester.widgetList<TextField>(find.byType(TextField)).elementAt(1);

    testWidgets('a pasted URL becomes a Link unless the user chose a type', (
      tester,
    ) async {
      final app = await Harness.start(tester);
      app.platform.clipboard = 'https://example.com';
      await app.tap('New clip');
      await app.tap('Paste');
      expect(find.text('Link detected'), findsOneWidget);
      await app.tap('Text');
      await app.type(1, 'https://example.com/2');
      await app.tap('Save');
      expect(app.saved.single.itemType, 'note');
    });

    testWidgets('Code turns off capitals, correction and smart quotes', (
      tester,
    ) async {
      final app = await Harness.start(tester);
      await app.tap('New clip');
      expect(content(tester).textCapitalization, TextCapitalization.sentences);
      await app.tap('Code');
      final field = content(tester);
      expect(field.textCapitalization, TextCapitalization.none);
      expect(field.autocorrect, isFalse);
      // The keyboard already on screen must be told too.
      final config = tester.testTextInput.setClientArgs!;
      expect(config['autocorrect'], isFalse);
      expect(config['textCapitalization'], 'TextCapitalization.none');
      expect(field.enableSuggestions, isFalse);
      expect(field.smartQuotesType, SmartQuotesType.disabled);
      expect(field.smartDashesType, SmartDashesType.disabled);
    });

    testWidgets('Paste adds to existing text and explains an empty clipboard', (
      tester,
    ) async {
      final app = await Harness.start(tester);
      await app.tap('New clip');
      await app.type(1, 'before ');
      await app.tap('Paste');
      expect(find.text('There’s no text on the clipboard.'), findsOneWidget);
      app.platform.clipboard = 'after';
      await app.tap('Paste');
      expect(content(tester).controller!.text, 'before after');
    });
  });

  testWidgets('tabs look like indentation in code but are stored as tabs', (
    tester,
  ) async {
    final controller = ClipTextController(text: 'if x:\n\ty\n')
      ..expandTabs = true;
    late TextSpan span;
    await tester.pumpWidget(
      Builder(
        builder: (context) {
          span = controller.buildTextSpan(
            context: context,
            style: const TextStyle(fontSize: 10),
            withComposing: true,
          );
          return const SizedBox();
        },
      ),
    );
    expect(span.toPlainText(), 'if x:\n\ty\n');
    expect((span.children![1] as TextSpan).style!.letterSpacing, 18);
  });

  testWidgets('fields are highlighted without disturbing the keyboard', (
    tester,
  ) async {
    const field = TextStyle(color: Colors.purple);
    final controller = ClipTextController(text: 'Hi {{name}}!')
      ..fieldStyle = field
      ..value = const TextEditingValue(
        text: 'Hi {{name}}!',
        composing: TextRange(start: 5, end: 9),
      );
    late TextSpan span;
    await tester.pumpWidget(
      Builder(
        builder: (context) {
          span = controller.buildTextSpan(
            context: context,
            withComposing: true,
          );
          return const SizedBox();
        },
      ),
    );
    expect(span.toPlainText(), 'Hi {{name}}!');
    final parts = span.children!.cast<TextSpan>();
    expect(parts.map((p) => p.text), ['Hi ', '{{', 'name', '}}', '!']);
    expect(parts[1].style, field);
    expect(parts[2].style!.decoration, TextDecoration.underline);
    expect(parts[2].style!.color, Colors.purple);
  });

  group('duplicates', () {
    testWidgets('can open the existing clip, save separately or cancel', (
      tester,
    ) async {
      final app = await Harness.start(tester, items: [clip(1, 'A', 'same')]);
      await app.tap('New clip');
      await app.type(1, 'same');
      await app.tap('Save');
      expect(find.text('Already saved'), findsOneWidget);
      await app.tap('Cancel');
      expect(app.saved, hasLength(1));
      expect(find.text('New clip'), findsWidgets);
      await app.tap('Save');
      await app.tap('Open existing');
      expect(find.text('Edit clip'), findsOneWidget);
      await app.back();
      await app.tap('New clip');
      await app.type(1, 'same');
      await app.tap('Save');
      await app.tap('Save separately');
      expect(app.saved, hasLength(2));
    });

    testWidgets('editing a clip does not match itself', (tester) async {
      final app = await Harness.start(tester, items: [clip(1, 'A', 'same')]);
      await app.tap('A');
      await app.type(0, 'B');
      await app.tap('Save');
      expect(app.saved.single.title, 'B');
    });
  });

  group('share to Cliply', () {
    testWidgets('a cold start opens a prefilled editor and saves nothing yet', (
      tester,
    ) async {
      final app = await Harness.start(
        tester,
        share: {'text': 'https://example.com', 'subject': 'Example\npage'},
      );
      expect(find.text('Example page'), findsOneWidget);
      expect(find.text('Link detected'), findsOneWidget);
      expect(app.saved, isEmpty);
      await app.tap('Save');
      expect(app.saved.single.itemType, 'link');
      await app.launch();
      expect(find.text('Save'), findsNothing); // Handled once.
    });

    testWidgets('unsaved work is finished before the shared text opens', (
      tester,
    ) async {
      final app = await Harness.start(tester);
      await app.tap('New clip');
      await app.type(1, 'mine');
      await app.platform.share('മലയാളം\nline 2');
      expect(find.text('You have an unsaved clip open'), findsOneWidget);
      await app.tap('Finish first');
      await app.tap('Save');
      expect(find.text('മലയാളം\nline 2'), findsOneWidget);
      await app.tap('Save');
      expect(app.saved.map((i) => i.content), ['mine', 'മലയാളം\nline 2']);
    });

    testWidgets('a restored draft is not lost to a share at launch', (
      tester,
    ) async {
      final app = await Harness.start(
        tester,
        draft: const ClipDraft(
          title: '',
          content: 'my draft',
          type: 'note',
          isPinned: false,
          isFavorite: false,
        ),
        share: {'text': 'shared'},
      );
      expect(find.text('You have an unsaved clip open'), findsOneWidget);
      await app.tap('Finish first');
      expect(find.text('my draft'), findsOneWidget);
    });

    testWidgets('text discarded for a share cannot come back as a draft', (
      tester,
    ) async {
      final app = await Harness.start(tester);
      await app.tap('New clip');
      await app.type(1, 'thrown away');
      await app.platform.share('shared');
      // So that the scheduled save falls due while the editor slides away.
      await tester.enterText(find.byType(EditableText).at(1), 'thrown away!');
      await tester.pump(const Duration(milliseconds: 850));
      await tester.tap(find.text('Discard and open'));
      expect(app.drafts.draft, isNull);
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        expect(app.drafts.draft?.content, isNot(contains('thrown')));
      }
      expect(find.text('shared'), findsOneWidget);
    });

    testWidgets('shared text survives a crash before it is saved', (
      tester,
    ) async {
      final app = await Harness.start(tester);
      await app.platform.share('shared');
      await tester.pump(const Duration(seconds: 1));
      expect(app.saved, isEmpty);
      await app.launch();
      expect(find.text('shared'), findsOneWidget);
    });

    testWidgets('two shares while the app starts are both kept', (
      tester,
    ) async {
      final app = await Harness.start(
        tester,
        share: {'text': 'first'},
        moreShares: [
          {'text': 'second'},
        ],
      );
      await app.tap('Finish first');
      await app.tap('Save');
      await app.tap('Save');
      expect(app.saved.map((i) => i.content), ['first', 'second']);
    });

    testWidgets('repeated shares can replace the open one', (tester) async {
      final app = await Harness.start(tester);
      await app.platform.share('first');
      await app.platform.share('second');
      await app.tap('Discard and open');
      expect(find.text('second'), findsOneWidget);
      expect(find.text('first'), findsNothing);
      await app.tap('Save');
      expect(app.saved.single.content, 'second');
    });

    testWidgets('already saved text is pointed out immediately', (
      tester,
    ) async {
      final app = await Harness.start(tester, items: [clip(1, 'A', 'same')]);
      await app.platform.share('same');
      expect(find.text('Already saved'), findsOneWidget);
      await app.tap('Cancel');
      expect(find.byType(ClipCard), findsOneWidget);
      expect(app.saved, hasLength(1));
    });

    testWidgets('unusable shares explain why', (tester) async {
      final app = await Harness.start(
        tester,
        share: {'error': 'Cliply can save text, but not files.'},
      );
      expect(find.text('Cliply can save text, but not files.'), findsOneWidget);
      expect(app.saved, isEmpty);
    });
  });

  testWidgets('templates: fill in, preview, copy and share; nothing stored', (
    tester,
  ) async {
    const source = 'Hi {{name}}, order {{order_id}}. Bye {{name}}';
    final app = await Harness.start(
      tester,
      items: [clip(1, 'Shipped', source, type: 'template')],
    );
    await app.tap('Use');
    expect(find.byType(TextField), findsNWidgets(2));
    await app.type(0, 'Asha');
    expect(
      find.textContaining(
        'Hi Asha, order Order ID. Bye Asha',
        findRichText: true,
      ),
      findsOneWidget,
    );
    await app.tap('Copy');
    expect(find.textContaining('Not filled in: Order ID'), findsOneWidget);
    await app.tap('Fill in');
    expect(app.platform.clipboard, isNull);
    await app.type(1, '42');
    await app.tap('Copy');
    expect(app.platform.clipboard, 'Hi Asha, order 42. Bye Asha');
    await app.tap('Share');
    expect(app.platform.named('shareText').single.arguments, {
      'text': 'Hi Asha, order 42. Bye Asha',
    });
    expect(app.saved.single.content, source);
    expect(app.box.writes, 0);
    expect(app.prefsBox.isEmpty, isTrue);

    await app.back();
    await app.tapTooltip('More actions');
    await app.tap('Copy original');
    expect(app.platform.clipboard, source);
  });

  testWidgets('templates are opt-in, with an example and field insertion', (
    tester,
  ) async {
    final app = await Harness.start(tester);
    await app.tap('New clip');
    await app.type(1, 'Dear {{name}} ');
    await app.tap('Make it a template');
    await app.tap('Add field');
    await tester.enterText(find.byType(EditableText).last, 'bad!');
    await app.tap('Insert');
    expect(find.textContaining('Use up to'), findsOneWidget);
    await tester.enterText(find.byType(EditableText).last, 'date');
    await app.tap('Insert');
    await app.tap('Save');
    expect(app.saved.single.content, 'Dear {{name}} {{date}}');
    expect(app.saved.single.itemType, 'template');
  });

  testWidgets('leaving a half-filled template asks first, but not once used', (
    tester,
  ) async {
    final app = await Harness.start(
      tester,
      items: [clip(1, 'Reply', 'Hi {{name}}', type: 'template')],
    );
    await app.tap('Use');
    await app.type(0, '   '); // Nothing worth keeping.
    await app.back();
    expect(find.text('Preview'), findsNothing);

    await app.tap('Use');
    expect(find.text('1 field left'), findsOneWidget);
    await app.type(0, 'Asha');
    expect(find.text('Ready to use'), findsOneWidget);
    await app.back();
    expect(find.text('Discard what you filled in?'), findsOneWidget);
    await app.tap('Keep editing');
    expect(find.text('Asha'), findsOneWidget);
    await app.tap('Copy');
    await app.type(0, 'Asha R'); // Changed since it was copied.
    await app.back();
    await app.tap('Keep editing');
    await app.tap('Share');
    await app.back();
    expect(find.text('Preview'), findsNothing);
    expect(app.prefsBox.isEmpty, isTrue);
    expect(app.drafts.draft, isNull);
  });

  testWidgets('shares arriving over a half-filled template do not lose it', (
    tester,
  ) async {
    final app = await Harness.start(
      tester,
      items: [clip(1, 'Reply', 'Hi {{name}}', type: 'template')],
    );
    await app.tap('Use');
    await app.type(0, 'Asha');
    await app.platform.share('first');
    await app.platform.share('second');
    await app.tap('Discard and open');
    await app.tap('Save');
    expect(app.saved.last.content, 'second');
    expect(find.text('Asha'), findsOneWidget);
  });

  testWidgets('Undo after several deletions covers all of them', (
    tester,
  ) async {
    final app = await Harness.start(
      tester,
      items: [clip(1, 'A', 'a'), clip(2, 'B', 'b'), clip(3, 'C', 'c')],
    );
    Future<void> deleteFirst() async {
      await app.tapTooltip('More actions');
      await app.tap('Delete');
      await app.tap('Delete');
    }

    await deleteFirst();
    expect(find.text('Deleted “C”'), findsOneWidget);
    await deleteFirst();
    expect(find.text('Deleted 2 clips'), findsOneWidget);
    await app.tap('Undo all');
    expect(app.saved.map((i) => i.title), unorderedEquals(['A', 'B', 'C']));

    // An expired or used Undo is never carried into the next one.
    await deleteFirst();
    expect(find.text('Deleted “C”'), findsOneWidget);
    await tester.pump(const Duration(seconds: 9));
    await tester.pumpAndSettle();
    await deleteFirst();
    expect(find.text('Deleted “B”'), findsOneWidget);
    await app.tap('Undo');
    expect(app.saved.map((i) => i.title), unorderedEquals(['A', 'B']));
  });

  testWidgets('tapping below the text continues writing at its end', (
    tester,
  ) async {
    final app = await Harness.start(tester, items: [clip(1, 'A', 'text')]);
    await app.tap('A');
    await tester.tapAt(const Offset(400, 480));
    await tester.pumpAndSettle();
    final field = tester.widget<EditableText>(find.byType(EditableText).at(1));
    expect(field.focusNode.hasFocus, isTrue);
    expect(field.controller.selection.baseOffset, 4);
  });

  testWidgets('Android is told the theme on screen', (tester) async {
    final app = await Harness.start(tester);
    Map<Object?, Object?> last() =>
        app.platform.named('applyAppearance').last.arguments as Map;
    expect(last(), containsPair('mode', 'system'));
    expect(last(), containsPair('dark', false));
    await app.tapTooltip('Settings');
    await app.tap('Theme');
    await app.tap('Dark');
    expect(last(), containsPair('mode', 'dark'));
    expect(last(), containsPair('dark', true));
  });

  testWidgets('empty search explains itself and offers a way out', (
    tester,
  ) async {
    final app = await Harness.start(
      tester,
      items: [
        clip(1, 'Alpha', 'a'),
        clip(2, 'B', 'b', type: 'code'),
      ],
    );
    await app.tap('Code');
    await tester.enterText(find.byType(EditableText).first, 'alp');
    await tester.pumpAndSettle();
    expect(find.text('No results for “alp”'), findsOneWidget);
    await app.tap('Search all clips');
    expect(find.text('Results · 1'), findsOneWidget);
    expect(find.text('Alpha'), findsOneWidget);
  });

  testWidgets('theme, layout and sort survive a restart', (tester) async {
    final app = await Harness.start(
      tester,
      items: [clip(1, 'Alpha', 'a'), clip(2, 'Beta', 'b')],
    );
    ThemeMode? mode() =>
        tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode;
    expect(mode(), ThemeMode.system);
    await app.tapTooltip('Show as grid');
    await app.tapTooltip('Sort');
    await app.tap('Name (A–Z)');
    await app.tapTooltip('Settings');
    await app.tap('Theme');
    await app.tap('Dark');
    await app.launch();
    expect(mode(), ThemeMode.dark);
    expect(find.byTooltip('Show as list'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Alpha')).dx,
      lessThan(tester.getTopLeft(find.text('Beta')).dx),
    );
  });

  testWidgets('export then import through Settings', (tester) async {
    final app = await Harness.start(
      tester,
      items: [clip(1, 'A', 'a'), clip(2, 'B', 'b')],
    );
    await app.tapTooltip('Settings');
    await app.tap('Export clips');
    expect(find.textContaining('isn’t encrypted'), findsOneWidget);
    await app.tap('Choose location');
    expect(find.text('Exported 2 clips'), findsOneWidget);
    expect(jsonDecode(utf8.decode(app.platform.exported!)), isMap);

    app.platform.fileToPick = ClipBackup.encode([
      clip(1, 'A', 'a'),
      clip(1, 'C', 'c'),
    ], now: DateTime(2026));
    await tester.scrollUntilVisible(find.text('Import clips'), 100);
    await tester.pumpAndSettle();
    await app.tap('Import clips');
    expect(find.text('Import 1 clip?'), findsOneWidget);
    expect(find.textContaining('1 clip already saved'), findsOneWidget);
    await app.tap('Import');
    expect(app.saved.map((i) => i.title), ['A', 'B', 'C']);

    app.platform.fileToPick = utf8.encode('not json');
    await app.tap('Import clips');
    expect(find.text('Can’t import this file'), findsOneWidget);
    expect(app.saved, hasLength(3));
  });

  testWidgets('a database that cannot open offers retry, not a blank app', (
    tester,
  ) async {
    FakePlatform(tester);
    await tester.pumpWidget(
      CliplyApp(store: null, prefs: AppPrefs(null), platform: PlatformBridge()),
    );
    expect(find.text('Try again'), findsOneWidget);
    expect(find.text('Recover readable clips'), findsOneWidget);
  });

  group('layout', () {
    final items = [
      clip(1, 'A fairly long title that will not fit', 'word ' * 80),
      clip(2, '', 'x' * 200, type: 'code', pinned: true, favorite: true),
      clip(3, 'Link', 'https://example.com/a/long/path', type: 'link'),
      clip(4, 'Reply', 'Hi {{name}} {{date}}', type: 'template'),
    ];
    for (final (name, size, scale) in [
      ('small phone', const Size(320, 568), 1.0),
      ('small phone, 200% text', const Size(320, 640), 2.0),
      ('landscape', const Size(800, 360), 1.0),
      ('landscape, 130% text', const Size(640, 320), 1.3),
      ('tablet', const Size(1200, 800), 1.0),
    ]) {
      testWidgets('nothing overflows: $name', (tester) async {
        tester.view
          ..physicalSize = size
          ..devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearAllTestValues);
        // Any RenderFlex overflow fails the test by itself.
        final app = await Harness.start(tester, items: items);
        await app.tapTooltip('Show as grid');
        await app.tapTooltip('Show as list');
        await tester.drag(find.byType(ClipCard).first, const Offset(-300, 0));
        await tester.pumpAndSettle();
        await app.tapTooltip('Settings');
        await app.back();
        await app.tap('New clip');
        tester.view.viewInsets = FakeViewPadding(bottom: size.height * 0.45);
        await tester.pumpAndSettle();
        await app.type(1, 'Hi {{name}}');
        expect(find.text('Save').hitTestable(), findsOneWidget);
        await tester.ensureVisible(find.text('Make it a template'));
        await tester.pumpAndSettle();
        await app.tap('Make it a template');
        await app.tap('Save');
        tester.view.viewInsets = FakeViewPadding.zero;
        await tester.pumpAndSettle();
        await tester.pump(const Duration(seconds: 3)); // "Clip saved" goes.
        await tester.pumpAndSettle();
        await app.tapTooltip('Show as grid');
        await tester.enterText(find.byType(EditableText).first, 'Reply');
        await tester.pumpAndSettle();
        final use = find.byTooltip('Use template').evaluate().isEmpty
            ? find.text('Use')
            : find.byTooltip('Use template');
        await tester.ensureVisible(use);
        await tester.pumpAndSettle();
        await app.tap(use);
        tester.view.viewInsets = FakeViewPadding(bottom: size.height * 0.45);
        await tester.pumpAndSettle();
        expect(find.text('Copy').hitTestable(), findsOneWidget);
      });
    }
  });

  testWidgets('home meets tap target, label and contrast guidelines', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    for (final theme in ['light', 'dark']) {
      await Harness.start(
        tester,
        prefs: {'theme': theme},
        items: [
          clip(1, 'Text', 'body'),
          clip(2, 'Link', 'https://example.com', type: 'link', favorite: true),
          clip(3, 'Reply', 'Hi {{name}}', type: 'template', pinned: true),
        ],
      );
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      await expectLater(tester, meetsGuideline(textContrastGuideline));
    }
    handle.dispose();
  });

  testWidgets('copying is confirmed once, by Android or by Cliply', (
    tester,
  ) async {
    final app = await Harness.start(tester, items: [clip(1, 'Text', 'body')]);
    app.platform.systemConfirmsCopy = true;
    await app.tap('Copy');
    expect(app.platform.clipboard, 'body');
    expect(find.text('Copied'), findsNothing);

    app.platform.systemConfirmsCopy = false;
    await app.tap('Copy');
    expect(find.text('Copied'), findsOneWidget);
  });

  testWidgets('1,000 clips: only visible cards are built', (tester) async {
    await Harness.start(
      tester,
      items: [for (var i = 1; i <= 1000; i++) clip(i, 'Clip $i', 'text $i')],
    );
    expect(find.text('All clips · 1000'), findsOneWidget);
    expect(find.byType(ClipCard).evaluate().length, lessThan(20));
  });

  group('on a phone', () {
    // The default test font is far wider than the real one.
    setUpAll(() async {
      final bytes = File('assets/fonts/Inter.ttf').readAsBytesSync();
      await (FontLoader(
        'Inter',
      )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
    });

    void usePhone(WidgetTester tester, [Size size = const Size(360, 740)]) {
      tester.view
        ..physicalSize = size
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
    }

    final many = [
      for (var i = 1; i <= 30; i++) clip(i, 'Clip $i', 'text\n\nmore $i'),
    ];

    testWidgets('New clip never covers a card, at any scroll position', (
      tester,
    ) async {
      usePhone(tester);
      await Harness.start(tester, items: many);
      final list = tester.getRect(find.byType(CustomScrollView));
      final create = tester.getRect(
        find.ancestor(
          of: find.text('New clip'),
          matching: find.byWidgetPredicate((w) => w is FilledButton),
        ),
      );
      expect(create.top, greaterThanOrEqualTo(list.bottom));
      // It gives its space to the results while the keyboard is open.
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pumpAndSettle();
      expect(find.text('New clip'), findsNothing);
      tester.view.viewInsets = FakeViewPadding.zero;
      await tester.pumpAndSettle();
      expect(find.text('New clip').hitTestable(), findsOneWidget);
    });

    testWidgets('Next reaches every template field, even one out of view', (
      tester,
    ) async {
      usePhone(tester);
      final app = await Harness.start(
        tester,
        items: [
          clip(1, 'Booking', '{{a}} {{b}} {{c}} {{d}} {{e}}', type: 'template'),
        ],
      );
      await app.tap('Use');
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pumpAndSettle();
      for (final value in ['1', '2', '3', '4', '5']) {
        // Types into whichever field has the keyboard, as a person would.
        tester.testTextInput.enterText(value);
        await tester.pump();
        if (value == '5') break;
        await tester.testTextInput.receiveAction(TextInputAction.next);
        await tester.pumpAndSettle();
      }
      final fields = tester.widgetList<TextField>(find.byType(TextField));
      expect(
        [for (final field in fields) field.controller!.text],
        ['1', '2', '3', '4', '5'],
      );
    });

    testWidgets('every filter is visible or named in the menu', (tester) async {
      usePhone(tester);
      final app = await Harness.start(
        tester,
        items: [
          clip(1, 'Words', 'a'),
          clip(2, 'Script', 'b', type: 'code'),
          clip(3, 'Reply', 'Hi {{name}}', type: 'template'),
        ],
      );
      await app.tap('Templates');
      expect(find.byType(ClipCard), findsOneWidget);
      await app.tapTooltip('More filters');
      expect(find.text('Text'), findsOneWidget);
      expect(find.text('Recent'), findsOneWidget);
      await app.tap('Code');
      expect(find.text('Script'), findsOneWidget);
      expect(find.byType(ClipCard), findsOneWidget);
      expect(find.text('More'), findsNothing); // The button now says "Code".
      await app.tap('All');
      expect(find.byType(ClipCard), findsNWidgets(3));
    });

    testWidgets('Templates stays visible on the smallest phones', (
      tester,
    ) async {
      usePhone(tester, const Size(320, 568));
      await Harness.start(tester, items: many);
      expect(find.text('Templates').hitTestable(), findsOneWidget);
      expect(find.text('More').hitTestable(), findsOneWidget);
    });

    testWidgets('Paste starts a clip without saving it', (tester) async {
      usePhone(tester);
      final app = await Harness.start(tester, items: [clip(1, 'A', 'a')]);
      app.platform.clipboard = 'https://example.com';
      await app.tap('Paste');
      expect(find.text('Link detected'), findsOneWidget);
      expect(app.saved, hasLength(1));
    });

    testWidgets('grid uses one column when two would be too narrow', (
      tester,
    ) async {
      usePhone(tester);
      final app = await Harness.start(
        tester,
        items: many,
        prefs: {'grid': true},
      );
      expect(find.byType(SliverGrid), findsOneWidget);
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      await tester.pumpAndSettle();
      expect(find.byType(SliverGrid), findsNothing);
      expect(find.byTooltip('Show as list'), findsOneWidget); // Still chosen.
      expect(app.prefsBox.get('grid'), isTrue);
    });

    for (final width in [320.0, 360.0, 411.0]) {
      testWidgets('editor buttons are not cut off at ${width.round()} dp', (
        tester,
      ) async {
        usePhone(tester, Size(width, 740));
        final app = await Harness.start(
          tester,
          items: [clip(1, 'R', 'Hi {{name}}, ${'text ' * 30}')],
        );
        await app.tap('R');
        await app.tap('Template');
        final share = find.byTooltip('Share text');
        final room = tester.getRect(
          find.ancestor(of: share, matching: find.byType(Scrollable)).first,
        );
        expect(tester.getRect(share).right, lessThanOrEqualTo(room.right));
      });
    }

    testWidgets('template fields keep the focus when the keyboard opens', (
      tester,
    ) async {
      usePhone(tester, const Size(360, 600));
      final app = await Harness.start(
        tester,
        items: [clip(1, 'R', 'Hi {{name}} {{date}}', type: 'template')],
      );
      await app.tap('Use');
      tester.view.viewInsets = const FakeViewPadding(bottom: 280);
      await tester.pumpAndSettle();
      await tester.showKeyboard(find.byType(EditableText).first);
      await app.type(0, 'Asha');
      final field = tester.widget<EditableText>(
        find.byType(EditableText).first,
      );
      expect(field.focusNode.hasFocus, isTrue);
      expect(find.text('Copy').hitTestable(), findsOneWidget);
    });

    testWidgets('a landscape phone with its keyboard open shows the field', (
      tester,
    ) async {
      usePhone(tester, const Size(890, 411));
      final app = await Harness.start(
        tester,
        items: [clip(1, 'R', 'Hi {{name}} {{date}}', type: 'template')],
      );
      await app.tap('Use');
      tester.view.viewInsets = const FakeViewPadding(bottom: 230);
      await tester.pumpAndSettle();
      for (final (index, label) in ['Name', 'Date'].indexed) {
        await tester.showKeyboard(find.byType(EditableText).at(index));
        await app.type(index, 'Asha');
        final field = tester.getRect(find.byType(EditableText).at(index));
        final name = tester.getRect(find.text(label).first);
        expect(name.top, greaterThanOrEqualTo(56), reason: '$label label');
        expect(field.bottom, lessThanOrEqualTo(411 - 230), reason: label);
      }
      expect(find.text('Copy').hitTestable(), findsOneWidget);
      expect(find.text('Share').hitTestable(), findsOneWidget);
    });
  });
}
