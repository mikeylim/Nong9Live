import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nong9live/data/app_store.dart';
import 'package:nong9live/logic/stats.dart';
import 'package:nong9live/models/game.dart';
import 'package:nong9live/models/game_day.dart';
import 'package:nong9live/screens/game/game_summary_screen.dart';
import 'package:nong9live/screens/game/team_builder_screen.dart';
import 'package:nong9live/services/announcer.dart';
import 'package:nong9live/services/sound_service.dart';
import 'package:provider/provider.dart';

import 'helpers.dart';

class _QuietSound extends SoundService {
  @override
  Future<void> init() async {}
  @override
  Future<void> preload(Iterable<Sfx> sounds) async {}
  @override
  Future<void> play(Sfx s) async {}
  @override
  Future<void> say(String text) async {}
  @override
  Future<void> announce(Call call) async {}
}

Widget host(AppStore store, Widget child) => MultiProvider(
  providers: [
    ChangeNotifierProvider.value(value: store),
    Provider<SoundService>.value(value: _QuietSound()),
    Provider(create: (_) => StatsEngine(store)),
    Provider(create: (_) => Announcer(Random(0))),
  ],
  child: MaterialApp(home: child),
);

Future<void> frames(WidgetTester tester, [int n = 6]) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 150));
  }
}

void main() {
  late AppStore store;
  late GameDay day;

  Future<void> setUpRun() async {
    store = await freshStore();
    store.settings.keepScreenOn = false;
    store.settings.announcer = false;
    store.settings.sfx = false;
    final jay = addPlayer(store, 'Jay');
    final danny = addPlayer(store, 'Danny');
    day = store.createGameDay(date: DateTime(2026, 12, 15), attendeeIds: [jay.id, danny.id]);
  }

  Game addGame({int? number}) {
    final g = store.createGame(
      gameDayId: day.id,
      teams: [
        TeamSide(name: 'Black', colorValue: 0xFF000000),
        TeamSide(name: 'White', colorValue: 0xFFFFFFFF),
      ],
      rules: GameRules(),
      number: number,
    )..status = GameStatus.finished; // a live game's pulsing LIVE badge never settles
    store.saveGame(g);
    return g;
  }

  test('a game can skip numbers; the next one follows the highest that night, then fills the gaps', () async {
    await setUpRun();
    final tonight = day.date.add(const Duration(hours: 20)), later = day.date.add(const Duration(days: 4));
    expect(store.nextGameNumber(day.id, now: tonight), 1);
    expect(addGame(number: 3).number, 3);
    expect(store.nextGameNumber(day.id, now: tonight), 4);
    expect(
      [store.nextGameNumber(day.id, now: later), addGame().number, addGame().number, addGame().number],
      [1, 1, 2, 4],
    );
    expect(store.gamesFor(day.id).map((g) => g.number), [1, 2, 3, 4]);
  });

  test('renumbering onto a taken number swaps the two games', () async {
    await setUpRun();
    final a = addGame();
    final b = addGame();
    expect(store.renumberGame(a, 5), isNull);
    expect(a.number, 5);
    expect(store.renumberGame(b, 5)?.id, a.id);
    expect([b.number, a.number], [5, 2]);
    expect(store.gamesFor(day.id).map((g) => g.id), [a.id, b.id]);
    expect(Game.fromJson(a.toJson()).number, 2);
  });

  testWidgets('scorekeeper changes the number on the game page', (tester) async {
    late Game first, second;
    await tester.runAsync(() async {
      await setUpRun();
      first = addGame();
      second = addGame();
    });
    await tester.pumpWidget(host(store, GameSummaryScreen(gameId: first.id)));
    await tester.pumpAndSettle();
    expect(find.text('Game 1'), findsOneWidget);

    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Change game number'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), '2');
    await tester.pump();
    expect(find.textContaining('The two games will swap numbers'), findsOneWidget);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(first.number, 2);
    expect(second.number, 1);
    expect(find.text('Game 2'), findsOneWidget);
    expect(find.text('Now Game 2 · the old Game 2 is now Game 1'), findsOneWidget);
  });

  testWidgets('scorekeeper picks the number before tip-off', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.6;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await setUpRun();
      addGame(); // Game 1 is already on this run
    });
    await tester.pumpWidget(host(store, TeamBuilderScreen(dayId: day.id)));
    await frames(tester);
    expect(find.text('Game 2 · Teams'), findsOneWidget);

    await tester.tap(find.text('Game 2 · Teams'));
    await frames(tester);
    FilledButton save() => tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Save'));

    await tester.enterText(find.byType(TextField), '1');
    await tester.pump();
    expect(find.text('Game 1 is already on this run'), findsOneWidget);
    expect(save().onPressed, isNull);

    await tester.enterText(find.byType(TextField), '0');
    await tester.pump();
    expect(find.text('Pick a number from 1 to 99'), findsOneWidget);
    expect(save().onPressed, isNull);

    await tester.enterText(find.byType(TextField), '5');
    await tester.pump();
    await tester.tap(find.text('Save'));
    await frames(tester);
    expect(find.text('Game 5 · Teams'), findsOneWidget);

    await tester.tap(find.textContaining('Tip off'));
    await frames(tester);
    expect(store.gamesFor(day.id).map((g) => g.number), [1, 5]);
    expect(find.text('GAME 5'), findsOneWidget);

    // Leave the live screen so its timers stop.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });
}
