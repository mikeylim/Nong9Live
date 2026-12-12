import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nong9live/data/app_store.dart';
import 'package:nong9live/logic/stats.dart';
import 'package:nong9live/models/game.dart';
import 'package:nong9live/models/game_day.dart';
import 'package:nong9live/screens/game/game_summary_screen.dart';
import 'package:nong9live/screens/runs/game_day_screen.dart';
import 'package:provider/provider.dart';

import 'helpers.dart';

Widget host(AppStore store, Widget child) => MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: store),
        Provider(create: (_) => StatsEngine(store)),
      ],
      child: MaterialApp(home: child),
    );

void main() {
  late AppStore store;
  late GameDay day;
  late Game game;

  Future<void> setUpRun(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.6;
    addTearDown(tester.view.reset);
    // No clipboard in tests.
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (_) async => null);
    await tester.runAsync(() async {
      store = await freshStore();
      final jay = addPlayer(store, 'Jay');
      final danny = addPlayer(store, 'Danny');
      day = store.createGameDay(date: DateTime(2026, 12, 15), attendeeIds: [jay.id, danny.id]);
      game = store.createGame(
        gameDayId: day.id,
        teams: [
          TeamSide(name: 'Black', colorValue: 0xFF000000, playerIds: [jay.id]),
          TeamSide(name: 'White', colorValue: 0xFFFFFFFF, playerIds: [danny.id]),
        ],
        rules: GameRules(),
      )..status = GameStatus.finished; // a live game's pulsing LIVE badge never settles
      store.saveGame(game);
    });
  }

  test('a game keeps its videos through save and load', () {
    final g = Game(
      id: 'g',
      gameDayId: 'd',
      number: 1,
      teams: [TeamSide(name: 'A', colorValue: 0), TeamSide(name: 'B', colorValue: 1)],
      rules: GameRules(),
      videos: [VideoLink(id: 'v', url: 'https://youtu.be/abc', videoId: 'abc', anchorMs: 42)],
    );
    final back = Game.fromJson(g.toJson());
    expect(back.videos.single.videoId, 'abc');
    expect(back.videos.single.anchorMs, 42);
    g.videos.clear();
    expect(g.toJson().containsKey('videos'), isFalse);
    expect(Game.fromJson(g.toJson()).videos, isEmpty);
  });

  testWidgets("scorekeeper adds the game's video on the game page", (tester) async {
    await setUpRun(tester);
    await tester.pumpWidget(host(store, GameSummaryScreen(gameId: game.id)));
    await tester.pump();

    await tester.tap(find.text("Add this game's video"));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'https://youtu.be/...'), 'https://youtu.be/9VT5CmBupbE?si=x');
    await tester.pump();
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();

    expect(store.game(game.id)!.videos.single.videoId, '9VT5CmBupbE');
    expect(find.text('NOT SYNCED'), findsOneWidget);
    expect(find.text('Add part'), findsOneWidget);
    expect(find.text("Add this game's video"), findsNothing);
  });

  testWidgets('viewers see no video section until there is a video', (tester) async {
    await setUpRun(tester);
    store.setCanEdit(false);
    await tester.pumpWidget(host(store, GameSummaryScreen(gameId: game.id)));
    await tester.pump();
    expect(find.text("Add this game's video"), findsNothing);
    expect(find.text('VIDEO'), findsNothing);
  });

  testWidgets("an older run-level video moves into a game, sync and all", (tester) async {
    await setUpRun(tester);
    day.videos.add(VideoLink(id: 'v1', url: 'https://youtu.be/abc', videoId: 'abc', anchorMs: 123));
    store.saveGameDay(day);
    await tester.pumpWidget(host(store, GameDayScreen(dayId: day.id)));
    await tester.pump();
    expect(find.text('VIDEOS NOT LINKED TO A GAME'), findsOneWidget); // section headers are upper-case

    await tester.tap(find.byIcon(Icons.more_vert_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Move to a game'));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(BottomSheet), matching: find.text(game.title)));
    await tester.pumpAndSettle();

    expect(store.gameDay(day.id)!.videos, isEmpty);
    expect(store.game(game.id)!.videos.single.anchorMs, 123);
    expect(find.text('VIDEOS NOT LINKED TO A GAME'), findsNothing);
    expect(find.byIcon(Icons.smart_display_rounded), findsOneWidget); // on the game card
  });
}
