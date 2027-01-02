import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nong9live/app.dart';
import 'package:nong9live/cloud/ai_jobs.dart';
import 'package:nong9live/data/app_store.dart';
import 'package:nong9live/logic/stats.dart';
import 'package:nong9live/logic/tag_log.dart';
import 'package:nong9live/models/game.dart';
import 'package:nong9live/models/game_day.dart';
import 'package:nong9live/models/player.dart';
import 'package:nong9live/screens/game/tag_screen.dart';
import 'package:nong9live/screens/game/to_check_screen.dart';
import 'package:nong9live/screens/runs/runs_screen.dart';
import 'package:provider/provider.dart';

import 'helpers.dart';

class _Jobs implements AiJobBackend {
  final jobs = <String, AiJob>{};
  final _changes = StreamController<Map<String, AiJob>>.broadcast();
  Object? error;

  void put(AiJob job) {
    jobs[job.gameId] = job;
    _changes.add({...jobs});
  }

  @override
  Stream<AiJob?> watch(String gameId) => Stream.value(jobs[gameId]);
  @override
  Stream<Map<String, AiJob>> watchAll() async* {
    if (error case final e?) throw e;
    yield {...jobs};
    yield* _changes.stream;
  }

  @override
  Future<void> request(String gameId, {required String videoId}) async {}
  @override
  Future<void> cancel(String gameId) async {}
}

/// "Left to check": which games still need their rebounds, steals and blocks, and how much there is to do in each.
void main() {
  late AppStore store;
  late Map<String, Player> p;
  late GameDay dec1, dec8;
  late _Jobs jobs;

  Game play(GameDay day, int number, {bool synced = true, GameStatus status = GameStatus.finished}) {
    final start = day.date.add(Duration(hours: 19, minutes: 20 * number));
    final g = Game(
      id: newId(),
      gameDayId: day.id,
      number: number,
      createdAt: start,
      startedAt: start,
      endedAt: start.add(const Duration(minutes: 5)),
      status: status,
      rules: GameRules(targetScore: 11),
      teams: [
        TeamSide(name: 'Black', colorValue: shirtBlack, playerIds: [p['Jay']!.id]),
        TeamSide(name: 'White', colorValue: shirtWhite, playerIds: [p['Chris']!.id]),
      ],
      videos: [
        VideoLink(
          id: 'v${day.date.day}-$number',
          url: 'https://youtu.be/8VjGMZPtBAU',
          videoId: '8VjGMZPtBAU',
          anchorMs: synced ? start.millisecondsSinceEpoch : null,
          durationSec: 300,
        ),
      ],
    );
    store.saveGame(g);
    return g;
  }

  /// The AI saw [rebounds] rebounds by Jay in [g], and a basket, which isn't for checking here.
  AiJob saw(Game g, int rebounds) => AiJob(
    gameId: g.id,
    state: AiJobState.done,
    step: 'done',
    videoId: g.videos.first.id,
    plays: [
      {'t': '00:05', 'type': 'insideMade', 'player': p['Jay']!.id},
      for (var i = 0; i < rebounds; i++) {'t': '01:${10 + i * 10}', 'type': 'rebound', 'player': p['Jay']!.id},
    ],
  );

  void answer(Game g, int plays) {
    final log = TagLog(store, g), ai = log.fromAi(jobs.jobs[g.id]!.plays);
    for (final s in log.toCheck(ai).take(plays)) {
      log.keep(s, p['Jay']!.id, s.type);
    }
  }

  setUp(() async {
    store = await freshStore();
    store.settings.trackExtras = true;
    p = {
      for (final n in ['Jay', 'Chris']) n: addPlayer(store, n),
    };
    dec1 = GameDay(id: newId(), date: DateTime(2026, 12, 1));
    dec8 = GameDay(id: newId(), date: DateTime(2026, 12, 8));
    store
      ..saveGameDay(dec1)
      ..saveGameDay(dec8);
    jobs = _Jobs();
  });

  Future<void> open(WidgetTester tester, Widget child, {bool cloud = true}) async {
    tester.view.physicalSize = const Size(412, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: store),
          Provider.value(value: StatsEngine(store)),
          ChangeNotifierProvider(create: (_) => ShellController()),
          if (cloud) Provider<AiJobBackend>.value(value: jobs),
        ],
        child: MaterialApp(home: child),
      ),
    );
    await tester.pumpAndSettle();
  }

  Widget list() => ToCheckScreen(openGame: (id) => TagScreen(gameId: id, showVideo: false));

  /// The games on screen, top to bottom.
  List<String> shown(WidgetTester tester) => [
    for (final e in find.textContaining(RegExp(r'^Dec \d+ · Game \d+$')).evaluate()) (e.widget as Text).data!,
  ];

  testWidgets('the shortest game comes first, then the ones on their way and the ones to do by hand', (tester) async {
    final long = play(dec1, 1), coming = play(dec1, 4), short = play(dec8, 2), tie = play(dec1, 3);
    final byHand = play(dec8, 11), done = play(dec8, 3);
    play(dec8, 5, synced: false);
    play(dec8, 6, status: GameStatus.draft);
    jobs
      ..put(saw(long, 4))
      ..put(saw(short, 1))
      ..put(saw(tie, 1))
      ..put(saw(done, 2))
      ..put(AiJob(gameId: coming.id, state: AiJobState.queued, step: 'roster'));
    TagLog(store, done).setDone(true);
    await open(tester, list());

    expect(shown(tester), ['Dec 1 · Game 3', 'Dec 8 · Game 2', 'Dec 1 · Game 1', 'Dec 1 · Game 4', 'Dec 8 · Game 11']);
    expect(find.text('1 of 6 games done'), findsOneWidget, reason: 'a draft or a video with no times is not counted');
    expect(find.text('6 plays left to check in 3 games'), findsOneWidget);
    Finder on(Game g, String text) =>
        find.descendant(of: find.byKey(ValueKey('check-${g.id}')), matching: find.text(text));
    expect(on(short, '1 play'), findsOneWidget);
    expect(on(long, '4 plays'), findsOneWidget);
    expect(find.text('ON ITS WAY'), findsOneWidget);
    expect(find.text('BY HAND'), findsOneWidget);
    expect(find.byKey(ValueKey('check-${byHand.id}')), findsOneWidget);

    // The list comes in while the screen is open.
    jobs.put(saw(coming, 3));
    await tester.pumpAndSettle();
    expect(find.text('ON ITS WAY'), findsNothing);
    expect(shown(tester).indexOf('Dec 1 · Game 4'), 2, reason: 'three plays go before four');
    expect(find.text('9 plays left to check in 4 games'), findsOneWidget);
  });

  testWidgets('a game that was started shows what is left, and leaves the list after Done', (tester) async {
    final g = play(dec1, 1), other = play(dec1, 2);
    jobs
      ..put(saw(g, 3))
      ..put(saw(other, 2));
    answer(g, 1);
    await open(tester, list());
    expect(find.text('2 of 3 left'), findsOneWidget);

    answer(g, 2);
    await tester.pumpAndSettle();
    expect(find.text('Just tap Done'), findsOneWidget);
    expect(shown(tester).first, 'Dec 1 · Game 1');

    await tester.tap(find.text('Dec 1 · Game 1'));
    await tester.pumpAndSettle();
    expect(find.text('Tag · Game 1'), findsOneWidget);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(find.text('Left to check'), findsOneWidget, reason: 'Done comes back to the list');
    expect(shown(tester), ['Dec 1 · Game 2']);
    expect(find.text('1 of 2 games done'), findsOneWidget);

    TagLog(store, other).setDone(true);
    await tester.pumpAndSettle();
    expect(find.text('All checked'), findsOneWidget);
  });

  testWidgets("without the AI's plays the games are still there to do by hand", (tester) async {
    play(dec1, 1);
    await open(tester, list(), cloud: false);
    expect(find.text('BY HAND'), findsOneWidget);
    expect(shown(tester), ['Dec 1 · Game 1']);

    jobs.error = StateError('offline');
    await tester.pumpWidget(const SizedBox());
    await open(tester, list());
    expect(find.textContaining("Couldn't get what the AI saw"), findsOneWidget);
    expect(shown(tester), ['Dec 1 · Game 1']);
  });

  testWidgets('the Runs page has the way there, for scorekeepers, until everything is done', (tester) async {
    final g = play(dec1, 1);
    jobs.put(saw(g, 2));
    await open(tester, const Scaffold(body: RunsScreen()));
    expect(find.text("0 of 1 games done · see what's left"), findsOneWidget);
    await tester.tap(find.text('Rebounds, steals & blocks'));
    await tester.pumpAndSettle();
    expect(shown(tester), ['Dec 1 · Game 1']);
    await tester.pageBack();
    await tester.pumpAndSettle();

    store.setCanEdit(false);
    await tester.pumpAndSettle();
    expect(find.text('Rebounds, steals & blocks'), findsNothing, reason: 'viewers have nothing to check');
    store.setCanEdit(true);
    TagLog(store, g).setDone(true);
    await tester.pumpAndSettle();
    expect(find.text('Rebounds, steals & blocks'), findsNothing);
  });
}
