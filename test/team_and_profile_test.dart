import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nong9live/data/app_store.dart';
import 'package:nong9live/logic/format.dart';
import 'package:nong9live/logic/play_style.dart';
import 'package:nong9live/logic/stats.dart';
import 'package:nong9live/models/app_settings.dart';
import 'package:nong9live/models/game.dart';
import 'package:nong9live/models/game_day.dart';
import 'package:nong9live/models/game_event.dart';
import 'package:nong9live/models/player.dart';
import 'package:nong9live/models/team.dart';
import 'package:nong9live/screens/game/game_summary_screen.dart';
import 'package:nong9live/screens/players/player_detail_screen.dart';
import 'package:nong9live/screens/players/players_screen.dart';
import 'package:nong9live/screens/runs/game_day_screen.dart';
import 'package:nong9live/screens/stats/stats_screen.dart';
import 'package:nong9live/screens/teams/team_screen.dart';
import 'package:nong9live/widgets/game_widgets.dart';
import 'package:provider/provider.dart';

import 'helpers.dart';

Widget host(AppStore store, Widget child) => MultiProvider(
  providers: [
    ChangeNotifierProvider.value(value: store),
    Provider(create: (_) => StatsEngine(store)),
  ],
  child: MaterialApp(home: child),
);

/// Three teams of two over two nights. Sam (Red) subs for Dark once.
void main() {
  late AppStore store;
  late StatsEngine stats;
  late Map<String, Player> p;
  late Map<String, Team> t;
  late GameDay dec8, dec15;

  /// [baskets]: scorer, passer (or null), worth.
  Game play(GameDay day, int number, String a, String b, List<(String, String?, int)> baskets, {List<String>? aSide}) {
    final start = day.date.add(Duration(hours: 19, minutes: 10 * number));
    final game = Game(
      id: newId(),
      gameDayId: day.id,
      number: number,
      createdAt: start,
      startedAt: start,
      status: GameStatus.finished,
      rules: GameRules(),
      teams: [
        for (final n in [a, b])
          TeamSide(
            name: n,
            colorValue: t[n]!.colorValue,
            teamId: t[n]!.id,
            playerIds: n == a && aSide != null ? [for (final x in aSide) p[x]!.id] : [...t[n]!.playerIds],
          ),
      ],
    );
    store.saveGame(game);
    final log = Scorer(store, game, start: start);
    for (final (scorer, passer, worth) in baskets) {
      final shot = log.log(p[scorer], worth == 3 ? EventType.outsideMade : EventType.insideMade);
      if (passer != null) log.log(p[passer], EventType.assist, linkedId: shot.id);
    }
    return game;
  }

  setUp(() async {
    store = await freshStore();
    stats = StatsEngine(store);
    p = {for (final n in ['Ann', 'Bo', 'Cy', 'Di', 'Sam', 'Tia', 'New']) n: addPlayer(store, n)};
    t = {};
    for (final (name, color, side) in [
      ('Dark', 0xFF111111, ['Ann', 'Bo']),
      ('Light', 0xFFEEEEEE, ['Cy', 'Di']),
      ('Red', 0xFFE53935, ['Sam', 'Tia']),
    ]) {
      t[name] = Team(id: newId(), name: name, colorValue: color, playerIds: [for (final n in side) p[n]!.id]);
      store.saveTeam(t[name]!);
    }
    dec8 = GameDay(id: newId(), date: DateTime(2026, 12, 8));
    dec15 = GameDay(id: newId(), date: DateTime(2026, 12, 15));
    store
      ..saveGameDay(dec8)
      ..saveGameDay(dec15);
    // Dec 8: Light beats Dark. Dec 15: Dark beats Light twice (once with Sam subbing for Bo), Red beats Light.
    play(dec8, 1, 'Dark', 'Light', [('Ann', 'Bo', 3), ('Cy', null, 2), ('Cy', null, 2)]);
    play(dec15, 1, 'Dark', 'Light', [('Ann', 'Bo', 3), ('Ann', 'Bo', 3), ('Cy', null, 2)]);
    play(dec15, 2, 'Dark', 'Light', [('Ann', 'Sam', 3), ('Sam', null, 2)], aSide: ['Ann', 'Sam']);
    play(dec15, 3, 'Red', 'Light', [('Sam', 'Tia', 2)]);
  });

  Future<void> open(WidgetTester tester, Widget screen) async {
    tester.view.physicalSize = const Size(1080, 6000);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(host(store, screen));
    await tester.pumpAndSettle();
  }

  group('team page', () {
    testWidgets('games sit under the date they were played, newest first, with the night\'s record', (tester) async {
      await open(tester, TeamScreen(teamId: t['Dark']!.id));
      // With the year once it's over.
      double top(GameDay day) => tester.getTopLeft(find.text(formatDayYear(day.date))).dy;
      final late = top(dec15), early = top(dec8);
      expect(late, lessThan(early));
      expect(find.text('2–0'), findsOneWidget);
      expect(find.text('0–1'), findsOneWidget);
    });

    testWidgets('subs are not listed, but their games count for the team', (tester) async {
      await open(tester, TeamScreen(teamId: t['Dark']!.id));
      expect(find.text('Ann'), findsOneWidget);
      expect(find.textContaining('Sam'), findsNothing);
      expect(find.textContaining("Subs aren't listed"), findsOneWidget);
      expect(find.text('2–1'), findsOneWidget, reason: 'the sub game is a win');
      // Sam's own page has both the sub game and the Red game.
      expect(stats.career(p['Sam']!.id).pts, 4);
    });

    testWidgets('no note about subs when there were none', (tester) async {
      await open(tester, TeamScreen(teamId: t['Red']!.id));
      expect(find.textContaining("Subs aren't listed"), findsNothing);
    });
  });

  group('game day', () {
    test('team results: most wins first, with games played', () {
      expect(
        [for (final r in stats.dayTeams(dec15.id)) (r.name, r.gp, r.wins, r.losses, r.diff)],
        [('Dark', 2, 2, 0, 9), ('Red', 1, 1, 0, 2), ('Light', 3, 0, 3, -11)],
      );
    });

    testWidgets('sides made up for one game are not teams, so they are left out', (tester) async {
      final g = store.allGames.firstWhere((g) => g.gameDayId == dec8.id);
      g.teams[0].teamId = null;
      store.saveGame(g);
      expect(stats.dayTeams(dec8.id).map((r) => r.name), [g.teams[1].name]);

      g.teams[1].teamId = null;
      store.saveGame(g);
      expect(stats.dayTeams(dec8.id), isEmpty);
      await open(tester, GameDayScreen(dayId: dec8.id));
      expect(find.text('TEAM RESULTS'), findsNothing);
      expect(find.text('GAMES'), findsOneWidget);
    });

    testWidgets('are on the game day page', (tester) async {
      await open(tester, GameDayScreen(dayId: dec15.id));
      expect(find.text('TEAM RESULTS'), findsOneWidget);
      expect(find.text('+9'), findsOneWidget);
    });
  });

  testWidgets('the box score has only what is written down for every game', (tester) async {
    final g = store.allGames.firstWhere((g) => g.gameDayId == dec15.id && g.number == 2);
    await open(tester, GameSummaryScreen(gameId: g.id));
    for (final shown in ['PTS', 'AST', '3PM']) {
      expect(find.text(shown), findsNWidgets(2), reason: shown);
    }
    for (final hidden in ['TO', 'PF', 'FG', '3P', 'FT', 'REB']) {
      expect(find.text(hidden), findsNothing, reason: hidden);
    }
    // The table fills the card: the last column ends near its right edge.
    final card = tester.getRect(find.byType(BoxScoreTable).first);
    expect(card.right - tester.getRect(find.text('3PM').first).right, inInclusiveRange(8, 40));
  });

  testWidgets('the points chart has the dates under it', (tester) async {
    await open(tester, PlayerDetailScreen(playerId: p['Ann']!.id));
    expect(find.text('Dec 8'), findsOneWidget);
    expect(find.text('Dec 15'), findsOneWidget);
  });

  group('rebounds, steals and blocks', () {
    setUp(() {
      final g = store.allGames.firstWhere((g) => g.gameDayId == dec15.id && g.number == 1);
      final log = Scorer(store, g, start: DateTime(2026, 12, 15, 20));
      for (var i = 0; i < 40; i++) {
        log.log(p['Bo'], EventType.rebound);
      }
      log
        ..log(p['Bo'], EventType.steal)
        ..log(p['Bo'], EventType.block);
      for (final x in store.gamesFor(dec15.id)) {
        store.saveGame(x..extrasTagged = true);
      }
    });

    test('stay out of the stats and MVPs until turned on, and nothing is lost', () {
      final g = store.allGames.firstWhere((g) => g.gameDayId == dec15.id && g.number == 1);
      expect(AppSettings().trackExtras, isFalse);
      expect([stats.career(p['Bo']!.id).reb, stats.boxScore(g).mvpId], [0, p['Ann']!.id]);
      store.settings.trackExtras = true;
      store.saveSettings();
      final bo = stats.career(p['Bo']!.id);
      expect([bo.reb, bo.stl, bo.blk, stats.boxScore(g).mvpId], [40, 1, 1, p['Bo']!.id]);
      expect(stats.records().map((r) => r.label), containsAllInOrder(['Most points', 'Most assists', 'Most threes', 'Most rebounds', 'Most steals', 'Most blocks']));
    });

    test('the setting is shared with the crew; older apps leave it alone', () {
      final s = AppSettings()..trackExtras = true;
      expect(AppSettings.fromJson(s.toJson()).trackExtras, isTrue);
      expect(s.deviceJson().containsKey('trackExtras'), isFalse);
      s.applyCrewJson({'minGamesForLeaders': 4});
      expect(s.trackExtras, isTrue);
      s.applyCrewJson({'trackExtras': false});
      expect(s.trackExtras, isFalse);
    });

    for (final on in [false, true]) {
      testWidgets('${on ? 'show' : 'are hidden'} on every screen when ${on ? 'on' : 'off'}', (tester) async {
        store.settings.trackExtras = on;
        store.saveSettings();
        final some = on ? findsWidgets : findsNothing;
        await open(tester, PlayerDetailScreen(playerId: p['Bo']!.id));
        for (final s in ['RPG', 'SPG', 'BPG']) {
          expect(find.text(s), some, reason: s);
        }
        await open(tester, TeamScreen(teamId: t['Dark']!.id));
        expect(find.textContaining('RPG'), some);
        expect(find.textContaining('REB'), some);
        if (on) expect(find.textContaining(RegExp(r'PPG · .* APG · .* RPG')), findsWidgets);
        await open(tester, GameDayScreen(dayId: dec15.id));
        expect(find.textContaining('REB'), some);
        if (on) {
          expect(find.textContaining(RegExp(r'PTS · .* AST · .* REB')), findsWidgets);
          expect(find.textContaining(RegExp(r'REB · .* AST')), findsNothing);
          for (final labels in [
            ['🏀 PTS', '🎯 AST', '🧲 REB'],
            ['W-L', 'PTS', 'AST', 'REB'],
          ]) {
            final at = [for (final s in labels) tester.getCenter(find.text(s).first).dx];
            expect(at, [...at]..sort(), reason: '$labels');
          }
        }
        await open(tester, const StatsScreen());
        expect(find.text('Most rebounds'), some);
        await open(tester, const PlayersScreen());
        await tester.drag(find.byType(ChoiceChip).first, const Offset(-900, 0));
        await tester.pumpAndSettle();
        expect(find.textContaining('RPG'), some);
      });
    }
  });

  group('play style', () {
    test('comes from the games, measured against the best in the crew', () {
      final styles = CrewStyles(stats);
      final ann = styles.of(p['Ann']!.id)!;
      expect(ann.levels[StyleAxis.threes], 10);
      expect(ann.leads, containsAll([StyleAxis.scoring, StyleAxis.threes]));
      // Ann: 12 of Dark's 14 points, every basket off a pass.
      expect(ann.tags.map((x) => x.label), ['Go-to scorer', 'Carries the offense', 'Three-point threat']);
      expect(ann.tags[1].why, startsWith('86%'));
      expect(ann.tags.first.why, '4.0 points a game, #1 in the crew');
      expect(ann.levels.keys, isNot(contains(StyleAxis.defense)));
      expect(ann.leads, contains(StyleAxis.offPass));
      expect([ann.line.assisted, ann.line.solo], [ann.line.fgm, 0], reason: 'every basket off a pass');
    });

    test('waits for enough games, and counts newcomers as average when balancing teams', () {
      final styles = CrewStyles(stats);
      expect(styles.of(p['Bo']!.id), isNull, reason: 'two games, needs three');
      expect(styles.of(p['New']!.id), isNull);
      final known = [for (final n in ['Ann', 'Cy', 'Di']) styles.strength(p[n]!)];
      expect(styles.strength(p['New']!), closeTo(known.reduce((a, b) => a + b) / 3, 1e-9));
      expect(styles.strength(p['Ann']!), greaterThan(styles.strength(p['Di']!)));
    });

    testWidgets('page: play style and what the numbers say, or how many games to go', (tester) async {
      await open(tester, PlayerDetailScreen(playerId: p['Ann']!.id));
      expect(find.text('PLAY STYLE'), findsOneWidget);
      expect(find.text('Three-point threat'), findsOneWidget);
      expect(find.text('FG%'), findsNothing, reason: 'no misses recorded, so it would read 100%');
      expect(find.text('3PM'), findsOneWidget);
      await open(tester, PlayerDetailScreen(playerId: p['New']!.id));
      expect(find.textContaining('after 3 games (0 so far)'), findsOneWidget);
    });
  });
}
