import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nong9live/cloud/ai_jobs.dart';
import 'package:nong9live/data/app_store.dart';
import 'package:nong9live/logic/draft_review.dart';
import 'package:nong9live/logic/stats.dart';
import 'package:nong9live/models/ai_draft.dart';
import 'package:nong9live/models/game.dart';
import 'package:nong9live/models/game_day.dart';
import 'package:nong9live/models/game_event.dart';
import 'package:nong9live/models/player.dart';
import 'package:nong9live/models/team.dart';
import 'package:nong9live/screens/game/game_summary_screen.dart';
import 'package:nong9live/screens/game/team_builder_screen.dart';
import 'package:nong9live/screens/review/draft_review_screen.dart';
import 'package:nong9live/services/announcer.dart';
import 'package:nong9live/services/sound_service.dart';
import 'package:provider/provider.dart';

import 'helpers.dart';

class _Jobs implements AiJobBackend {
  AiJob? job;
  final requests = <(String, String)>[];
  @override
  Stream<AiJob?> watch(String gameId) => Stream.value(job);
  @override
  Stream<Map<String, AiJob>> watchAll() => const Stream.empty();
  @override
  Future<void> request(String gameId, {required String videoId}) async => requests.add((gameId, videoId));
  final cancelled = <String>[];
  @override
  Future<void> cancel(String gameId) async => cancelled.add(gameId);
}

class _Quiet extends SoundService {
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

void main() {
  late AppStore store;
  late StatsEngine stats;
  late _Jobs jobs;
  late GameDay day;
  late Map<String, Player> p;
  late Team kenny, yamamoto, desmond;

  /// Three set teams of two on a night that's over.
  Future<void> setUpNight() async {
    store = await freshStore();
    stats = StatsEngine(store);
    jobs = _Jobs();
    p = {
      for (final n in ['K1', 'K2', 'Y1', 'Y2', 'D1', 'D2', 'Late']) n: addPlayer(store, n),
    };
    Team team(String name, List<String> who) {
      final t = Team(
        id: newId(),
        name: name,
        colorValue: 0xFF43A047,
        playerIds: [for (final n in who) p[n]!.id],
        createdAt: DateTime(2026, 12, 1).add(Duration(minutes: store.teams.length)),
      );
      store.saveTeam(t);
      return t;
    }

    kenny = team('Team Kenny', ['K1', 'K2']);
    yamamoto = team('Team Yamamoto', ['Y1', 'Y2']);
    desmond = team('Team Desmond', ['D1', 'D2']);
    day = store.createGameDay(
      date: DateTime(2026, 12, 15, 20),
      attendeeIds: [
        for (final e in p.entries)
          if (e.key != 'Late') e.value.id,
      ],
    );
  }

  /// Game [number], [a] in black vs [b] in white; null [winner] leaves it an AI draft.
  Game game(int number, Team a, Team b, Team? winner) {
    final g = store.createGame(
      gameDayId: day.id,
      teams: [a.toSide()..colorValue = shirtBlack, b.toSide()..colorValue = shirtWhite],
      rules: GameRules(targetScore: 11),
      number: number,
    );
    if (winner == null) {
      g
        ..status = GameStatus.draft
        ..videos.add(VideoLink(id: 'v', url: 'https://youtu.be/E_gc8-JraJQ', videoId: 'E_gc8-JraJQ'));
      store.saveGame(g);
    } else {
      Scorer(store, g).log(null, EventType.insideMade, team: winner.id == a.id ? 0 : 1);
      store.finishGame(g);
    }
    return g;
  }

  Widget host(Widget child) => MultiProvider(
    providers: [
      ChangeNotifierProvider.value(value: store),
      Provider<AiJobBackend>.value(value: jobs),
      Provider<SoundService>.value(value: _Quiet()),
      Provider(create: (_) => StatsEngine(store)),
      Provider(create: (_) => Announcer(Random(0))),
    ],
    child: MaterialApp(home: child),
  );

  void phone(WidgetTester tester) {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.6;
    addTearDown(tester.view.reset);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (_) async => null);
  }

  String sides(List<TeamSide>? s) =>
      s == null ? 'none' : s.map((t) => '${t.name} in ${shirtName(t.colorValue).toLowerCase()}').join(', ');

  test('adding Game 3 later goes by Game 2, not by the last game of the night', () async {
    await setUpNight();
    game(1, kenny, yamamoto, kenny);
    game(2, kenny, desmond, desmond); // Desmond won in white
    game(7, desmond, yamamoto, yamamoto); // scored live, and created first or last: it doesn't matter

    final later = DateTime(2026, 12, 19);
    expect(store.nextGameNumber(day.id, now: later), 3, reason: 'the first missing number');
    expect(store.nextGameNumber(day.id, now: DateTime(2026, 12, 15, 23)), 8, reason: 'on the night: after the last');
    expect(store.nextGameNumber(day.id, now: DateTime(2026, 12, 16, 1)), 8, reason: 'still the same night');
    expect(sides(stats.nextSides(day.id, number: 3)), 'Team Desmond in white, Team Yamamoto in black');

    expect(sides(stats.nextSides(day.id, number: 5)), 'none', reason: 'Game 4 is not in the app');
    game(3, yamamoto, desmond, null);
    expect(sides(stats.nextSides(day.id, number: 4)), 'none', reason: 'Game 3 has no result yet');
  });

  test('a pickup side named after its shirt is renamed with it; a set team is not', () {
    final a = TeamSide(name: 'Black', colorValue: shirtBlack);
    final b = TeamSide(name: 'Team Yamamoto', colorValue: shirtWhite, teamId: 'y');
    swapShirts(a, b);
    expect([a.name, a.colorValue, b.name, b.colorValue], ['White', shirtWhite, 'Team Yamamoto', shirtBlack]);
  });

  testWidgets('game setup says where its suggestion comes from, and follows the number', (tester) async {
    phone(tester);
    await tester.runAsync(() async {
      await setUpNight();
      game(1, kenny, yamamoto, kenny);
      game(2, kenny, desmond, desmond);
    });
    await tester.pumpWidget(host(TeamBuilderScreen(dayId: day.id, number: 3)));
    await tester.pumpAndSettle();
    expect(find.text('Suggested from Game 2, which Team Desmond won in white.'), findsOneWidget);

    await tester.tap(find.text('Game 3 · Teams'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '6');
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text("Game 5 isn't in the app, so pick the teams and shirts yourself."), findsOneWidget);
    expect(find.text('Tip off (team score only)'), findsOneWidget, reason: 'no teams guessed');
  });

  testWidgets('a game from a video: fix the shirts and add a sub before the AI starts', (tester) async {
    phone(tester);
    late Game g;
    await tester.runAsync(() async {
      await setUpNight();
      g = game(3, desmond, yamamoto, null);
    });
    jobs.job = AiJob(gameId: g.id, state: AiJobState.queued, step: 'roster'); // asked, not started
    await tester.pumpWidget(host(GameSummaryScreen(gameId: g.id)));
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('Team Desmond in black (2) vs Team Yamamoto in white (2)'), findsOneWidget);
    await tester.tap(find.byType(PopupMenuButton<String>));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 200)); // the progress bar never settles
    }
    await tester.tap(find.text('Edit teams & shirts').last);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.tap(find.text('Swap shirts'));
    await tester.pump();
    expect(g.teams.map((t) => shirtName(t.colorValue)), ['White', 'Black']);
    expect(g.teams.map((t) => t.name), ['Team Desmond', 'Team Yamamoto']);

    // K1 subs for Yamamoto (the third button of his row).
    final row = find.ancestor(of: find.text('K1'), matching: find.byType(Column)).first;
    await tester.ensureVisible(row);
    await tester.pump();
    await tester.tap(find.descendant(of: row, matching: find.text('Yamamoto')));
    await tester.pump();
    expect(g.teams[1].playerIds, contains(p['K1']!.id));
    expect(store.teamOf(p['K1']!.id)?.id, kenny.id, reason: 'still on his own team');
    expect(jobs.requests, isEmpty, reason: 'the waiting job simply uses the new teams');
  });

  testWidgets("teams can't change while the AI is working with them", (tester) async {
    phone(tester);
    late Game g;
    await tester.runAsync(() async {
      await setUpNight();
      g = game(3, desmond, yamamoto, null);
    });
    jobs.job = AiJob(gameId: g.id, state: AiJobState.waiting, step: 'recheck');
    await tester.pumpWidget(host(GameSummaryScreen(gameId: g.id)));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit teams & shirts').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('The AI is working with these teams'), findsOneWidget);
    expect(find.text('Swap shirts'), findsNothing);
    await tester.pumpAndSettle(const Duration(seconds: 3));
  });

  for (final again in [true, false]) {
    testWidgets('changing teams under a draft: ${again ? 'run the AI again' : 'keep the draft'}', (tester) async {
      phone(tester);
      late Game g;
      await tester.runAsync(() async {
        await setUpNight();
        g = game(3, desmond, yamamoto, null);
        final guess = DraftGuess(team: 0, type: EventType.insideMade, playerId: p['D1']!.id);
        g.aiDraft = AiDraft(
          videoId: 'v',
          plays: [
            DraftPlay(id: 'x', team: 0, type: EventType.insideMade, videoSec: 30, playerId: p['D1']!.id, ai: guess),
          ],
        );
        store.saveGame(g);
        DraftReview(store, g).accept(g.aiDraft!.plays.single);
      });
      jobs.job = AiJob(gameId: g.id, state: AiJobState.done, step: 'done');
      expect(store.eventsFor(g.id), hasLength(1));
      await tester.pumpWidget(host(DraftReviewScreen(gameId: g.id, showVideo: false)));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(PopupMenuButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Edit teams & shirts'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Swap shirts'));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(200, 20)); // close the sheet
      await tester.pumpAndSettle();
      expect(find.text('Run the AI again?'), findsOneWidget);
      await tester.tap(find.text(again ? 'Run again' : 'Keep this draft'));
      await tester.pumpAndSettle();

      expect(g.aiDraft == null, again);
      expect(store.eventsFor(g.id), hasLength(again ? 0 : 1));
      expect(jobs.requests, again ? [(g.id, 'v')] : isEmpty);
      expect(find.byType(again ? GameSummaryScreen : DraftReviewScreen), findsOneWidget);
    });
  }
}
