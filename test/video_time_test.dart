import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nong9live/data/app_store.dart';
import 'package:nong9live/logic/stats.dart';
import 'package:nong9live/models/game.dart';
import 'package:nong9live/models/game_day.dart';
import 'package:nong9live/models/game_event.dart';
import 'package:nong9live/models/player.dart';
import 'package:nong9live/screens/game/game_summary_screen.dart';
import 'package:nong9live/screens/game/live_game_screen.dart';
import 'package:nong9live/services/announcer.dart';
import 'package:nong9live/services/sound_service.dart';
import 'package:provider/provider.dart';

import 'helpers.dart';

class _QuietSound extends SoundService {
  final played = <Sfx>[];
  @override
  Future<void> init() async {}
  @override
  Future<void> preload(Iterable<Sfx> sounds) async {}
  @override
  Future<void> play(Sfx s) async => played.add(s);
  @override
  Future<void> say(String text) async {}
  @override
  Future<void> announce(Call call) async {}
}

Future<void> frames(WidgetTester tester, [int n = 6]) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 150));
  }
}

void main() {
  late AppStore store;
  late GameDay day;
  late Player jay, danny;
  late Game game;
  final tip = DateTime(2026, 12, 15, 20, 0, 0);

  /// A finished game: tip-off at 20:00, Jay's three at 20:01, Danny's two at 20:02.
  Future<void> setUpGame() async {
    store = await freshStore();
    store.settings.keepScreenOn = false;
    store.settings.announcer = false;
    jay = addPlayer(store, 'Jay');
    danny = addPlayer(store, 'Danny');
    day = store.createGameDay(date: tip, attendeeIds: [jay.id, danny.id]);
    game = store.createGame(
      gameDayId: day.id,
      teams: [
        TeamSide(name: 'Black', colorValue: 0xFF000000, playerIds: [jay.id]),
        TeamSide(name: 'White', colorValue: 0xFFFFFFFF, playerIds: [danny.id]),
      ],
      rules: GameRules(),
    );
    game.startedAt = tip;
    final s = Scorer(store, game, start: tip.add(const Duration(seconds: 40))); // logs 20 s apart
    s.log(jay, EventType.outsideMade); // 20:01:00
    store.retimeEvent(s.log(danny, EventType.insideMade), tip.add(const Duration(minutes: 2)));
    game.status = GameStatus.finished;
    game.endedAt = tip.add(const Duration(minutes: 3));
    store.saveGame(game);
  }

  test('reopening right after the end carries on; later it is a stats fix', () async {
    await setUpGame();
    final end = game.endedAt!;

    store.reopenGame(game, now: end.add(const Duration(minutes: 1)));
    expect(game.isFixing, isFalse);
    expect(game.endedAt, isNull);
    expect(store.liveGame?.id, game.id);
    store.finishGame(game);

    game.endedAt = end;
    store.reopenGame(game, now: end.add(const Duration(days: 2)));
    expect(game.isFixing, isTrue);
    expect(game.endedAt, end);
    expect(store.liveGame, isNull, reason: 'a fix is not a live game');
    // New plays go right after the last one, never "now".
    expect(store.playTime(game), tip.add(const Duration(minutes: 2, milliseconds: 1)));
    store.finishGame(game);
    expect(game.endedAt, end);
    expect(game.duration, const Duration(minutes: 3));
  });

  test('moving a play takes its assist along and re-sorts the game', () async {
    await setUpGame();
    final three = store.eventsFor(game.id).first;
    final assist = GameEvent(
      id: newId(),
      gameId: game.id,
      team: 0,
      playerId: danny.id,
      type: EventType.assist,
      linkedId: three.id,
      at: three.at.add(const Duration(seconds: 1)),
    );
    store.addEvent(assist);
    final fixed = GameEvent(
      id: newId(),
      gameId: game.id,
      team: 1,
      playerId: danny.id,
      type: EventType.insideMade,
      points: 2,
      at: tip.add(const Duration(minutes: 2, milliseconds: 1)), // where a stats fix puts it
      untimed: true,
    );
    store.addEvent(fixed);

    store.retimeEvent(three, tip.add(const Duration(minutes: 2, seconds: 30)));
    var events = store.eventsFor(game.id);
    expect(events.map((e) => e.type), [
      EventType.insideMade,
      EventType.insideMade,
      EventType.outsideMade,
      EventType.assist,
    ]);
    expect(events.last.at, tip.add(const Duration(minutes: 2, seconds: 31)));

    store.retimeEvent(fixed, tip.add(const Duration(seconds: 10)));
    events = store.eventsFor(game.id);
    expect(events.first.id, fixed.id);
    expect(events.first.untimed, isFalse);
    expect(GameEvent.fromJson(events.first.toJson()).untimed, isFalse);
    expect(GameEvent.fromJson(fixed.toJson()).untimed, isTrue);
  });

  test('a video never points past its end or at a play with no time', () {
    final v = VideoLink(id: 'v', url: 'u', videoId: 'x', anchorMs: tip.millisecondsSinceEpoch, durationSec: 360);
    expect(v.secondsAt(tip.add(const Duration(minutes: 5, seconds: 24))), 324);
    expect(v.secondsAt(tip.add(const Duration(minutes: 62))), isNull);
    expect(v.secondsAt(tip.subtract(const Duration(seconds: 1))), isNull);
    final untimed = GameEvent(id: 'e', gameId: 'g', team: 0, type: EventType.insideMade, at: tip, untimed: true);
    expect(v.secondsFor(untimed), isNull);
    expect(v.momentAt(42.5), tip.add(const Duration(seconds: 42, milliseconds: 500)));
    expect(VideoLink.fromJson(v.toJson()).durationSec, 360);
  });

  testWidgets("the game page shows video times only for plays inside the game's video", (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.6;
    addTearDown(tester.view.reset);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (_) async => null);
    await tester.runAsync(() async {
      await setUpGame();
      // Video starts 20 s before tip-off and is 2:30 long: Danny's two (2:20 in) fits, nothing after.
      game.videos.add(
        VideoLink(
          id: 'v',
          url: 'https://youtu.be/abc',
          videoId: 'abc',
          anchorMs: tip.subtract(const Duration(seconds: 20)).millisecondsSinceEpoch,
          durationSec: 150,
        ),
      );
      store.saveGame(game);
      store.addEvent(
        GameEvent(
          id: newId(),
          gameId: game.id,
          team: 0,
          playerId: jay.id,
          type: EventType.insideMade,
          points: 2,
          at: tip.add(const Duration(minutes: 2, seconds: 5)),
          untimed: true,
        ),
      );
      store.addEvent(
        GameEvent(
          id: newId(),
          gameId: game.id,
          team: 1,
          playerId: danny.id,
          type: EventType.insideMade,
          points: 2,
          at: tip.add(const Duration(minutes: 2, seconds: 50)),
        ),
      );
    });
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: store),
          Provider(create: (_) => StatsEngine(store)),
        ],
        child: MaterialApp(home: GameSummaryScreen(gameId: game.id)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('1:20'), 300, scrollable: find.byType(Scrollable).first);

    expect(find.text('1:20'), findsOneWidget); // Jay's three, 1:00 after tip-off
    expect(find.text('2:20'), findsOneWidget); // Danny's two
    expect(find.text('2:25'), findsNothing); // the fix has no time
    expect(find.text('3:10'), findsNothing); // past the end of the video
  });

  testWidgets('fixing stats: plays land after the last one and the clock stays put', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    final sound = _QuietSound();
    await tester.runAsync(() async {
      await setUpGame();
      store.reopenGame(game, now: game.endedAt!.add(const Duration(days: 1)));
    });
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: store),
          Provider<SoundService>.value(value: sound),
          Provider(create: (_) => StatsEngine(store)),
          Provider(create: (_) => Announcer(Random(0))),
        ],
        child: MaterialApp(home: LiveGameScreen(gameId: game.id)),
      ),
    );
    await frames(tester);
    expect(find.text('FIXING'), findsOneWidget);
    expect(find.text('3:00'), findsOneWidget); // the game's length, not still counting

    await tester.tap(find.text('Jay'));
    await frames(tester);
    await tester.tap(find.text('+2'));
    await frames(tester);
    if (find.text('No assist').evaluate().isNotEmpty) {
      await tester.tap(find.text('No assist'));
      await frames(tester);
    }
    final added = store.eventsFor(game.id).last;
    expect(added.playerId, jay.id);
    expect(added.untimed, isTrue);
    expect(added.at, tip.add(const Duration(minutes: 2, milliseconds: 1)));

    await tester.tap(find.text('End'));
    await frames(tester);
    expect(find.text('Done fixing?'), findsOneWidget);
    await tester.tap(find.text('Save'));
    await frames(tester, 20);
    expect(game.isFinished, isTrue);
    expect(game.endedAt, tip.add(const Duration(minutes: 3)));
    expect(sound.played, isNot(contains(Sfx.buzzer)));

    await tester.pumpWidget(const SizedBox());
    await frames(tester, 20);
  });
}
