import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cliply/vault/vault_api.dart';
import 'package:cliply/widgets/bottom_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';
import 'vault_support.dart';

const master = FakeVault.master;
const dots = '••••••••••';

/// What scrolls the page, not a text field's own sideways scrolling.
final page = find.byWidgetPredicate(
  (widget) =>
      widget is Scrollable && widget.axisDirection == AxisDirection.down,
);

extension on Harness {
  Future<void> open() => tapTooltip('Private Vault');

  Future<void> enter(int index, String text) async {
    final target = find.byType(EditableText).hitTestable().at(index);
    await tester.enterText(target, text);
    await tester.pumpAndSettle();
  }

  Future<void> unlock() async {
    await enter(0, master);
    await tap('Unlock');
  }

  Future<void> see(String text) async {
    await tester.scrollUntilVisible(find.text(text), 80, scrollable: page.last);
    await tester.pumpAndSettle();
  }

  bool get showsVault => find.text('Harbor Mail').evaluate().isNotEmpty;
}

Future<Harness> start(
  WidgetTester tester, {
  bool open = false,
  void Function(FakeVault vault)? vault,
  bool clips = false,
}) async {
  final app = await Harness.start(
    tester,
    items: clips
        ? [
            clip(1, 'Locker', '31-7-22'),
            clip(2, 'Other', 'stays'),
            clip(3, 'Reply', 'Hi {{name}}', type: 'template'),
          ]
        : const [],
    vault: (fake) {
      fake
        ..setUp()
        ..addExamples();
      vault?.call(fake);
    },
  );
  if (open) {
    await app.open();
    await app.unlock();
  }
  return app;
}

void main() {
  group('ways in', () {
    testWidgets('nothing in the vault runs until it is opened', (tester) async {
      final app = await start(tester, clips: true);
      await app.tapTooltip('Settings');
      await app.back();
      expect(app.vault.calls, isEmpty);
    });

    testWidgets('the home button can be hidden; Settings always works', (
      tester,
    ) async {
      final app = await start(tester);
      await app.tapTooltip('Settings');
      await app.tap('Show on home screen');
      await app.back();
      expect(find.byTooltip('Private Vault'), findsNothing);
      await app.tapTooltip('Settings');
      await app.tap(find.widgetWithText(ListTile, 'Private Vault'));
      expect(find.text('Vault is locked'), findsOneWidget);
      await app.back();
      expect(find.text('Show on home screen'), findsOneWidget);
    });

    testWidgets('the screen is protected first and released last', (
      tester,
    ) async {
      final app = await start(tester, open: true);
      expect(app.vault.calls.first.method, 'enter');
      await app.back();
      expect(find.byTooltip('Settings'), findsOneWidget);
      expect(app.vault.calls.last.method, 'leave');
      expect(app.vault.unlocked, isFalse);
    });
  });

  group('setting up', () {
    testWidgets('needs a good password, typed twice, and the warning', (
      tester,
    ) async {
      final app = await Harness.start(tester);
      await app.open();
      expect(find.text('No one can reset it for you'), findsOneWidget);
      await app.tap('Set up vault');
      bool enabled() => tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Create vault'),
          )
          .enabled;
      await app.enter(0, 'too short');
      expect(find.text('9 of at least 15 characters.'), findsOneWidget);
      await app.enter(0, 'password12345678');
      expect(find.textContaining('lists of common passwords'), findsOneWidget);
      await app.enter(0, master);
      await app.enter(1, 'copper lantern x');
      expect(find.text('This doesn’t match the first one.'), findsOneWidget);
      await app.tap(find.byType(Checkbox));
      expect(enabled(), isFalse);
      await app.enter(1, master);
      expect(enabled(), isTrue);
      await app.tap(find.byType(Checkbox));
      expect(enabled(), isFalse);
      await app.tap(find.byType(Checkbox));
      await app.tap('Create vault');
      expect(app.vault.password, master);
      expect(find.text('Nothing in your vault yet'), findsOneWidget);
    });

    testWidgets('offers biometrics once, only where they can be trusted', (
      tester,
    ) async {
      final app = await Harness.start(
        tester,
        vault: (vault) => vault.biometricKind = 'fingerprint',
      );
      await app.open();
      await app.tap('Set up vault');
      await app.enter(0, master);
      await app.enter(1, master);
      await app.tap(find.byType(Checkbox));
      await app.tap('Create vault');
      expect(find.text('Unlock with your fingerprint?'), findsOneWidget);
      await app.tap('Turn on');
      expect(app.vault.biometrics, isTrue);
      expect(find.text('Nothing in your vault yet'), findsOneWidget);
    });

    testWidgets('leaving clears what was typed', (tester) async {
      final app = await Harness.start(tester);
      await app.open();
      await app.tap('Set up vault');
      await app.enter(0, master);
      await app.vault.leaveApp();
      expect(find.byType(EditableText), findsNothing);
      expect(find.text('Set up vault'), findsOneWidget);
    });
  });

  group('unlocking', () {
    testWidgets('a wrong password is cleared and explained', (tester) async {
      final app = await start(tester);
      await app.open();
      expect(app.showsVault, isFalse);
      await app.enter(0, 'wrong');
      await app.tap('Unlock');
      expect(find.text('That password didn’t open the vault.'), findsOneWidget);
      expect(
        tester.widget<EditableText>(find.byType(EditableText)).controller.text,
        isEmpty,
      );
      await app.unlock();
      expect(app.showsVault, isTrue);
    });

    testWidgets('keyboards are told that a hidden password is a password', (
      tester,
    ) async {
      final app = await start(tester);
      await app.open();
      EditableText field() => tester.widget(find.byType(EditableText));
      // Together with `obscureText`, "visiblePassword" would win on Android.
      expect(field().obscureText, isTrue);
      expect(field().keyboardType, TextInputType.text);
      await app.tapTooltip('Show master password');
      expect(field().obscureText, isFalse);
      expect(field().keyboardType, TextInputType.visiblePassword);
    });

    testWidgets('waiting counts down and then allows another try', (
      tester,
    ) async {
      final app = await start(tester, vault: (vault) => vault.waitMs = 30000);
      await app.open();
      expect(find.textContaining('Try again in 0:'), findsOneWidget);
      expect(find.textContaining('Your items are safe'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 2));
    });

    testWidgets('the prompt appears once by itself and never loops', (
      tester,
    ) async {
      final app = await start(
        tester,
        vault: (vault) => vault
          ..biometricKind = 'fingerprint'
          ..biometrics = true
          ..biometricFailure = 'cancelled',
      );
      await app.open();
      expect(app.vault.named('unlockWithBiometrics'), hasLength(1));
      expect(find.text('Vault is locked'), findsOneWidget);
      expect(find.byType(EditableText), findsOneWidget);
      await app.tap('Use fingerprint');
      expect(app.vault.named('unlockWithBiometrics'), hasLength(2));
      app.vault.biometricFailure = null;
      await app.tap('Use fingerprint');
      expect(app.showsVault, isTrue);
      // Locking by hand doesn't bring the prompt straight back.
      await app.tap('Lock');
      expect(app.vault.named('unlockWithBiometrics'), hasLength(3));
    });

    testWidgets('changed fingerprints and the 14-day rule are explained', (
      tester,
    ) async {
      final app = await start(
        tester,
        vault: (vault) => vault
          ..biometricKind = 'fingerprint'
          ..biometrics = true
          ..biometricFailure = 'invalidated',
      );
      await app.open();
      expect(find.textContaining('Android cancelled quick'), findsOneWidget);
      expect(find.text('Use fingerprint'), findsNothing);
      await app.back();
      app.vault
        ..biometrics = true
        ..biometricsReset = false
        ..passwordDue = true;
      await app.open();
      expect(find.textContaining('every 14 days'), findsOneWidget);
      expect(app.vault.named('unlockWithBiometrics'), hasLength(1));
    });

    testWidgets('a damaged file is not reported as a wrong password', (
      tester,
    ) async {
      final app = await start(tester, vault: (v) => v.problem = 'damaged');
      await app.open();
      expect(find.textContaining('isn’t about your password'), findsOneWidget);
      expect(find.text('Recover from a vault backup'), findsOneWidget);
      expect(app.vault.named('destroy'), isEmpty);
    });
  });

  group('locking', () {
    testWidgets('leaves nothing behind, wherever the person was', (
      tester,
    ) async {
      final app = await start(tester, open: true);
      Future<void> check() async {
        await app.vault.leaveApp(cover: 7);
        expect(find.text('Vault is locked'), findsOneWidget);
        expect(app.showsVault, isFalse);
        expect(find.byType(Dialog), findsNothing);
        expect(find.byType(BottomSheet), findsNothing);
        expect(app.vault.named('uncover').last.arguments, {'cover': 7});
        await app.unlock();
      }

      await check();
      await app.tap('Harbor Mail');
      await check();
      await app.tap('Harbor Mail');
      await app.tapTooltip('Delete');
      expect(find.textContaining('can’t be undone'), findsOneWidget);
      await check();
      await app.tap('New item');
      await check();
      await app.tapTooltip('Vault settings');
      await app.tap('Change master password');
      await app.enter(0, master);
      await check();
    });

    testWidgets('happens in one frame, without an animation', (tester) async {
      final app = await start(tester, open: true);
      await app.tap('Harbor Mail');
      app.vault.unlocked = false;
      await app.vault.send('locked', {'reason': 'left', 'cover': 1});
      await tester.pump();
      expect(find.text('Harbor Mail', skipOffstage: false), findsNothing);
      expect(find.text('sam.rivera@example.com'), findsNothing);
      await tester.pumpAndSettle();
    });

    testWidgets('shared text closes the vault before the editor opens', (
      tester,
    ) async {
      final app = await start(tester, open: true);
      await app.vault.leaveApp();
      await app.platform.share('from another app');
      expect(find.text('from another app'), findsOneWidget);
      expect(find.text('Vault is locked', skipOffstage: false), findsNothing);
      expect(app.vault.protected, isFalse);
      await app.tap('Save');
      expect(app.saved.single.content, 'from another app');
    });
  });

  group('items', () {
    testWidgets('the list names what it copies and never shows secrets', (
      tester,
    ) async {
      final app = await start(tester, open: true);
      expect(find.text('Copy password'), findsNWidgets(2));
      expect(find.text('Copy text'), findsOneWidget);
      expect(find.text('sam.rivera@example.com'), findsOneWidget);
      expect(find.textContaining('Teal'), findsNothing);
      expect(find.text('31-7-22'), findsNothing);
      await app.tap(find.text('Copy password').first);
      expect(app.vault.copied, 'Teal-Kite-Orbit-52');
      expect(app.platform.clipboard, isNull); // Never through Flutter.
      expect(find.text('Copied'), findsOneWidget);
      expect(find.text('Clears in 30 s while Cliply is open'), findsOneWidget);
      await app.tap('Clear now');
      expect(find.text('Clipboard cleared'), findsOneWidget);
      expect(find.text('Clear now'), findsNothing);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('usernames can be hidden in the list', (tester) async {
      final app = await start(
        tester,
        open: true,
        vault: (vault) => vault.settings['hideDetails'] = true,
      );
      expect(app.showsVault, isTrue);
      expect(find.text('sam.rivera@example.com'), findsNothing);
      expect(find.text('Northwind-Guest'), findsNothing);
    });

    testWidgets('search covers titles and usernames, not secrets', (
      tester,
    ) async {
      final app = await start(tester, open: true);
      await app.enter(0, 'northwind');
      expect(find.text('1 result'), findsOneWidget);
      expect(find.text('Studio Wi-Fi'), findsOneWidget);
      await app.enter(0, 'Teal-Kite');
      expect(find.text('No results'), findsOneWidget);
    });

    testWidgets('hold to see: shown while held, hidden on release', (
      tester,
    ) async {
      final app = await start(tester, open: true);
      await app.tap('Harbor Mail');
      expect(find.text(dots), findsNWidgets(2));
      final eye = find.bySemanticsLabel('Show password for 10 seconds');
      final finger = await tester.startGesture(tester.getCenter(eye));
      await tester.pumpAndSettle();
      expect(find.text('Teal-Kite-Orbit-52'), findsOneWidget);
      await finger.up();
      await tester.pump();
      expect(find.text('Teal-Kite-Orbit-52'), findsNothing);

      // Interrupted, moved away, or covered by something: hidden too.
      final second = await tester.startGesture(tester.getCenter(eye));
      await tester.pumpAndSettle();
      await second.cancel();
      await tester.pump();
      expect(find.text('Teal-Kite-Orbit-52'), findsNothing);
      final third = await tester.startGesture(tester.getCenter(eye));
      await tester.pumpAndSettle();
      await third.moveBy(const Offset(-200, 0));
      await tester.pump();
      expect(find.text('Teal-Kite-Orbit-52'), findsNothing);
      await third.up();
      final fourth = await tester.startGesture(tester.getCenter(eye));
      await tester.pumpAndSettle();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(find.text('Teal-Kite-Orbit-52'), findsNothing);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await fourth.up();
      await tester.pumpAndSettle();
    });

    testWidgets('a value that arrives after release is never shown', (
      tester,
    ) async {
      final app = await start(tester, open: true);
      await app.tap('Harbor Mail');
      final eye = find.bySemanticsLabel('Show password for 10 seconds');
      final finger = await tester.startGesture(tester.getCenter(eye));
      await finger.up(); // Before the answer.
      await tester.pumpAndSettle();
      expect(app.vault.named('reveal'), hasLength(1));
      expect(find.text('Teal-Kite-Orbit-52'), findsNothing);
    });

    testWidgets('tap to show lasts ten seconds, also with a screen reader', (
      tester,
    ) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(accessibleNavigation: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      final app = await start(tester, open: true);
      await app.tap('Harbor Mail');
      expect(find.textContaining('Use headphones'), findsOneWidget);
      await app.tapTooltip('Show password');
      expect(find.text('Teal-Kite-Orbit-52'), findsOneWidget);
      // Read on its own, without the username in the row above.
      expect(
        find.bySemanticsLabel('Password\nTeal-Kite-Orbit-52'),
        findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 9));
      expect(find.text('Teal-Kite-Orbit-52'), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Teal-Kite-Orbit-52'), findsNothing);
    });

    testWidgets('copy and lock closes at once and says what happens next', (
      tester,
    ) async {
      final app = await start(tester, open: true);
      await app.tap('Harbor Mail');
      await app.tap('Copy password and lock');
      expect(find.text('Vault is locked'), findsOneWidget);
      expect(find.text('Password copied and vault locked.'), findsOneWidget);
      expect(find.textContaining('when you come back'), findsOneWidget);
      expect(tester.testTextInput.isVisible, isFalse);
      expect(app.vault.copied, 'Teal-Kite-Orbit-52');
    });

    testWidgets('creates with a generated password, edits and deletes', (
      tester,
    ) async {
      final app = await start(tester, open: true);
      await app.tap('New item');
      await app.tap(find.text('Login').last);
      await app.tap('Save');
      expect(find.textContaining('Add a title'), findsOneWidget);
      await app.enter(0, 'Paper Lantern Shop');
      await app.tapTooltip('Generate password');
      expect(find.text('mV7-tqRe-94xk-Lup2aa'), findsOneWidget);
      await app.tap('Use password');
      await app.tap('Save');
      expect(app.vault.items.values.last.$2, {
        'title': 'Paper Lantern Shop',
        'password': 'mV7-tqRe-94xk-Lup2aa',
      });
      expect(app.platform.clipboard, isNull);

      await app.see('Paper Lantern Shop');
      await app.tap('Paper Lantern Shop');
      await app.tapTooltip('Edit');
      await app.enter(1, 'northwind-orders');
      await app.tap('Save');
      expect(find.text('northwind-orders'), findsOneWidget);
      await app.tapTooltip('Delete');
      await app.tap('Delete');
      expect(app.vault.items, hasLength(3));
      expect(find.text('Undo'), findsNothing);
    });

    testWidgets('unsaved changes survive locking, but only behind the lock', (
      tester,
    ) async {
      final app = await start(tester, open: true);
      await app.tap('New item');
      await app.tap(find.text('Private text').last);
      await app.enter(0, 'Alarm panel');
      await app.enter(1, 'code 4471');
      await app.vault.leaveApp();
      expect(find.text('Alarm panel'), findsNothing);
      expect(app.drafts.draft, isNull); // Never the normal draft.
      await app.unlock();
      expect(find.text('Alarm panel'), findsOneWidget);
      expect(find.text('Restored your unsaved changes'), findsOneWidget);
      await app.back();
      await app.tap('Discard');
      expect(app.vault.draft, isNull);
      expect(app.showsVault, isTrue);
    });

    testWidgets(
      'every change reaches the vault at once, and nothing after Save',
      (tester) async {
        final app = await start(tester, open: true);
        await app.tap('New item');
        await app.tap(find.text('Private text').last);
        final field = find.byType(EditableText).hitTestable();
        await tester.enterText(field.at(0), 'Alarm panel');
        await tester.enterText(field.at(1), 'code 4471');
        // No time passes here: Home may be next.
        expect(app.vault.draft!['fields'], {
          'title': utf8.encode('Alarm panel'),
          'text': utf8.encode('code 4471'),
        });
        await tester.enterText(field.at(1), 'code 4472');
        await app.tap('Save');
        expect(app.vault.items.values.last.$2['text'], 'code 4472');
        await tester.pump(const Duration(seconds: 1));
        expect(app.vault.draft, isNull);
        expect(app.vault.calls.last.method, isNot('saveDraft'));
      },
    );

    testWidgets('says so when unsaved changes can’t be kept', (tester) async {
      final app = await start(tester, open: true);
      app.vault.saveDraftFails = true;
      await app.tap('New item');
      await app.tap(find.text('Private text').last);
      await app.enter(0, 'Alarm panel');
      expect(find.textContaining('couldn’t be kept'), findsOneWidget);
      app.vault.saveDraftFails = false;
      await app.enter(0, 'Alarm panel 2');
      expect(find.textContaining('couldn’t be kept'), findsNothing);
      expect(app.vault.draft, isNotNull);
    });

    testWidgets('never says that the clipboard was cleared when it wasn’t', (
      tester,
    ) async {
      final app = await start(tester, open: true);
      await app.tap('Harbor Mail');
      await app.tapTooltip('Copy password');
      for (final (outcome, text) in [
        ('unknown', 'may still be there'),
        ('failed', 'is still there'),
        ('none', 'No copy is waiting'),
        ('replaced', 'already gone'),
        ('cleared', 'Clipboard cleared'),
      ]) {
        app.vault.clearOutcome = outcome;
        if (find.text('Clear now').evaluate().isEmpty) {
          await app.tapTooltip('Copy password');
        }
        await app.tap('Clear now');
        expect(find.textContaining(text), findsOneWidget, reason: outcome);
        expect(
          find.text('Clear now'),
          outcome == 'unknown' || outcome == 'failed'
              ? findsOneWidget
              : findsNothing,
        );
        ScaffoldMessenger.of(
          tester.element(find.byType(Scaffold).last),
        ).clearSnackBars();
        await tester.pumpAndSettle();
      }
      await app.tapTooltip('Copy password');
      // The strip counts with a real clock, so the time is set from outside.
      await app.vault.send('clip', {'left': -1000, 'total': 30000});
      await tester.pump();
      expect(find.text('Clearing the clipboard…'), findsOneWidget);
      await app.vault.send('clip', {'left': -4000, 'total': 30000});
      await tester.pump();
      expect(find.textContaining('Not cleared'), findsOneWidget);
    });

    testWidgets('settings say when a copy is cleared, or that it never is', (
      tester,
    ) async {
      final app = await start(tester, open: true);
      await app.tapTooltip('Vault settings');
      expect(
        find.text('After 30 seconds, or when you come back to Cliply'),
        findsOneWidget,
      );
      await app.tap('Clear copied secrets');
      expect(find.textContaining('isn’t guaranteed'), findsOneWidget);
      await app.tap('Never');
      await app.enter(0, master);
      await app.tap('Change');
      expect(find.text('Never'), findsOneWidget);
      expect(find.textContaining('when you come back'), findsNothing);
    });

    testWidgets('a draft that can’t be removed is not said to be discarded', (
      tester,
    ) async {
      final app = await start(tester, open: true);
      await app.tap('New item');
      await app.tap(find.text('Private text').last);
      await app.enter(0, 'Alarm panel');
      app.vault.dropDraftFails = true;
      await app.back();
      await app.tap('Discard');
      expect(find.text('Alarm panel'), findsOneWidget);
      expect(find.textContaining('went wrong'), findsOneWidget);
      app.vault.dropDraftFails = false;
      await app.back();
      await app.tap('Discard');
      expect(app.showsVault, isTrue);
      expect(app.vault.draft, isNull);
    });

    testWidgets('the search field offers no way to copy or share', (
      tester,
    ) async {
      final app = await start(tester, open: true);
      await app.enter(0, 'harbor');
      final state = tester.state<EditableTextState>(find.byType(EditableText));
      state.updateEditingValue(
        const TextEditingValue(
          text: 'harbor',
          selection: TextSelection(baseOffset: 0, extentOffset: 6),
        ),
      );
      await tester.pump();
      state.showToolbar();
      await tester.pumpAndSettle();
      for (final action in ['Copy', 'Cut', 'Share', 'Look Up']) {
        expect(find.text(action), findsNothing);
      }
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      expect(app.platform.clipboard, isNull);
    });

    testWidgets('a list made again after damage says so', (tester) async {
      await start(tester, open: true, vault: (vault) => vault.rebuilt = true);
      expect(find.textContaining('made this list again'), findsOneWidget);
    });

    testWidgets('fields keep to themselves', (tester) async {
      final app = await start(tester, open: true);
      await app.tap('New item');
      await app.tap(find.text('Login').last);
      for (final text in tester.widgetList<EditableText>(
        find.byType(EditableText),
      )) {
        expect(text.enableSuggestions, isFalse);
        expect(text.autocorrect, isFalse);
        expect(text.enableIMEPersonalizedLearning, isFalse);
        expect(text.autofillHints, isNull);
      }
      await app.enter(0, 'secret words');
      final state = tester.state<EditableTextState>(
        find.byType(EditableText).first,
      );
      state.updateEditingValue(
        const TextEditingValue(
          text: 'secret words',
          selection: TextSelection(baseOffset: 0, extentOffset: 6),
        ),
      );
      await tester.pump();
      state.showToolbar();
      await tester.pumpAndSettle();
      for (final action in ['Copy', 'Cut', 'Share', 'Look Up']) {
        expect(find.text(action), findsNothing);
      }
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      expect(app.platform.clipboard, isNull);
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('unreadable items are reported and never removed by itself', (
      tester,
    ) async {
      final app = await start(tester, open: true, vault: (v) => v.damaged = 2);
      expect(find.textContaining('2 items can’t be read'), findsOneWidget);
      expect(app.vault.named('deleteDamaged'), isEmpty);
      await app.tap('Remove');
      await app.tap('Cancel');
      expect(app.vault.named('deleteDamaged'), isEmpty);
    });
  });

  group('settings', () {
    testWidgets('weaker choices ask for the master password', (tester) async {
      final app = await start(tester, open: true);
      await app.tapTooltip('Vault settings');
      await app.tap('Lock when inactive');
      await app.tap('After 30 seconds');
      expect(app.vault.settings['autoLock'], 30);
      await app.tap('Lock when inactive');
      await app.tap('After 5 minutes');
      await app.enter(0, 'not it');
      await app.tap('Change');
      expect(find.textContaining('didn’t open'), findsOneWidget);
      expect(app.vault.settings['autoLock'], 30);
      await app.enter(0, master);
      await app.tap('Change');
      expect(app.vault.settings['autoLock'], 300);
    });

    testWidgets('undoing a protection asks for the master password too', (
      tester,
    ) async {
      final app = await start(tester, open: true);
      await app.tapTooltip('Vault settings');
      await app.tap('Lock after copying');
      expect(app.vault.settings['lockAfterCopy'], isTrue);
      await app.tap('Lock after copying');
      expect(find.text('Confirm it’s you'), findsOneWidget);
      expect(app.vault.settings['lockAfterCopy'], isTrue);
      await app.enter(0, master);
      await app.tap('Change');
      expect(app.vault.settings['lockAfterCopy'], isFalse);
    });

    testWidgets('a password change can’t be left before its outcome is known', (
      tester,
    ) async {
      final app = await start(tester, open: true);
      app.vault.changing = Completer();
      await app.tapTooltip('Vault settings');
      await app.tap('Change master password');
      await app.enter(0, master);
      await app.enter(1, FakeVault.backupPassword);
      await app.enter(2, FakeVault.backupPassword);
      await tester.tap(find.text('Change password'));
      await tester.pump();
      await tester.tap(find.byType(BackButton));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Current master password'), findsOneWidget);
      app.vault.changing!.complete();
      await tester.pumpAndSettle();
      expect(find.text('Master password changed'), findsOneWidget);
      expect(find.text('Vault settings'), findsOneWidget);
    });

    testWidgets('turning biometrics on asks for the master password', (
      tester,
    ) async {
      final app = await start(
        tester,
        open: true,
        vault: (vault) => vault.biometricKind = 'biometrics',
      );
      await app.tapTooltip('Vault settings');
      await app.tap('Unlock with biometrics');
      await app.enter(0, master);
      await app.tap('Continue');
      expect(app.vault.biometrics, isTrue);
    });

    testWidgets('deleting the vault needs a typed confirmation', (
      tester,
    ) async {
      final app = await start(tester, clips: true);
      await app.open();
      await app.tap('Forgot password?');
      await app.tap('Delete the vault');
      await app.tap(find.widgetWithText(FilledButton, 'Delete vault'));
      expect(app.vault.password, isNotNull);
      await app.enter(0, 'delete');
      await app.tap(find.widgetWithText(FilledButton, 'Delete vault'));
      expect(app.vault.password, isNull);
      expect(find.text('The vault was deleted.'), findsOneWidget);
      expect(app.saved, hasLength(3));
    });
  });

  group('backup', () {
    final plan = {
      'created': DateTime(2026, 12, 8).millisecondsSinceEpoch,
      'total': 7,
      'added': 3,
      'identical': 4,
      'conflicts': 1,
    };

    testWidgets('asks for the master password and reports after checking', (
      tester,
    ) async {
      final app = await start(tester, open: true);
      await app.tapTooltip('Vault settings');
      await app.see('Encrypted backup');
      await app.tap('Encrypted backup');
      await app.tap('Create backup');
      await app.enter(0, master);
      await app.enter(1, FakeVault.backupPassword);
      await app.enter(2, FakeVault.backupPassword);
      await app.tap('Choose location');
      expect(find.textContaining('Backup saved and checked'), findsOneWidget);
      expect(find.text('Vault is locked'), findsOneWidget);
    });

    testWidgets('a cancelled backup never claims success', (tester) async {
      final app = await start(
        tester,
        open: true,
        vault: (vault) => vault.saveCancelled = true,
      );
      await app.tapTooltip('Vault settings');
      await app.see('Encrypted backup');
      await app.tap('Encrypted backup');
      await app.tap('Create backup');
      await app.enter(0, master);
      await app.enter(1, FakeVault.backupPassword);
      await app.enter(2, FakeVault.backupPassword);
      await app.tap('Choose location');
      expect(find.text('No backup was saved.'), findsOneWidget);
      expect(find.byIcon(Icons.check_circle_outline_rounded), findsNothing);
    });

    testWidgets('merging continues after unlocking and asks first', (
      tester,
    ) async {
      final app = await start(
        tester,
        open: true,
        vault: (vault) => vault.backupPlan = plan,
      );
      await app.tapTooltip('Vault settings');
      await app.see('Encrypted backup');
      await app.tap('Encrypted backup');
      await app.tap('Add items from a backup');
      expect(find.textContaining('Unlock to continue'), findsOneWidget);
      await app.unlock();
      await app.enter(0, 'wrong');
      await app.tap('Open backup');
      expect(find.textContaining('Your vault hasn’t changed'), findsOneWidget);
      await app.enter(0, FakeVault.backupPassword);
      await app.tap('Open backup');
      expect(find.text('Add 3 items?'), findsOneWidget);
      expect(find.textContaining('both versions will be kept'), findsOneWidget);
      expect(app.vault.named('mergeBackup'), isEmpty);
      await app.tap('Add');
      expect(app.vault.items, hasLength(4));
      expect(app.showsVault, isTrue);
    });

    testWidgets('replacing is confirmed only after the backup was checked', (
      tester,
    ) async {
      final app = await start(tester, vault: (v) => v.backupPlan = plan);
      await app.open();
      await app.tap('Forgot password?');
      await app.tap('Recover from a vault backup');
      await app.enter(0, FakeVault.backupPassword);
      await app.tap('Open backup');
      expect(app.vault.items, hasLength(3));
      expect(
        find.textContaining('is complete and has 7 items'),
        findsOneWidget,
      );
      const fresh = 'a brand new password here';
      await app.enter(0, fresh);
      await app.enter(1, fresh);
      expect(app.vault.password, master);
      await app.tap(find.widgetWithText(FilledButton, 'Replace vault'));
      expect(app.vault.password, master); // Not confirmed yet.
      await app.see('Type REPLACE to confirm');
      await tester.enterText(find.byType(EditableText).last, 'REPLACE');
      await tester.pumpAndSettle();
      await app.tap(find.widgetWithText(FilledButton, 'Replace vault'));
      expect(app.vault.password, fresh);
      expect(find.text('From backup'), findsOneWidget);
    });
  });

  group('normal clips', () {
    testWidgets('moving saves in the vault first, then removes the clip', (
      tester,
    ) async {
      final app = await start(tester, clips: true);
      await app.tap(find.byTooltip('More actions').at(1));
      expect(find.text('Move to vault'), findsOneWidget);
      await app.tapAt('Locker');
      await app.moveToVault('Locker');
      expect(find.textContaining('Unlock to move your clip'), findsOneWidget);
      await app.unlock();
      expect(app.saved, hasLength(3));
      await app.tap('Move');
      expect(app.vault.items.values.last.$2, {
        'title': 'Locker',
        'text': '31-7-22',
      });
      expect(app.saved.map((c) => c.title), ['Other', 'Reply']);
      expect(app.box.compactions, 1);
      await app.back();
      expect(find.text('Undo'), findsNothing);
      expect(find.text('Locker'), findsNothing);
    });

    testWidgets('going back from a move cancels it for good', (tester) async {
      final app = await start(tester, clips: true);
      await app.moveToVault('Locker');
      await app.unlock();
      await app.back();
      expect(app.saved, hasLength(3));
      expect(app.vault.protected, isFalse);
      await app.open();
      await app.unlock();
      expect(app.showsVault, isTrue);
    });

    testWidgets('a failed move keeps the clip', (tester) async {
      final app = await start(tester, clips: true);
      await app.moveToVault('Locker');
      await app.unlock();
      app.vault.problem = 'import';
      await app.tap('Move');
      expect(find.textContaining('hasn’t been changed'), findsOneWidget);
      app.vault.problem = 'full';
      await app.tap('Move');
      expect(find.textContaining('the vault is full'), findsOneWidget);
      expect(app.saved, hasLength(3));
    });

    testWidgets('if the clip can’t be removed, the person is told', (
      tester,
    ) async {
      final app = await start(tester, clips: true);
      await app.moveToVault('Locker');
      await app.unlock();
      app.box.failing = true;
      await app.tap('Move');
      expect(find.textContaining('still there'), findsOneWidget);
      expect(app.saved, hasLength(3));
      expect(app.vault.items, hasLength(4));
    });

    testWidgets('templates can’t be moved', (tester) async {
      final app = await start(tester, clips: true);
      await app.openMenu('Reply');
      expect(find.text('Use template'), findsOneWidget);
      expect(find.text('Move to vault'), findsNothing);
    });

    testWidgets('a secret on the clipboard is not pasted without asking', (
      tester,
    ) async {
      final app = await start(tester, clips: true);
      app.platform
        ..clipboard = 'Teal-Kite-Orbit-52'
        ..clipboardHoldsSecret = true;
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpAndSettle();

      await app.tap('Paste');
      expect(find.text('This looks like a secret'), findsOneWidget);
      expect(find.textContaining('Teal'), findsNothing);
      await app.tap('Cancel');
      expect(find.text('Teal-Kite-Orbit-52'), findsNothing);

      await app.tap('Paste');
      await app.tap('Save to vault');
      await app.unlock();
      expect(find.text('Teal-Kite-Orbit-52'), findsOneWidget);
      await app.enter(0, 'Pasted');
      await app.tap('Save');
      expect(app.vault.items.values.last.$2['text'], 'Teal-Kite-Orbit-52');
      expect(app.saved, hasLength(3));
      expect(app.drafts.draft, isNull);

      // The clipboard was read once; unlocking again doesn't add another item.
      final count = app.vault.items.length;
      await app.tap('Lock');
      await app.unlock();
      expect(find.text('New item'), findsOneWidget);
      expect(find.text('Teal-Kite-Orbit-52'), findsNothing);
      expect(app.vault.items, hasLength(count));
      await app.back();

      await app.tap('Paste');
      await app.tap('Save in a normal clip anyway');
      expect(find.text('Teal-Kite-Orbit-52'), findsOneWidget);
    });
  });

  group('layout', () {
    testWidgets('large text never cuts the app name or the row of dots', (
      tester,
    ) async {
      // The test font is about twice as wide as the real one.
      tester.view.physicalSize = const Size(480, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final app = await start(tester, clips: true);
      expect(find.text('Cliply'), findsOneWidget);
      tester.view.physicalSize = const Size(320, 640);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      await tester.pumpAndSettle();
      expect(find.text('Cliply'), findsNothing); // The logo stands alone.
      expect(find.bySemanticsLabel('Cliply'), findsWidgets);

      await app.open();
      await app.unlockScrolled();
      expect(find.byTooltip('Lock'), findsOneWidget);
      await app.see('Harbor Mail');
      await app.tap('Harbor Mail');
      final size = tester.getSize(find.text(dots).first);
      expect(size.height, lessThan(60));
    });

    testWidgets('a long title can be read in full on its page', (tester) async {
      const title = 'പഴയ ഓഫീസിലെ അലമാരയുടെ താക്കോൽ വെച്ച സ്ഥലം, second floor';
      final app = await start(
        tester,
        open: true,
        vault: (vault) =>
            vault.add(VaultType.text, {'title': title, 'text': 'x'}),
      );
      await app.see(title);
      await app.tap(title);
      expect(
        find.text(title),
        findsNWidgets(2),
      ); // Shortened above, whole here.
    });

    testWidgets(
      'the password stays in view beside a keyboard on a small screen',
      (tester) async {
        tester.view.physicalSize = const Size(320, 568);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final app = await start(tester);
        await app.open();
        final fixed = find.descendant(
          of: find.byType(BottomBar),
          matching: find.text('Forgot password?'),
        );
        expect(fixed, findsOneWidget);
        tester.view.viewInsets = const FakeViewPadding(bottom: 260);
        await tester.pumpAndSettle();
        expect(fixed, findsNothing);
        final label = tester.getRect(find.text('Master password'));
        final field = tester.getRect(find.byType(TextField));
        expect(label.top, greaterThanOrEqualTo(56)); // Below the top bar.
        expect(field.bottom, lessThanOrEqualTo(568 - 260));
        await app.see('Forgot password?'); // Still there, after the fields.
        tester.view.viewInsets = FakeViewPadding.zero;
        await tester.pumpAndSettle();
        expect(fixed, findsOneWidget);
      },
    );

    for (final (name, size, scale) in [
      ('small phone', const Size(320, 568), 1.0),
      ('small phone, 200% text', const Size(320, 640), 2.0),
      ('landscape', const Size(800, 360), 1.0),
      ('landscape, 130% text', const Size(640, 320), 1.3),
      ('tablet', const Size(1200, 800), 1.0),
    ]) {
      testWidgets('nothing overflows: $name', (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final app = await start(
          tester,
          vault: (vault) => vault
            ..damaged = 1
            ..biometricKind = 'fingerprint'
            ..biometrics = true
            ..biometricFailure = 'cancelled',
        );
        await app.open();
        await app.see('Unlock');
        await app.tap('Forgot password?');
        await app.see('Delete the vault');
        await app.tap('Delete the vault');
        await app.back();
        await app.back();
        await app.unlockScrolled();
        await app.tap('New item');
        await app.back();
        await app.tapTooltip('Vault settings');
        await app.see('Change master password');
        await app.tap('Change master password');
        await app.back();
        await app.see('Encrypted backup');
        await app.tap('Encrypted backup');
        await app.see('Create backup');
        await app.tap('Create backup');
        await app.back();
        await app.back();
        await app.back();
        await app.see('Harbor Mail');
        await app.tap('Harbor Mail');
        await app.tapTooltip('Edit');
        await app.back();
        await app.back();
        await app.tap('New item');
        await app.tap(find.text('Login').last);
        await app.see('Password');
        await app.tapTooltip('Generate password');
        await app.see('Use password');
      });
    }

    testWidgets('meets tap target, label and contrast guidelines', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final app = await start(tester, open: true);
      Future<void> check() async {
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        await expectLater(tester, meetsGuideline(textContrastGuideline));
      }

      await check();
      await app.tap('Harbor Mail');
      await check();
      await app.back();
      await app.tapTooltip('Vault settings');
      await check();
      await app.back();
      await app.tap('Lock');
      await check();
      handle.dispose();
    });
  });

  group('separation', () {
    String read(FileSystemEntity file) => (file as File).readAsStringSync();
    Iterable<FileSystemEntity> dart(String path) => Directory(
      path,
    ).listSync(recursive: true).where((file) => file.path.endsWith('.dart'));

    test('vault code can’t reach clips, drafts or preferences', () {
      for (final file in dart('lib/vault')) {
        final code = read(file);
        for (final forbidden in [
          'cliply/data/', 'cliply/models/', 'cliply/logic/', 'cliply/pages/', //
          'package:hive', 'path_provider', 'dart:io', 'Clipboard.setData',
          'copyText(', 'shareText',
        ]) {
          expect(code, isNot(contains(forbidden)), reason: file.path);
        }
        // Dialogs and sheets must close with the vault.
        for (final dialog in 'showDialog<'.allMatches(code)) {
          expect(
            code.substring(dialog.start, dialog.start + 160),
            contains('useRootNavigator: false'),
            reason: file.path,
          );
        }
      }
    });

    test('the rest of the app has one door into the vault', () {
      for (final file in dart('lib')) {
        if (file.path.contains(RegExp(r'lib[\\/]vault[\\/]'))) continue;
        for (final line in read(file).split('\n')) {
          if (line.contains('cliply/vault')) {
            expect(line, contains('vault_entry_point.dart'), reason: file.path);
          }
        }
      }
    });

    test('nothing in the vault can write to a log', () {
      final kotlin = Directory(
        'android/app/src/main/kotlin/com/techbysh/cliply/vault',
      ).listSync();
      expect(kotlin, isNotEmpty);
      final logging = RegExp(
        r'\bprint\(|debugPrint|developer\.log|\bLog\.|println|printStackTrace',
      );
      for (final file in [...dart('lib/vault'), ...kotlin]) {
        expect(read(file), isNot(contains(logging)), reason: file.path);
      }
    });
  });

  test('every native error has something to say', () {
    final kotlin = File(
      'android/app/src/main/kotlin/com/techbysh/cliply/vault/VaultCrypto.kt',
    ).readAsStringSync();
    final body = RegExp(
      r'enum class VaultError \{(.*?)\n\}',
      dotAll: true,
    ).firstMatch(kotlin)!.group(1)!;
    final codes = RegExp(
      r'^\s+([A-Z_]+),$',
      multiLine: true,
    ).allMatches(body).map((m) => m.group(1)!.toLowerCase()).toSet();
    expect(codes.length, greaterThan(15));
    final fallback = const VaultFailure('?').message;
    for (final code in codes.difference({'storage', 'invalid'})) {
      expect(VaultFailure(code).message, isNot(fallback), reason: code);
    }
  });
}

extension on Harness {
  Future<void> openMenu(String title) async {
    final card = find.ancestor(
      of: find.text(title),
      matching: find.byType(InkWell),
    );
    await tap(
      find.descendant(of: card.first, matching: find.byTooltip('More actions')),
    );
  }

  Future<void> moveToVault(String title) async {
    await openMenu(title);
    await tap('Move to vault');
  }

  /// Closes an open menu by tapping outside it.
  Future<void> tapAt(String _) async {
    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();
  }

  Future<void> unlockScrolled() async {
    await tester.scrollUntilVisible(
      find.byType(EditableText),
      60,
      scrollable: page.last,
    );
    await enter(0, master);
    await see('Unlock');
    await tap('Unlock');
  }
}
