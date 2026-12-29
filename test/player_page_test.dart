import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nong9live/data/app_store.dart';
import 'package:nong9live/logic/format.dart';
import 'package:nong9live/logic/stats.dart';
import 'package:nong9live/models/game.dart';
import 'package:nong9live/models/game_day.dart';
import 'package:nong9live/models/game_event.dart';
import 'package:nong9live/models/player.dart';
import 'package:nong9live/models/team.dart';
import 'package:nong9live/screens/players/player_detail_screen.dart';
import 'package:nong9live/widgets/common.dart';
import 'package:provider/provider.dart';

import 'helpers.dart';

/// Dark (Ann, Bo) plays Light (Cy, Di), to 11.
void main() {
  late AppStore store;
  late StatsEngine stats;
  late Map<String, Player> p;
  late Team dark, light;

  Game play(int number, List<(String, String?, int)> baskets, {int? to = 11}) {
    final start = DateTime(2026, 12, 15, 19, 10 * number);
    final g = Game(
      id: newId(),
      gameDayId: store.gameDays.first.id,
      number: number,
      createdAt: start,
      startedAt: start,
      status: GameStatus.finished,
      rules: GameRules(targetScore: to),
      teams: [dark.toSide(), light.toSide()],
    );
    store.saveGame(g);
    final log = Scorer(store, g, start: start);
    for (final (scorer, passer, worth) in baskets) {
      final shot = log.log(p[scorer], worth == 3 ? EventType.outsideMade : EventType.insideMade);
      if (passer != null) log.log(p[passer], EventType.assist, linkedId: shot.id);
    }
    return g;
  }

  /// Ann scores 6 (one three off Bo), Bo 5; Bo hits the winner at 9-2.
  const win = [
    ('Ann', 'Bo', 3), ('Cy', 'Di', 2), ('Ann', null, 3), ('Bo', 'Ann', 3), ('Bo', 'Ann', 2), //
  ];

  setUp(() async {
    store = await freshStore();
    stats = StatsEngine(store);
    p = {for (final n in ['Ann', 'Bo', 'Cy', 'Di', 'New']) n: addPlayer(store, n)};
    dark = Team(id: newId(), name: 'Dark', colorValue: 0xFF111111, playerIds: [p['Ann']!.id, p['Bo']!.id]);
    light = Team(id: newId(), name: 'Light', colorValue: 0xFFEEEEEE, playerIds: [p['Cy']!.id, p['Di']!.id]);
    store
      ..saveTeam(dark)
      ..saveTeam(light)
      ..saveGameDay(GameDay(id: newId(), date: DateTime(2026, 12, 15)));
  });

  test('points created: own points plus points off their passes', () {
    play(1, win);
    StatLine of(String n) => stats.career(p[n]!.id);
    expect((of('Ann').pts, of('Ann').assistPts, of('Ann').created), (6, 5, 11));
    expect((of('Bo').pts, of('Bo').assistPts, of('Bo').created), (5, 3, 8));
    expect(of('Di').created, 2, reason: 'no points, one pass for two');
  });

  test('winning shots only count in games to a score', () {
    play(1, win);
    int bo() => stats.career(p['Bo']!.id).winners;
    expect(bo(), 1);
    play(2, win, to: null);
    play(3, win.sublist(0, 4)); // stopped at 9-2: nobody hit a winner
    expect(bo(), 1);
    play(4, [...win.sublist(0, 4), ('Cy', null, 3), ('Ann', null, 3)]);
    expect(stats.career(p['Cy']!.id).winners, 0);
    expect(stats.career(p['Ann']!.id).winners, 1);
  });

  test('crew rank needs the minimum number of games; ties share a place', () {
    double ppg(StatLine l) => l.per(l.pts);
    play(1, win);
    play(2, win);
    expect(stats.rank(p['Ann']!.id, ppg), isNull);
    play(3, win);
    expect(
      [for (final n in ['Ann', 'Bo', 'Cy', 'Di', 'New']) stats.rank(p[n]!.id, ppg)],
      [(1, 4), (2, 4), (3, 4), (4, 4), null],
    );
    expect(stats.rank(p['Cy']!.id, (l) => l.per(l.ast)), (4, 4));
    expect([for (final n in ['Ann', 'Bo', 'Di']) stats.rank(p[n]!.id, (l) => l.wins.toDouble())], [(1, 4), (1, 4), (3, 4)]);
    expect([for (final n in [1, 2, 3, 4, 11, 12, 13, 21, 22, 103, 112]) ordinal(n)].join(' '),
        '1st 2nd 3rd 4th 11th 12th 13th 21st 22nd 103rd 112th');
  });

  test('connections and records against each team', () {
    play(1, win);
    play(2, win);
    final ann = stats.connections(p['Ann']!.id);
    expect([for (final (x, n) in ann.to) (x.name, n)], [('Bo', 4)]);
    expect([for (final (x, n) in ann.from) (x.name, n)], [('Bo', 2)]);
    expect(stats.connections(p['Cy']!.id).to, isEmpty);
    final [(team, line)] = stats.versus(p['Ann']!.id);
    expect((team.name, line.gp, line.wins, line.losses, line.pts), ('Light', 2, 2, 0, 12));
    expect(stats.versus(p['New']!.id), isEmpty);

    // Bo subs for Light against Bo's own team: it counts for Bo, but Dark isn't an opponent.
    final g = play(3, win);
    g.teams[0].playerIds.remove(p['Bo']!.id);
    g.teams[1].playerIds.add(p['Bo']!.id);
    store.saveGame(g);
    expect(stats.career(p['Bo']!.id).gp, 3);
    expect([for (final (t, l) in stats.versus(p['Bo']!.id)) (t.name, l.gp)], [('Light', 2)]);
  });

  testWidgets('stat boxes shrink long text to one line and stay the same height', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Row(
          children: [
            SizedBox(width: 90, child: StatBox(label: 'PTS', value: '6', sub: '1st of 4')),
            SizedBox(width: 90, child: StatBox(label: 'Game winners', value: '1', sub: 'winning baskets')),
          ],
        ),
      ),
    );
    final [a, b] = [for (final e in find.byType(StatBox).evaluate()) e.size!];
    expect(a, b);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the player page shows them, at a phone\'s width', (tester) async {
    for (var i = 1; i <= 5; i++) {
      play(i, win);
    }
    Future<void> open(String name) async {
      tester.view.physicalSize = const Size(1080, 9000);
      tester.view.devicePixelRatio = 2.75;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MultiProvider(
          key: ValueKey(name + store.allGames.length.toString()),
          providers: [
            ChangeNotifierProvider.value(value: store),
            Provider(create: (_) => StatsEngine(store)),
          ],
          child: MaterialApp(home: PlayerDetailScreen(playerId: p[name]!.id)),
        ),
      );
      await tester.pumpAndSettle();
    }

    await open('Ann');
    expect(find.text('CREATED'), findsNWidgets(1));
    expect(find.text('11.0'), findsOneWidget);
    expect(find.text('1st of 4'), findsNWidgets(5), reason: 'points and assists, total and per game, and created');
    expect(
      [for (final b in tester.widgetList<StatBox>(find.byType(StatBox))) '${b.label} ${b.value}'],
      ['PTS 30', 'AST 10', 'Record 5-0', 'PPG 6.0', 'APG 2.0', 'Created 11.0', '2PM 0', '3PM 10', 'Game winners 0'],
    );
    expect(find.text('100% of 5 games'), findsOneWidget);
    expect(find.textContaining('LAST 5 GAMES'), findsNothing, reason: 'five games are all of them');
    expect(find.text('Sets up most'), findsOneWidget);
    expect(find.text('10 baskets'), findsOneWidget);
    expect(find.text('AGAINST EACH TEAM'), findsOneWidget);

    play(6, [('Cy', 'Di', 3)]);
    await open('Ann');
    expect(find.text('LAST 5 GAMES'), findsOneWidget);
    expect(find.text('4.8 PPG'), findsOneWidget);
    expect(find.text('usually 5.0'), findsOneWidget);

    await open('New');
    for (final gone in ['CONNECTIONS', 'AGAINST EACH TEAM', 'LAST 5 GAMES', 'CREATED']) {
      expect(find.text(gone), findsNothing, reason: gone);
    }
    expect(tester.takeException(), isNull);
  });
}
