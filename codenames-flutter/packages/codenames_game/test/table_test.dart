// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:codenames_game/src/widgets/screen_break.dart';
import 'package:codenames_game/src/widgets/word_card.dart';

import 'support.dart';

WordCard card(WidgetTester tester, int index) =>
    tester.widget(find.byKey(ValueKey('card-$index')));

Future<void> tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pump();
}

void main() {
  for (final size in const [Size(1280, 800), Size(390, 844), Size(740, 360)]) {
    testWidgets('the spymaster sees the colors and gives a clue at $size',
        (tester) async {
      final table =
          await pumpTable(tester, fixture('01-clue-spymaster'), size: size);
      expect((card(tester, 0).color, card(tester, 0).open), ('red', false));
      expect(card(tester, 11).color, 'assassin');
      expect(card(tester, 0).onTap, isNull);

      await tester.ensureVisible(find.byType(TextField));
      await tester.enterText(find.byType(TextField), ' Galaxy ');
      await tester.pump();
      await tap(tester, find.byTooltip('Fewer cards'));
      expect(find.text('∞'), findsOneWidget);
      for (var more = 0; more < 2; more++) {
        await tap(tester, find.byTooltip('More cards'));
      }
      await tap(tester, find.text('GIVE CLUE'));
      await tester.tap(find.text('GIVE CLUE'), warnIfMissed: false);
      expect(table.moves, ['clue Galaxy 2'], reason: 'a double tap sends one');
      expect(tester.takeException(), isNull);
    });

    testWidgets('an operative chooses a card, then opens it, at $size',
        (tester) async {
      final table =
          await pumpTable(tester, fixture('02-clue-waiting'), size: size);
      expect([for (var at = 0; at < 25; at++) card(tester, at).color],
          everyElement(isNull));
      expect(find.byType(TextField), findsNothing);
      table.show(fixture('03-guess'));
      await tester.pump();
      expect(find.text('GALAXY · 2'), findsNWidgets(2));
      expect(find.text('END TURN'), findsNothing, reason: 'guess first');

      await tap(tester, find.byKey(const ValueKey('card-3')));
      await tap(tester, find.byKey(const ValueKey('card-0')));
      expect(
          (card(tester, 3).selected, card(tester, 0).selected), (false, true));
      expect(table.moves, isEmpty, reason: 'it takes a second tap');
      await tap(tester, find.text('OPEN FENCE'));
      expect(table.moves, ['guess 0']);

      table.show(fixture('04-guess-again'));
      await tester.pump();
      expect((card(tester, 0).open, card(tester, 0).onTap), (true, null));
      expect(find.text('CHOOSE A CARD'), findsOneWidget);
      await tap(tester, find.text('END TURN'));
      expect(table.moves.last, 'end');

      table.show(fixture('05-other-team'));
      await tester.pump();
      expect(find.text('The blue spymaster is thinking of a clue'),
          findsOneWidget);
      expect(card(tester, 3).onTap, isNull);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the result waits until the last card was seen, at $size',
        (tester) async {
      final table =
          await pumpTable(tester, fixture('05-other-team'), size: size);
      table.show(fixture('06-game-over'));
      await run(tester, 1000);
      expect(find.text('YOUR TEAM WINS'), findsNothing);
      expect(card(tester, 11).open, isTrue);
      await run(tester, 1500);
      expect(find.text('YOUR TEAM WINS'), findsOneWidget);
      expect(find.text('READY'), findsOneWidget);
      await tap(tester, find.text('SEE THE TABLE'));
      expect(find.text('YOUR TEAM WINS'), findsNothing);
      await tap(tester, find.text('RESULT'));
      await tap(tester, find.text('LEAVE'));
      expect(table.moves, ['leave']);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('someone away resumes, and leaving asks first', (tester) async {
    final table = await pumpTable(
        tester,
        fixture('03-guess', (json) {
          ((json['players']! as List)
                  .cast<Map<String, Object?>>()
                  .firstWhere((player) => player['id'] == cara))['suspended'] =
              true;
          json['self'] = {'playerId': cara};
        }));
    await tap(tester, find.text('RESUME PLAYING'));
    expect(table.moves, ['resume']);
    await tester.tap(find.byTooltip('Leave'));
    await tester.pumpAndSettle();
    expect(find.textContaining("You can't come back"), findsOneWidget);
    await tester.tap(find.text('STAY'));
    await tester.pumpAndSettle();
    expect(table.moves, ['resume']);
    await tester.tap(find.byTooltip('Leave'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('LEAVE'));
    await tester.pumpAndSettle();
    expect(table.moves, ['resume', 'leave']);
  });

  testWidgets('a refused move can be tried again', (tester) async {
    final table = await pumpTable(tester, fixture('01-clue-spymaster'));
    await tester.enterText(find.byType(TextField), 'Fences');
    await tester.pump();
    await tester.tap(find.text('GIVE CLUE'));
    table.errorMessage = 'The clue is too close to a word on the table';
    table.show(table.snapshot!);
    await tester.pump();
    expect(find.textContaining('too close'), findsOneWidget);
    await tester.tap(find.text('GIVE CLUE'));
    expect(table.moves, hasLength(2));
  });

  testWidgets('an opened card fills from a dot, then pops', (tester) async {
    final table = await pumpTable(tester, fixture('03-guess'));
    final box = find.byKey(const ValueKey('card-0'));
    double scale() => tester
        .widget<ScaleTransition>(
            find.descendant(of: box, matching: find.byType(ScaleTransition)))
        .scale
        .value;
    double spread() {
      final clip = tester.widget<ClipPath>(
          find.descendant(of: box, matching: find.byType(ClipPath)));
      return clip.clipper!.getClip(const Size(100, 60)).getBounds().width;
    }

    table.show(fixture('04-guess-again'));
    await tester.pump();
    expect((spread(), scale()), (0, 1));
    await run(tester, 240);
    expect(spread(), inExclusiveRange(10, 100));
    expect(scale(), 1, reason: 'it fills first');
    await run(tester, 320);
    expect(spread(), greaterThan(116), reason: 'the corners too');
    expect(scale(), greaterThan(1.05));
    await tester.pumpAndSettle();
    expect(scale(), 1);
  });

  for (final (who, loses) in [('firebase-uid-dan', true), (cara, false)]) {
    testWidgets('the assassin breaks the screen of $who: $loses',
        (tester) async {
      void seen(Map<String, Object?> json) => json['self'] = {'playerId': who};
      final table = await pumpTable(tester, fixture('05-other-team', seen),
          size: const Size(390, 844));
      table.show(fixture('06-game-over', seen));
      await run(tester, 700);
      expect(find.byType(ScreenBreak), findsNothing, reason: 'the card first');
      await run(tester, 800);
      expect(find.byType(ScreenBreak), loses ? findsOneWidget : findsNothing);
      await run(tester, 1500);
      expect(find.text(loses ? 'RED WINS' : 'YOUR TEAM WINS'), findsOneWidget);
      await tap(tester, find.text('SEE THE TABLE'));
      expect(find.byType(ScreenBreak), findsNothing, reason: 'whole again');
      expect(find.text('RESULT').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('nothing breaks with reduced motion', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    void seen(Map<String, Object?> json) =>
        json['self'] = {'playerId': 'firebase-uid-dan'};
    final table = await pumpTable(tester, fixture('05-other-team', seen));
    table.show(fixture('06-game-over', seen));
    await run(tester, 1500);
    expect(find.byType(ScreenBreak), findsNothing);
    await run(tester, 1000);
    expect(find.text('RED WINS'), findsOneWidget);
  });
}
