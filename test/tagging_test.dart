import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nong9live/data/app_store.dart';
import 'package:nong9live/logic/play_style.dart';
import 'package:nong9live/logic/stats.dart';
import 'package:nong9live/logic/tag_log.dart';
import 'package:nong9live/models/game.dart';
import 'package:nong9live/models/game_day.dart';
import 'package:nong9live/models/game_event.dart';
import 'package:nong9live/models/player.dart';
import 'package:nong9live/screens/game/game_summary_screen.dart';
import 'package:nong9live/screens/game/tag_screen.dart';
import 'package:nong9live/screens/players/player_detail_screen.dart';
import 'package:nong9live/screens/runs/game_day_screen.dart';
import 'package:nong9live/widgets/game_widgets.dart';
import 'package:provider/provider.dart';

import 'helpers.dart';

/// Tagging rebounds, steals and blocks from the video, and leaving out the games nobody has gone through.
void main() {
  late AppStore store;
  late StatsEngine stats;
  late Map<String, Player> p;
  late GameDay dec8, dec15;
  final names = ['Jay', 'Danny', 'Chris', 'Sam'];

  /// Black: Jay and Danny. White: Chris and Sam. Jay's two baskets win it.
  Game play(GameDay day, int number, {bool synced = true}) {
    final start = day.date.add(Duration(hours: 19, minutes: 20 * number));
    final g = Game(
      id: newId(),
      gameDayId: day.id,
      number: number,
      createdAt: start,
      startedAt: start,
      endedAt: start.add(const Duration(minutes: 5)),
      status: GameStatus.finished,
      rules: GameRules(targetScore: 4),
      teams: [
        TeamSide(name: 'Black', colorValue: shirtBlack, playerIds: [p['Jay']!.id, p['Danny']!.id]),
        TeamSide(name: 'White', colorValue: shirtWhite, playerIds: [p['Chris']!.id, p['Sam']!.id]),
      ],
      videos: [
        VideoLink(
          id: 'v$number-${day.date.day}',
          url: 'https://youtu.be/8VjGMZPtBAU',
          videoId: '8VjGMZPtBAU',
          anchorMs: synced ? start.millisecondsSinceEpoch : null,
          durationSec: 300,
        ),
      ],
    );
    store.saveGame(g);
    Scorer(store, g, start: start)
      ..log(p['Jay'], EventType.insideMade)
      ..log(p['Jay'], EventType.insideMade);
    return g;
  }

  void tag(Game g, String who, EventType type, double sec) =>
      TagLog(store, g).add(p[who]!.id, type, part: g.videos.first, sec: sec);

  setUp(() async {
    store = await freshStore();
    store.settings
      ..trackExtras = true
      ..minGamesForLeaders = 1;
    stats = StatsEngine(store);
    p = {for (final n in names) n: addPlayer(store, n)};
    dec8 = GameDay(id: newId(), date: DateTime(2026, 12, 8));
    dec15 = GameDay(id: newId(), date: DateTime(2026, 12, 15));
    store
      ..saveGameDay(dec8)
      ..saveGameDay(dec15);
  });

  Widget host(Widget child) => MultiProvider(
    providers: [ChangeNotifierProvider.value(value: store), Provider.value(value: stats)],
    child: MaterialApp(home: child),
  );

  group('games nobody has gone through', () {
    test('are left out of the averages, the leaderboards and the records', () {
      final one = play(dec8, 1);
      play(dec8, 2);
      play(dec8, 3);
      for (var i = 0; i < 4; i++) {
        tag(one, 'Danny', EventType.rebound, 10.0 + i);
      }
      expect(stats.career(p['Danny']!.id).reb, 0, reason: 'nothing counts before Done');
      expect(stats.records().map((r) => r.label), isNot(contains('Most rebounds')));

      TagLog(store, one).setDone(true);
      final danny = stats.career(p['Danny']!.id);
      expect([danny.gp, danny.gpTagged, danny.reb], [3, 1, 4]);
      expect(StatCategory.rebounds.valueOf(danny), 4, reason: 'four in the one tagged game, not 1.3 over three');
      expect(StatCategory.rebounds.detail(danny), '4 reb · 1 GP');
      expect(StatCategory.points.valueOf(stats.career(p['Jay']!.id)), 4, reason: 'points still use every game');
      expect(stats.leaders(StatCategory.rebounds).first.player.id, p['Danny']!.id);
      expect(stats.leaders(StatCategory.rebounds), hasLength(4), reason: 'in a tagged game, none really is 0');
      expect(stats.rank(p['Danny']!.id, (l) => l.perTagged(l.reb), tagged: true), (1, 4));

      store.settings.minGamesForLeaders = 2;
      expect(stats.leaders(StatCategory.rebounds), isEmpty, reason: 'the minimum is in tagged games');
      expect(stats.rank(p['Danny']!.id, (l) => l.perTagged(l.reb), tagged: true), isNull);
      expect(stats.leaders(StatCategory.points), hasLength(4));
    });

    test('say nothing about a player, instead of 0', () {
      play(dec8, 1);
      final line = stats.career(p['Danny']!.id);
      expect([line.hasExtras, StatCategory.steals.valueOf(line)], [false, null]);
      expect(stats.leaders(StatCategory.steals), isEmpty);
      final style = CrewStyles(stats).of(p['Danny']!.id)!;
      expect(style.levels.keys, isNot(contains(StyleAxis.rebounding)));
      expect(style.levels.keys, contains(StyleAxis.scoring));
    });

    test("don't tilt the day's MVP: a night's rebounds count once all its games are tagged", () {
      final one = play(dec8, 1), two = play(dec8, 2);
      for (var i = 0; i < 60; i++) {
        tag(one, 'Danny', EventType.rebound, 10.0 + i);
      }
      TagLog(store, one).setDone(true);
      expect([stats.dayExtras(dec8.id), stats.dayMvp(dec8.id)], [false, p['Jay']!.id]);
      expect(stats.boxScore(one).mvpId, p['Danny']!.id, reason: 'within one game everybody was tagged');
      TagLog(store, two).setDone(true);
      expect([stats.dayExtras(dec8.id), stats.dayMvp(dec8.id)], [true, p['Danny']!.id]);
    });

    test('the mark is saved with the game, and only written when it is set', () {
      final g = play(dec8, 1);
      expect(g.toJson().containsKey('extrasTagged'), isFalse);
      TagLog(store, g).setDone(true);
      expect(Game.fromJson(g.toJson()).extrasTagged, isTrue);
    });

    test('a game scored live with rebounds counts; one added in a later fix does not make it count', () {
      Game live() => store.createGame(
        gameDayId: dec15.id,
        teams: [
          TeamSide(name: 'Black', colorValue: shirtBlack, playerIds: [p['Jay']!.id]),
          TeamSide(name: 'White', colorValue: shirtWhite, playerIds: [p['Chris']!.id]),
        ],
        rules: GameRules(),
      );
      final a = live();
      Scorer(store, a).log(p['Jay'], EventType.rebound);
      store.finishGame(a);
      expect([a.extrasTagged, stats.career(p['Jay']!.id).reb], [true, 1]);

      final b = live();
      store.finishGame(b);
      expect(b.extrasTagged, isFalse, reason: 'nobody logged any');
      store.reopenGame(b, now: DateTime.now().add(const Duration(hours: 1)));
      Scorer(store, b).log(p['Jay'], EventType.rebound);
      store.finishGame(b);
      expect([b.extrasTagged, stats.career(p['Jay']!.id).reb], [false, 1]);
    });
  });

  group('tagging', () {
    test('puts the play a moment before the tap, more so when the video runs faster', () {
      final g = play(dec8, 1), log = TagLog(store, g), v = g.videos.first;
      log.add(p['Sam']!.id, EventType.block, part: v, sec: 60);
      log.add(p['Sam']!.id, EventType.steal, part: v, sec: 100, speed: 2);
      log.add(p['Sam']!.id, EventType.rebound, part: v, sec: 0.5);
      expect([for (final e in log.tags) (e.type, log.secondsOf(e), e.team)], [
        (EventType.rebound, 0, 1),
        (EventType.block, 58, 1),
        (EventType.steal, 97, 1),
      ]);
      expect(log.lastSpot, (v, 97));
      expect(stats.boxScore(g).scores, [4, 0], reason: 'the score is untouched');
    });

    test('needs a finished game with a synced video', () {
      expect([TagLog.canTag(play(dec8, 1)), TagLog.canTag(play(dec8, 2, synced: false))], [true, false]);
    });

    for (final (name, size) in [('a phone', const Size(360, 740)), ('a computer', const Size(1280, 760))]) {
      testWidgets('on $name: tap, undo, delete, then Done goes back', (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final g = play(dec8, 1), empty = play(dec15, 1), log = TagLog(store, g);
        double? time;
        await tester.pumpWidget(
          host(
            Scaffold(
              body: Builder(
                builder: (context) => Column(
                  children: [
                    for (final x in [g, empty])
                      TextButton(
                        onPressed: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => TagScreen(gameId: x.id, showVideo: false, videoTime: () => time),
                          ),
                        ),
                        child: Text(x == g ? 'open' : 'open empty'),
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
        Finder button(String who, EventType t) => find.byKey(ValueKey('${p[who]!.id}-${t.name}'));
        Future<void> tapOn(Finder f) async {
          await tester.ensureVisible(f);
          await tester.tap(f);
          await tester.pumpAndSettle();
        }

        await tapOn(find.text('open'));
        await tapOn(button('Jay', EventType.rebound));
        expect(log.tags, isEmpty);
        expect(find.textContaining('Play the video first'), findsOneWidget);

        time = 31.5;
        await tapOn(button('Jay', EventType.rebound));
        time = 41.5;
        await tapOn(button('Chris', EventType.block));
        await tapOn(button('Chris', EventType.block));
        expect(log.tags, hasLength(3));
        expect(find.descendant(of: button('Chris', EventType.block), matching: find.text('2')), findsOneWidget);
        expect(find.textContaining('0:40 Chris BLOCK'), findsOneWidget);

        // Five a side have to fit under the video: a card is no taller than this.
        final card = find.ancestor(of: button('Jay', EventType.block), matching: find.byType(Card));
        expect(tester.getSize(card).height, lessThan(80));

        await tapOn(find.byTooltip('Undo'));
        expect([for (final e in log.tags) e.type], [EventType.rebound, EventType.block]);

        await tapOn(find.text('Tagged · 2'));
        expect(find.text('0:30'), findsOneWidget);
        await tapOn(find.byTooltip('Delete').last);
        expect([for (final e in log.tags) e.type], [EventType.rebound]);

        expect(g.extrasTagged, isFalse);
        await tapOn(find.text('Done'));
        expect(g.extrasTagged, isTrue);
        expect(find.byType(TagScreen), findsNothing, reason: 'back where it was opened');
        expect(find.textContaining('Game 1 is done'), findsOneWidget);

        // Opened again: it stays done, and there's nothing pushing on to another game.
        await tapOn(find.text('open'));
        expect(find.text('Done'), findsNothing);
        await tapOn(find.text('Close'));
        expect([find.byType(TagScreen).evaluate().length, g.extrasTagged], [0, true]);

        // Nothing tagged: asks before everyone gets a 0.
        await tapOn(find.text('open empty'));
        await tapOn(find.text('Done'));
        expect(find.text('Nothing tagged yet'), findsOneWidget);
        await tapOn(find.text('Cancel'));
        expect(empty.extrasTagged, isFalse);
        expect(find.byType(TagScreen), findsOneWidget);
      });
    }
  });

  testWidgets('all six box score columns fit across a phone', (tester) async {
    final g = play(dec8, 1);
    TagLog(store, g).setDone(true);
    for (final phone in [412.0, 390.0]) {
      tester.view.physicalSize = Size(phone, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        host(
          Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: BoxScoreTable(box: stats.boxScore(g), team: 0, store: store),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final table = tester.getRect(find.byType(BoxScoreTable));
      expect(tester.getRect(find.text('BLK')).right, lessThan(table.right), reason: '$phone wide');
    }
  });

  testWidgets('pages leave the numbers out until a game is tagged', (tester) async {
    tester.view.physicalSize = const Size(600, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final g = play(dec8, 1);
    play(dec8, 2);
    tag(g, 'Danny', EventType.rebound, 30);

    await tester.pumpWidget(host(GameSummaryScreen(gameId: g.id)));
    await tester.pumpAndSettle();
    expect(find.text('REB'), findsNothing);
    expect(find.textContaining("haven't been added for this game yet"), findsOneWidget);
    await tester.tap(find.text('All plays'));
    await tester.pumpAndSettle();
    expect(find.text('Danny rebound'), findsNothing);
    await tester.tap(find.byType(PopupMenuButton<String>).first);
    await tester.pumpAndSettle();
    expect(find.text('Tag rebounds, steals & blocks'), findsOneWidget);
    await tester.tapAt(Offset.zero);
    await tester.pumpAndSettle();

    TagLog(store, g).setDone(true);
    await tester.pumpAndSettle();
    expect(find.text('REB'), findsNWidgets(2));
    final columns = [
      for (final c in ['PTS', 'AST', '3PM', 'REB', 'STL', 'BLK']) tester.getCenter(find.text(c).first).dx,
    ];
    expect(columns, [...columns]..sort(), reason: 'points, assists and threes first');
    expect(find.text('Danny rebound'), findsOneWidget);

    // A stand-in key: the same screen type would keep its state.
    await tester.pumpWidget(host(PlayerDetailScreen(key: UniqueKey(), playerId: p['Danny']!.id)));
    await tester.pumpAndSettle();
    expect(find.textContaining('from the 1 of 2 games tagged for them'), findsOneWidget);

    await tester.pumpWidget(host(GameDayScreen(dayId: dec8.id)));
    await tester.pumpAndSettle();
    expect(find.text('🧲 REB'), findsNothing, reason: 'only one of the two games is tagged');
  });
}
