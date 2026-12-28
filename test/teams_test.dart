import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nong9live/data/app_store.dart';
import 'package:nong9live/logic/stats.dart';
import 'package:nong9live/models/game.dart';
import 'package:nong9live/models/game_day.dart';
import 'package:nong9live/models/game_event.dart';
import 'package:nong9live/models/player.dart';
import 'package:nong9live/models/team.dart';
import 'package:nong9live/screens/game/team_builder_screen.dart';
import 'package:nong9live/screens/players/players_screen.dart';
import 'package:nong9live/screens/runs/game_day_form.dart';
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
  late StatsEngine stats;
  late Map<String, Player> p; // by name
  late Team black, white, red;

  /// Three set teams of two: Black (Jay, Danny), White (Chris, Sam), Red (Alex, Kim).
  Future<void> setUpTeams() async {
    store = await freshStore();
    store.settings.keepScreenOn = false;
    store.settings.announcer = false;
    stats = StatsEngine(store);
    p = {
      for (final n in ['Jay', 'Danny', 'Chris', 'Sam', 'Alex', 'Kim', 'Lee']) n: addPlayer(store, n),
    };
    Team make(String name, int color, List<String> names) {
      final t = Team(id: newId(), name: name, colorValue: color, playerIds: [for (final n in names) p[n]!.id]);
      store.saveTeam(t);
      return t;
    }

    black = make('Black', 0xFF2B2B2B, ['Jay', 'Danny']);
    white = make('White', 0xFFF1F1F1, ['Chris', 'Sam']);
    red = make('Red', 0xFFE53935, ['Alex', 'Kim']);
  }

  GameDay run({List<String>? here}) =>
      store.createGameDay(date: DateTime(2026, 12, 15), attendeeIds: [for (final n in here ?? p.keys) p[n]!.id]);

  /// A finished game between two set teams, [winner] scoring 11 to [loserPts].
  /// [a] plays in black and [b] in white unless [shirts] says otherwise.
  Game play(GameDay day, Team a, Team b, {required Team winner, int loserPts = 5, List<int>? shirts}) {
    final sh = shirts ?? [shirtBlack, shirtWhite];
    final g = store.createGame(
      gameDayId: day.id,
      teams: [a.toSide()..colorValue = sh[0], b.toSide()..colorValue = sh[1]],
      rules: GameRules(),
    );
    final s = Scorer(store, g);
    final w = winner == a ? 0 : 1;
    s.log(null, EventType.ftMade, team: w);
    for (var i = 0; i < 5; i++) {
      s.log(null, EventType.insideMade, team: w);
    }
    for (var i = 0; i < loserPts; i++) {
      s.log(null, EventType.ftMade, team: 1 - w);
    }
    store.finishGame(g);
    return g;
  }

  test('a team keeps its players and colors; sides remember their team', () {
    final t = Team(id: 't', name: 'Black', colorValue: 0xFF000000, playerIds: ['a', 'b'], archived: true);
    final back = Team.fromJson(t.toJson());
    expect(
      [back.name, back.colorValue, back.playerIds, back.archived],
      [
        'Black',
        0xFF000000,
        ['a', 'b'],
        true,
      ],
    );
    final side = t.toSide(present: {'b', 'c'});
    expect(side.playerIds, ['b']);
    expect(TeamSide.fromJson(side.toJson()).teamId, 't');
    expect(TeamSide(name: 'x', colorValue: 0).toJson().containsKey('teamId'), isFalse);
  });

  test('a player is on one team at a time', () async {
    await setUpTeams();
    red.playerIds.add(p['Jay']!.id);
    store.saveTeam(red);
    expect(store.teamOf(p['Jay']!.id)?.id, red.id);
    expect(black.playerIds, [p['Danny']!.id]);
    expect(store.teamOf(p['Lee']!.id), isNull);
  });

  test('a team that played is retired, not deleted; a new season retires them all', () async {
    await setUpTeams();
    final day = run();
    play(day, black, white, winner: black);
    store.deleteTeam(red.id); // never played
    expect(store.team(red.id), isNull);
    store.deleteTeam(white.id);
    expect(store.team(white.id)?.archived, isTrue);
    expect(store.teams.map((t) => t.name), ['Black']);
    store.retireTeams();
    expect(store.teams, isEmpty);
    expect(store.pastTeams.map((t) => t.name).toSet(), {'Black', 'White'});
    expect(store.teamOf(p['Jay']!.id), isNull, reason: 'free for the new teams');
  });

  test('records and standings count only the games each team played', () async {
    await setUpTeams();
    final day = run();
    play(day, black, white, winner: black, loserPts: 5); // Black 11-5
    play(day, black, red, winner: red, loserPts: 9); // Red 11-9
    play(day, red, white, winner: red, loserPts: 2); // Red 11-2

    final r = stats.teamRecord(black);
    expect([r.wins, r.losses, r.pointsFor, r.pointsAgainst], [1, 1, 20, 16]);
    expect(r.label, '1–1');
    expect(stats.standings().map((x) => x.team.name), ['Red', 'Black', 'White']);
  });

  test('a game between mixed sides counts for its players but for no team', () async {
    await setUpTeams();
    final day = run();
    play(day, black, white, winner: black);
    final before = stats.teamRecord(black).label;
    final g = store.createGame(
      gameDayId: day.id,
      teams: [
        TeamSide(name: 'White', colorValue: shirtWhite, playerIds: [p['Jay']!.id, p['Danny']!.id, p['Chris']!.id]),
        TeamSide(name: 'Black', colorValue: shirtBlack, playerIds: [p['Alex']!.id, p['Kim']!.id, p['Sam']!.id]),
      ],
      rules: GameRules(),
    );
    Scorer(store, g).log(p['Jay']!, EventType.outsideMade);
    store.finishGame(g);

    expect(stats.teamRecord(black).label, before);
    expect(stats.teamRecord(red).gp, 0);
    // The two set teams' game only: no rows for the made-up sides.
    expect([for (final r in stats.dayTeams(day.id)) (r.team?.id, r.gp)], [(black.id, 1), (white.id, 1)]);
    final jay = stats.gameLog(p['Jay']!.id).first;
    expect([jay.game.id, jay.line.pts, jay.line.wins], [g.id, 3, 1]);
  });

  test('next up: winner stays, the team that waited longest comes on', () async {
    await setUpTeams();
    final day = run();
    expect(stats.nextMatchup(day.id)?.map((t) => t.name), ['Black', 'White']);
    play(day, black, white, winner: white);
    expect(stats.nextMatchup(day.id)?.map((t) => t.name), ['White', 'Red']); // Red sat out
    play(day, white, red, winner: white);
    expect(stats.nextMatchup(day.id)?.map((t) => t.name), ['White', 'Black']); // Black waited longest
    // Teams with nobody here are skipped; one team alone has no matchup.
    expect(stats.nextMatchup(run(here: ['Jay', 'Chris']).id)?.map((t) => t.name), ['Black', 'White']);
    expect(stats.nextMatchup(run(here: ['Jay', 'Danny', 'Lee']).id), isNull);
  });

  test('shirts: black vs white to start; the winner keeps its shirt, the next team takes the loser\'s', () async {
    await setUpTeams();
    final day = run();
    String shirts() => stats.nextSides(day.id)!.map((s) => '${s.name} in ${shirtName(s.colorValue)}').join(', ');
    expect(shirts(), 'Black in Black, White in White');
    play(day, black, white, winner: white); // White won in white
    expect(shirts(), 'White in White, Red in Black');
    play(day, white, red, winner: red, shirts: [shirtWhite, shirtBlack]); // Red won in black
    expect(shirts(), 'Red in Black, Black in White');
    expect(stats.nextSides(day.id)!.first.teamId, red.id);
  });

  testWidgets('team builder starts on the next matchup, with only who is here', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.6;
    addTearDown(tester.view.reset);
    late GameDay day;
    await tester.runAsync(() async {
      await setUpTeams();
      day = run(here: ['Jay', 'Danny', 'Chris', 'Alex', 'Kim', 'Lee']); // Sam is out
    });
    await tester.pumpWidget(host(store, TeamBuilderScreen(dayId: day.id)));
    await frames(tester);

    expect(find.text('Your teams: tap two for the matchup'), findsOneWidget);
    expect(find.textContaining('1 not here'), findsOneWidget); // White without Sam

    // Swap White out for Red.
    await tester.tap(find.widgetWithText(FilterChip, 'White'));
    await frames(tester);
    await tester.tap(find.widgetWithText(FilterChip, 'Red'));
    await frames(tester);

    // Red takes White's place in the white shirt; then the teams swap shirts.
    await tester.ensureVisible(find.text('Swap shirts'));
    await tester.tap(find.text('Swap shirts'));
    await frames(tester);

    await tester.tap(find.textContaining('Tip off'));
    await frames(tester);
    final g = store.gamesFor(day.id).single;
    expect(g.teams.map((s) => s.teamId), [black.id, red.id]);
    expect(g.teams.map((s) => s.name), ['Black', 'Red']);
    expect(g.teams.map((s) => shirtName(s.colorValue)), ['White', 'Black']);
    expect(g.teams[0].playerIds.toSet(), {p['Jay']!.id, p['Danny']!.id});
    expect(g.teams[1].playerIds.toSet(), {p['Alex']!.id, p['Kim']!.id});

    await tester.pumpWidget(const SizedBox());
    await frames(tester, 20);
  });

  testWidgets('players to pick from are grouped by team, and stay put when picked', (tester) async {
    tester.view.physicalSize = const Size(1080, 4200);
    tester.view.devicePixelRatio = 2.6;
    addTearDown(tester.view.reset);
    late GameDay day;
    await tester.runAsync(() async {
      await setUpTeams();
      day = run(here: ['Lee', 'Kim', 'Chris', 'Alex', 'Jay', 'Danny']); // Sam is out
    });
    await tester.pumpWidget(host(store, TeamBuilderScreen(dayId: day.id)));
    await frames(tester);

    // Everything in the list, top to bottom.
    List<String> list() {
      final at = {
        for (final s in ['Black · 2', 'White · 1', 'White · 2', 'Red · 2', 'No team · 1', ...p.keys])
          if (find.text(s).evaluate().isNotEmpty) s: tester.getTopLeft(find.text(s)).dy,
      };
      return at.keys.toList()..sort((a, b) => at[a]!.compareTo(at[b]!));
    }

    const grouped = ['Black · 2', 'Danny', 'Jay', 'White · 1', 'Chris', 'Red · 2', 'Alex', 'Kim', 'No team · 1', 'Lee'];
    expect(list(), grouped);
    await tester.tap(find.text('Lee'));
    await frames(tester);
    expect(list(), grouped, reason: 'nobody jumps around while you pick');

    await tester.tap(find.text('Show whole roster'));
    await frames(tester);
    expect(list().sublist(3, 6), ['White · 2', 'Chris', 'Sam']);

    await tester.pumpWidget(const SizedBox());
    await frames(tester, 20);
  });

  test('a side of mostly subs plays as the team they are from', () async {
    await setUpTeams();
    TeamSide side(Team? t, List<String> names) =>
        TeamSide(name: t?.name ?? 'Black', colorValue: shirtBlack, teamId: t?.id, playerIds: [for (final n in names) p[n]!.id]);
    List<String> named(TeamSide a, TeamSide b) {
      store.nameByMostPlayers([a, b]);
      expect(a.colorValue, shirtBlack, reason: 'shirts stay');
      return [a.name, b.name];
    }

    final sides = [side(black, ['Jay', 'Danny']), side(white, ['Chris', 'Alex', 'Kim'])];
    expect(named(sides[0], sides[1]), ['Black', 'Red']);
    expect(sides[1].teamId, red.id, reason: 'so its record gets the game');
    expect(named(side(black, ['Jay', 'Chris']), side(red, ['Alex', 'Lee'])), ['Black', 'Red'], reason: 'a tie');
    expect(named(side(black, ['Chris', 'Sam', 'Jay']), side(white, ['Danny'])), ['White', 'Black'], reason: 'both');
    expect(named(side(black, ['Chris']), side(white, ['Sam', 'Lee'])), ['Black', 'White'], reason: 'never one team twice');
    expect(named(side(null, ['Chris', 'Sam']), side(red, ['Alex'])), ['Black', 'Red'], reason: 'pickup side');
    expect(named(side(black, []), side(red, ['Lee'])), ['Black', 'Red']);
    store.retireTeams();
    expect(named(side(black, ['Chris', 'Sam']), side(red, ['Alex'])), ['Black', 'Red'], reason: 'an earlier season');
  });

  testWidgets('setting up a game: the name follows as subs come in', (tester) async {
    tester.view.physicalSize = const Size(1080, 4200);
    tester.view.devicePixelRatio = 2.6;
    addTearDown(tester.view.reset);
    late GameDay day;
    await tester.runAsync(() async {
      await setUpTeams();
      day = run(here: ['Jay', 'Danny', 'Chris', 'Alex', 'Kim']); // Sam is out: Red's two fill in for White
    });
    await tester.pumpWidget(host(store, TeamBuilderScreen(dayId: day.id)));
    await frames(tester);
    expect(find.textContaining('A side plays as the team most of its players are on.'), findsOneWidget);
    for (final n in ['Alex', 'Kim']) {
      await tester.tap(find.bySemanticsLabel('$n: White'));
      await frames(tester);
    }
    await tester.tap(find.textContaining('Tip off'));
    await frames(tester);
    final g = store.gamesFor(day.id).single;
    expect(g.teams.map((s) => s.teamId), [black.id, red.id]);
    expect(g.teams[1].playerIds.toSet(), {for (final n in ['Chris', 'Alex', 'Kim']) p[n]!.id});

    await tester.pumpWidget(const SizedBox());
    await frames(tester, 20);
  });

  test('without teams, everyone is in one list by name', () async {
    await setUpTeams();
    store.retireTeams();
    final [(team, everyone)] = store.byTeam(store.players);
    expect(team, isNull);
    expect(everyone.map((x) => x.name), ['Alex', 'Chris', 'Danny', 'Jay', 'Kim', 'Lee', 'Sam']);
  });

  testWidgets('making a team on the Teams screen; picking a player moves them', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.6;
    addTearDown(tester.view.reset);
    await tester.runAsync(setUpTeams);
    await tester.pumpWidget(host(store, const PlayersScreen()));
    await frames(tester);
    await tester.tap(find.text('Teams'));
    await frames(tester);
    expect(find.text('NO TEAM · 1'), findsOneWidget); // Lee

    await tester.tap(find.text('New team'));
    await frames(tester);
    await tester.enterText(find.widgetWithText(TextField, 'Team name'), 'Blue');
    await tester.tap(find.text('Lee'));
    await tester.tap(find.text('Kim'));
    await tester.pump();
    expect(find.text('Moves from Red'), findsOneWidget);
    await tester.tap(find.text('Create team'));
    await frames(tester);

    final blue = store.teams.singleWhere((t) => t.name == 'Blue');
    expect(blue.playerIds.toSet(), {p['Lee']!.id, p['Kim']!.id});
    expect(red.playerIds, [p['Alex']!.id]);
    expect(find.text('NO TEAM · 1'), findsNothing);
  });

  testWidgets("who's here: tick a whole team at once", (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.6;
    addTearDown(tester.view.reset);
    await tester.runAsync(setUpTeams);
    await tester.pumpWidget(host(store, const GameDayFormScreen()));
    await frames(tester);
    // Everyone starts checked in; clear, then add just Red.
    await tester.tap(find.text('Clear'));
    await frames(tester);
    expect(find.text('Red · 0/2 here'), findsOneWidget);
    final redHeader = find.ancestor(of: find.text('Red · 0/2 here'), matching: find.byType(Row));
    await tester.tap(find.descendant(of: redHeader, matching: find.text('All')));
    await frames(tester);
    expect(find.text('Red · 2/2 here'), findsOneWidget);
    expect(find.text('Black · 0/2 here'), findsOneWidget);
    expect(find.text('No team · 0/1 here'), findsOneWidget);
  });
}
