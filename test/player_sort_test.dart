import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nong9live/data/app_store.dart';
import 'package:nong9live/logic/stats.dart';
import 'package:nong9live/models/game.dart';
import 'package:nong9live/models/game_day.dart';
import 'package:nong9live/models/game_event.dart';
import 'package:nong9live/models/player.dart';
import 'package:nong9live/models/team.dart';
import 'package:nong9live/screens/players/players_screen.dart';
import 'package:nong9live/screens/runs/runs_screen.dart';
import 'package:nong9live/screens/stats/stats_screen.dart';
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
  late Map<String, Player> p;

  /// Two teams of two plus a guest. [scoring] lists who makes a two, [assists] who passed for it.
  void play(int number, List<String> dark, List<String> light, List<(String, String?)> baskets) {
    final day = store.gameDays.first;
    Team? teamOf(List<String> side) => store.teamOf(p[side.first]!.id);
    final game = Game(
      id: newId(),
      gameDayId: day.id,
      number: number,
      createdAt: DateTime(2026, 12, 15, 19, number),
      startedAt: DateTime(2026, 12, 15, 19, number),
      status: GameStatus.finished,
      rules: GameRules(),
      teams: [
        for (final side in [dark, light])
          TeamSide(
            name: teamOf(side)!.name,
            colorValue: teamOf(side)!.colorValue,
            playerIds: [for (final n in side) p[n]!.id],
            teamId: teamOf(side)!.id,
          ),
      ],
    );
    store.saveGame(game);
    final log = Scorer(store, game, start: DateTime(2026, 12, 15, 19, number));
    for (final (scorer, passer) in baskets) {
      final shot = log.log(p[scorer], EventType.insideMade);
      if (passer != null) log.log(p[passer], EventType.assist, linkedId: shot.id);
    }
  }

  setUp(() async {
    store = await freshStore();
    p = {for (final n in ['Ann', 'Bo', 'Cy', 'Di', 'Guest']) n: addPlayer(store, n)};
    store.saveGameDay(GameDay(id: newId(), date: DateTime(2026, 12, 15)));
    for (final (name, color, side) in [
      ('Dark', 0xFF111111, ['Cy', 'Di']),
      ('Light', 0xFFEEEEEE, ['Ann', 'Bo']),
    ]) {
      store.saveTeam(Team(id: newId(), name: name, colorValue: color, playerIds: [for (final n in side) p[n]!.id]));
    }
    for (var i = 1; i <= 3; i++) {
      // Dark wins 6-2 each time: Di scores most, Cy passes most, Bo gets Light's only basket.
      play(i, ['Cy', 'Di'], ['Ann', 'Bo'], [('Di', 'Cy'), ('Di', 'Cy'), ('Cy', null), ('Bo', 'Ann')]);
    }
  });

  Future<void> open(WidgetTester tester, Widget screen) async {
    tester.view.physicalSize = const Size(1080, 4200);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(host(store, screen));
    await tester.pump();
  }

  /// Names in reading order: down the rows, left to right.
  List<String> order(WidgetTester tester) {
    final at = {for (final n in p.keys) n: tester.getTopLeft(find.text(n).first)};
    return p.keys.toList()..sort((a, b) {
      final dy = at[a]!.dy.compareTo(at[b]!.dy);
      return dy != 0 ? dy : at[a]!.dx.compareTo(at[b]!.dx);
    });
  }

  Future<void> sortBy(WidgetTester tester, String label) async {
    // The chips scroll sideways: start from the left, then go right until this one shows.
    final row = find.ancestor(of: find.byType(ChoiceChip).first, matching: find.byType(ListView));
    await tester.drag(row, const Offset(1000, 0));
    await tester.pumpAndSettle();
    final chip = find.widgetWithText(ChoiceChip, label);
    await tester.dragUntilVisible(chip, row, const Offset(-60, 0));
    await tester.ensureVisible(chip);
    await tester.pumpAndSettle();
    await tester.tap(chip);
    await tester.pumpAndSettle();
  }

  testWidgets('players start by team; then by name or stat', (tester) async {
    await open(tester, const PlayersScreen());
    expect(find.text('DARK · 2'), findsOneWidget);
    expect(find.text('LIGHT · 2'), findsOneWidget);
    expect(find.text('NO TEAM · 1'), findsOneWidget);
    expect(order(tester).last, 'Guest');

    await sortBy(tester, '🔤 A–Z');
    expect(find.text('DARK · 2'), findsNothing);
    expect(order(tester), ['Ann', 'Bo', 'Cy', 'Di', 'Guest']);

    await sortBy(tester, '🏀 PPG');
    expect(order(tester), ['Di', 'Bo', 'Cy', 'Ann', 'Guest'], reason: 'ties by name, nobody without games on top');
    await sortBy(tester, '🎯 APG');
    expect(order(tester), ['Cy', 'Ann', 'Bo', 'Di', 'Guest']);
    await sortBy(tester, '🏆 WIN%');
    expect(order(tester), ['Cy', 'Di', 'Ann', 'Bo', 'Guest']);

    await sortBy(tester, '💯 PTS');
    expect(order(tester), ['Di', 'Bo', 'Cy', 'Ann', 'Guest']);
    expect(find.text('12'), findsOneWidget, reason: 'the total is on the card');
    await sortBy(tester, '📅 GP');
    expect(order(tester).last, 'Guest');

    await sortBy(tester, '👕 Team');
    expect(find.text('DARK · 2'), findsOneWidget);
    expect(find.textContaining('RPG'), findsNothing);
  });

  testWidgets('players sort by the same stats as the leaderboards, in the same order', (tester) async {
    Future<List<String>> chips(Widget screen) async {
      await open(tester, screen);
      tester.view.physicalSize = const Size(5000, 4200); // wide enough for every chip at once
      await tester.pumpAndSettle();
      return [for (final c in tester.widgetList<ChoiceChip>(find.byType(ChoiceChip))) (c.label as Text).data!];
    }

    final leaderboards = await chips(const StatsScreen());
    expect(leaderboards, hasLength(StatCategory.shown(extras: false).length));
    expect(await chips(const PlayersScreen()), ['👕 Team', '🔤 A–Z', ...leaderboards]);
  });

  testWidgets('a crew without teams just sees everyone by name', (tester) async {
    for (final t in [...store.teams]) {
      store.saveTeam(t..archived = true);
    }
    await open(tester, const PlayersScreen());
    expect(find.textContaining('NO TEAM'), findsNothing);
    expect(order(tester), ['Ann', 'Bo', 'Cy', 'Di', 'Guest']);
  });

  testWidgets('a hot first game does not top players who qualify', (tester) async {
    p['Hot'] = addPlayer(store, 'Hot');
    final dark = store.teams.firstWhere((t) => t.name == 'Dark')..playerIds.add(p['Hot']!.id);
    store.saveTeam(dark);
    play(4, ['Hot'], ['Ann', 'Bo'], [for (var i = 0; i < 5; i++) ('Hot', null)]);
    await open(tester, const PlayersScreen());
    await sortBy(tester, '🏀 PPG');
    expect(order(tester), ['Di', 'Cy', 'Bo', 'Ann', 'Hot', 'Guest']);
    expect(find.text('Players with fewer than 3 games come last.'), findsOneWidget);
    await sortBy(tester, '👑 W');
    expect(find.text('Players with fewer than 3 games come last.'), findsNothing);
  });

  testWidgets('standings show the games each team played', (tester) async {
    await open(tester, const PlayersScreen());
    await tester.tap(find.text('Teams'));
    await tester.pumpAndSettle();
    expect(find.text('GP'), findsOneWidget);
    expect(find.text('WIN%'), findsOneWidget);
    expect([for (final rate in ['100%', '0%', '(100%)', '(0%)']) find.text(rate).evaluate().length], [1, 1, 1, 1]);
    // The cards below the table are in its order: best win rate first.
    expect(tester.getTopLeft(find.text('(100%)')).dy, lessThan(tester.getTopLeft(find.text('(0%)')).dy));
    final r = StatsEngine(store).standings();
    expect([for (final x in r) (x.team.name, x.gp, x.wins, x.losses)], [('Dark', 3, 3, 0), ('Light', 3, 0, 3)]);
  });

  testWidgets('the Runs tab highlights total points and total assists', (tester) async {
    await open(tester, const Scaffold(body: RunsScreen()));
    expect(find.text('SCORING LEADER'), findsOneWidget);
    expect(find.text('12 points'), findsOneWidget); // Di: 4 in each of 3 games
    double x(String label) => tester.getTopLeft(find.text(label)).dx;
    expect(x('LAST RUN MVP'), lessThan(x('SCORING LEADER')));
    await tester.drag(find.text('SCORING LEADER'), const Offset(-600, 0));
    await tester.pumpAndSettle();
    expect(find.text('6 assists'), findsOneWidget); // Cy: 2 in each of 3 games
    expect(find.textContaining('PPG'), findsNothing);
    expect(x('DIME DROPPER'), lessThan(x('ON FIRE')));
    expect(find.textContaining('APG'), findsNothing);
  });

  testWidgets('leaderboards: totals first, then averages, and nothing the crew does not record', (tester) async {
    expect(StatCategory.shown(extras: false).map((c) => c.short), ['PTS', 'AST', '3PM', 'W', 'PPG', 'APG', 'WIN%', 'GP']);
    await open(tester, const StatsScreen());
    expect(find.text('Last 2 weeks'), findsOneWidget);
    expect(find.text('This year'), findsNothing);
    for (final gone in ['Rebounds', 'Steals', 'Blocks', 'Airballs', 'Fouls', 'Turnovers', 'FG%', 'FT%']) {
      expect(find.textContaining(gone), findsNothing, reason: gone);
    }
    expect(StatsEngine(store).records().map((r) => r.label), everyElement(isNot(contains('rebounds'))));
  });

  testWidgets('single-game records list every tie, first to do it first', (tester) async {
    List<String> records() => [
      for (final r in StatsEngine(store).records())
        '${r.label} ${r.value}: ${[for (final (x, l) in r.holders) '${x.name} ${l.game.number}'].join(', ')}',
    ];
    // Three games alike: Di scores 4 and Cy passes for 2 each time.
    expect(records(), ['Most points 4: Di 1, Di 2, Di 3', 'Most assists 2: Cy 1, Cy 2, Cy 3']);
    play(4, ['Cy', 'Di'], ['Ann', 'Bo'], [('Bo', 'Ann'), ('Bo', 'Ann'), ('Cy', 'Di')]);
    expect(records().first, 'Most points 4: Di 1, Di 2, Di 3, Bo 4');
    await open(tester, const StatsScreen());
    expect(find.textContaining('Show all'), findsNothing, reason: 'four fit');

    play(5, ['Cy', 'Di'], ['Ann', 'Bo'], [('Cy', null), ('Cy', null)]);
    await tester.pumpAndSettle();
    expect(find.text('Dec 15 · Game 5'), findsNothing);
    await tester.tap(find.text('Show all 5'));
    await tester.pumpAndSettle();
    expect(find.text('Dec 15 · Game 5'), findsOneWidget);
    expect(find.text('Show less'), findsOneWidget);

    play(6, ['Cy', 'Di'], ['Ann', 'Bo'], [('Ann', null), ('Ann', null), ('Ann', null)]);
    expect(records().first, 'Most points 6: Ann 6', reason: 'a better game replaces them all');
  });

  testWidgets('total points and assists count everyone, even after one game', (tester) async {
    p['Hot'] = addPlayer(store, 'Hot');
    store.saveTeam(store.teams.firstWhere((t) => t.name == 'Dark')..playerIds.add(p['Hot']!.id));
    play(4, ['Hot'], ['Ann', 'Bo'], [for (var i = 0; i < 5; i++) ('Hot', null)]);
    final stats = StatsEngine(store);
    List<(String, String, String)> top(StatCategory c) =>
        [for (final r in stats.leaders(c).take(3)) (r.player.name, c.format(r.value), c.detail(r.line))];
    expect(top(StatCategory.totalPoints),
        [('Di', '12', '4.0 PPG · 3 GP'), ('Hot', '10', '10.0 PPG · 1 GP'), ('Bo', '6', '1.5 PPG · 4 GP')]);
    expect(top(StatCategory.totalAssists).take(2), [('Cy', '6', '2.0 APG · 3 GP'), ('Ann', '3', '0.8 APG · 4 GP')]);

    await open(tester, const StatsScreen());
    expect(find.text('Total points'), findsOneWidget, reason: 'opens on the first board');
    expect(find.text('10.0 PPG · 1 GP'), findsOneWidget);
    await sortBy(tester, '🏀 PPG');
    expect(find.text('Points per game'), findsOneWidget);
    await sortBy(tester, '🤝 AST');
    expect(find.text('Total assists'), findsOneWidget);
  });

  test('last 2 weeks and last 30 days go by the date of the run', () {
    final stats = StatsEngine(store); // three games on Dec 15
    int games(StatsRange r, DateTime now) => stats.career(p['Di']!.id, range: r, now: now).gp;
    expect(StatsRange.values.map((r) => r.label), ['All time', 'Last 2 weeks', 'Last 30 days']);
    expect(games(StatsRange.last14, DateTime(2026, 12, 29, 23, 50)), 3, reason: 'two weeks later, all evening');
    expect(games(StatsRange.last14, DateTime(2026, 12, 30, 0, 10)), 0);
    expect(games(StatsRange.last30, DateTime(2027, 1, 14, 23)), 3, reason: 'a new year changes nothing');
    expect(games(StatsRange.last30, DateTime(2027, 1, 15)), 0);
    expect(games(StatsRange.allTime, DateTime(2028)), 3);
  });

  test('games go by night, then number, even when one was added later', () {
    final stats = StatsEngine(store);
    final [g1, g2, _] = store.allGames.toList()..sort((a, b) => a.number.compareTo(b.number));
    store
      ..saveGame(g1..startedAt = DateTime(2026, 12, 15, 21)) // a made-up time after Game 3's
      ..saveGame(g2..startedAt = DateTime(2026, 12, 17, 14)); // typed in two days later
    store.saveGameDay(GameDay(id: newId(), date: DateTime(2026, 12, 8)));
    final early = store.gameDays.firstWhere((d) => d.date.day == 8);
    final g9 = Game.fromJson({...g1.toJson(), 'id': newId(), 'gameDayId': early.id, 'number': 9});
    store.saveGame(g9);
    Scorer(store, g9).log(p['Bo'], EventType.insideMade); // Light wins that one
    expect([for (final l in stats.gameLog(p['Di']!.id)) l.game.number], [3, 2, 1, 9], reason: 'newest first');
    expect(stats.streak(p['Di']!.id), 'W3');
    expect(stats.streak(p['Bo']!.id), 'L3');
    expect([for (final b in stats.teamRecord(store.teams.first).games) b.game.number], [3, 2, 1, 9]);
  });

  test('a game added days later still counts on the night it was played', () {
    final stats = StatsEngine(store);
    final game = store.allGames.firstWhere((g) => g.number == 1);
    DateTime when() => stats.gameLog(p['Di']!.id).firstWhere((l) => l.game.id == game.id).when;
    expect(when(), DateTime(2026, 12, 15, 19, 1));
    store.saveGame(game..startedAt = DateTime(2026, 12, 16, 0, 40));
    expect(when(), DateTime(2026, 12, 16, 0, 40), reason: 'past midnight is still that night');
    store.saveGame(game..startedAt = DateTime(2026, 12, 17, 14, 58));
    expect(when(), DateTime(2026, 12, 15, 0, 1));
  });
}
