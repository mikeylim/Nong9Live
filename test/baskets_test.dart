import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nong9live/cloud/ai_jobs.dart';
import 'package:nong9live/data/app_store.dart';
import 'package:nong9live/logic/basket_list.dart';
import 'package:nong9live/logic/basket_log.dart';
import 'package:nong9live/logic/scoring.dart';
import 'package:nong9live/logic/stats.dart';
import 'package:nong9live/models/game.dart';
import 'package:nong9live/models/game_day.dart';
import 'package:nong9live/models/game_event.dart';
import 'package:nong9live/models/player.dart';
import 'package:nong9live/screens/game/baskets_screen.dart';
import 'package:nong9live/screens/game/game_summary_screen.dart';
import 'package:nong9live/screens/game/team_builder_screen.dart';
import 'package:nong9live/widgets/basket_editor.dart';
import 'package:provider/provider.dart';

import 'helpers.dart';

class _Jobs implements AiJobBackend {
  AiJob? job;
  final cancelled = <String>[];
  @override
  Stream<AiJob?> watch(String gameId) => Stream.value(job);
  @override
  Stream<Map<String, AiJob>> watchAll() => const Stream.empty();
  @override
  Future<void> request(String gameId, {required String videoId}) async {}
  @override
  Future<void> cancel(String gameId) async => cancelled.add(gameId);
}

void main() {
  late AppStore store;
  late StatsEngine stats;
  late Map<String, Player> p;
  late GameDay day;
  final night = DateTime(2026, 12, 1, 20);

  Future<void> setUp0() async {
    store = await freshStore();
    stats = StatsEngine(store);
    p = {for (final n in ['Jay', 'Danny', 'Kyung Hee', 'Chris', 'Samuel', 'Lee']) n: addPlayer(store, n)};
    p['Chris']!.nickname = 'Big C';
    store.savePlayer(p['Chris']!);
    day = store.createGameDay(date: night, attendeeIds: [for (final x in p.values) x.id]);
  }

  /// Black: Jay, Danny, Kyung Hee. White: Chris, Samuel. Lee sits out.
  Game played({int number = 1, VideoLink? video, GameRules? rules}) => store.createPlayedGame(
    gameDayId: day.id,
    teams: [
      TeamSide(name: 'Black', colorValue: shirtBlack, playerIds: [for (final n in ['Jay', 'Danny', 'Kyung Hee']) p[n]!.id]),
      TeamSide(name: 'White', colorValue: shirtWhite, playerIds: [for (final n in ['Chris', 'Samuel']) p[n]!.id]),
    ],
    rules: rules ?? GameRules(targetScore: 11),
    number: number,
    video: video,
  );
  VideoLink link() => VideoLink(id: 'v', url: 'https://youtu.be/8VjGMZPtBAU', videoId: '8VjGMZPtBAU');
  BasketEdit two(String who, double? sec, {String? assist}) => BasketEdit(
    team: ['Chris', 'Samuel'].contains(who) ? 1 : 0,
    playerId: p[who]!.id,
    assistId: assist == null ? null : p[assist]!.id,
    sec: sec,
  );

  group('a pasted list', () {
    BasketList read(Game g, String text) => BasketList.parse(
      text,
      game: g,
      players: store.players,
      existing: BasketLog(store, g).baskets.map(BasketLog(store, g).editOf).toList(),
    );

    test('reads each line; titles, links and line-ups are not baskets', () async {
      await setUp0();
      final list = read(played(), '''
Dec 1 Game 1
Link: https://www.youtube.com/watch?v=8VjGMZPtBAU
Black: Team Black (Jay, Danny, Kyung Hee)
Final: Black 7 - White 3

0:35 Jay 2 (Danny)
2:35 kyunghee 3
4:34 Big C 3 pts (samuel)
10:28 Jay 2
1:02:05 Danny ft''');
      expect(list.hasProblems, isFalse);
      expect(list.warnings, isEmpty);
      expect(list.videoUrl, 'https://www.youtube.com/watch?v=8VjGMZPtBAU');
      expect(
        [for (final b in list.baskets) (b.sec, b.team, store.player(b.playerId)!.name, b.type, store.player(b.assistId)?.name)],
        [
          (35, 0, 'Jay', EventType.insideMade, 'Danny'),
          (155, 0, 'Kyung Hee', EventType.outsideMade, null),
          (274, 1, 'Chris', EventType.outsideMade, 'Samuel'),
          (628, 0, 'Jay', EventType.insideMade, null),
          (3725, 0, 'Danny', EventType.ftMade, null),
        ],
      );
    });

    test('says what is wrong with a line instead of guessing', () async {
      await setUp0();
      final list = read(played(), '''
0:10 Samual 2
0:20 Lee 2
0:30 Jay 2 (Chris)
0:40 Jay 2 (Jay)
0:50 Jay
0:75 Jay 2
1:00 Nobody 2
1:10 Jay 2 （Danny）''');
      expect([for (final l in list.lines) l.problem], [
        'No player called Samual. Did you mean Samuel?',
        "Lee isn't in this game's line-ups.",
        'Chris is on the other team, so not the assist.',
        "Jay can't assist their own basket.",
        'Write it like "0:50 Name 2 (Assist)".',
        "0:75 isn't a time.",
        'No player called Nobody.',
        null,
      ]);
      expect(list.baskets, hasLength(1));
    });

    test('pasted twice, or meant for another game', () async {
      await setUp0();
      final g = played(video: link());
      BasketLog(store, g).add(two('Jay', 35));
      final list = read(g, 'Game 4\nhttps://youtu.be/n40em7-9jqA\n0:35 Jay 2\n0:50 Danny 2');
      expect(list.lines.map((l) => l.alreadyIn), [true, false]);
      expect(list.baskets.single.sec, 50);
      expect(list.warnings, [
        'This list says Game 4, but this is Game 1.',
        "The link in this list isn't this game's video.",
      ]);
    });

    test('1s and 2s: a 1 is a basket and a 3 does not exist', () async {
      await setUp0();
      final list = read(played(rules: GameRules(scoring: ScoringMode.streetball)), '0:10 Jay 1\n0:20 Jay 2\n0:30 Jay 3');
      expect(list.baskets.map((b) => b.type), [EventType.insideMade, EventType.outsideMade]);
      expect(list.lines.last.problem, contains("isn't possible"));
    });
  });

  test('a played game sits on its night, after the game before it, with its video lined up', () async {
    await setUp0();
    final first = played(video: link());
    expect(first.isDraft, isTrue);
    expect(first.startedAt, night);
    final log = BasketLog(store, first)..addAll([two('Jay', 35, assist: 'Danny'), two('Chris', 628)]);
    expect(first.videos.single.secondsFor(log.baskets.first), 35);
    expect(stats.career(p['Jay']!.id).gp, 0, reason: 'not in the stats until it is finished');
    log.finish();
    expect(first.endedAt, night.add(const Duration(seconds: 630)));
    expect(stats.career(p['Jay']!.id).pts, 2);
    expect(stats.career(p['Danny']!.id).ast, 1);
    expect(played(number: 2).startedAt, night.add(const Duration(seconds: 750)));
  });

  test('without a video: times count from tip-off, and a basket may have none', () async {
    await setUp0();
    final g = played();
    final log = BasketLog(store, g)..addAll([two('Jay', null), two('Chris', 40), two('Danny', null)]);
    expect([for (final e in log.baskets) (store.player(e.playerId)!.name, log.secondsOf(e))], [
      ('Jay', null),
      ('Chris', 40),
      ('Danny', null),
    ]);
    // The video comes later: the times are its times.
    g.videos.add(link());
    log.lineUpVideo();
    expect(log.baskets.map(log.secondsOf), [null, 40, null]);
    expect(g.videos.single.anchorMs, night.millisecondsSinceEpoch);
  });

  test('fixing a finished game: the moment stays unless the time is changed', () async {
    await setUp0();
    final g = played(video: link());
    final log = BasketLog(store, g)..add(two('Jay', 85.6, assist: 'Danny'))..finish();
    final at = log.baskets.single.at;

    log.update(log.baskets.single, log.editOf(log.baskets.single)..type = EventType.outsideMade);
    expect(log.baskets.single.at, at);
    expect(log.baskets.single.points, 3);
    expect(log.assistOf(log.baskets.single)?.playerId, p['Danny']!.id);
    expect(store.eventsFor(g.id), hasLength(2));

    log.update(log.baskets.single, two('Chris', 700));
    expect(log.secondsOf(log.baskets.single), 700);
    expect(log.assistOf(log.baskets.single), isNull);
    expect(g.endedAt, night.add(const Duration(seconds: 702)), reason: 'the game lasts until its last basket');
    log.remove(log.baskets.single);
    expect(store.eventsFor(g.id), isEmpty);
  });

  test('a game over two videos keeps each basket in its own part', () async {
    await setUp0();
    final g = played(video: link()..durationSec = 300);
    final second = VideoLink(
      id: 'w',
      url: 'https://youtu.be/n40em7-9jqA',
      videoId: 'n40em7-9jqA',
      anchorMs: night.add(const Duration(seconds: 360)).millisecondsSinceEpoch,
    );
    g.videos.add(second);
    final log = BasketLog(store, g)..add(two('Jay', 100))..add(two('Chris', 20), part: second);
    expect([for (final e in log.baskets) (log.partOf(e)!.id, log.secondsOf(e))], [('v', 100), ('w', 20)]);
    log.update(log.baskets.last, two('Chris', 25));
    expect((log.partOf(log.baskets.last)!.id, log.secondsOf(log.baskets.last)), ('w', 25));
  });

  test('points out a final score that looks off', () async {
    await setUp0();
    final log = BasketLog(store, played(rules: GameRules(targetScore: 4)))..add(two('Jay', 10));
    expect(log.doubts, ['Nobody got to 4.']);
    log.add(two('Jay', 20));
    expect(log.doubts, isEmpty);
    log.add(two('Chris', 30));
    expect(log.doubts, ['Black already had 4 at 0:20, with a basket after that.']);
  });

  group('on the phone', () {
    void phone(WidgetTester tester, {String clipboard = ''}) {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.6;
      addTearDown(tester.view.reset);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async => call.method == 'Clipboard.getData' ? {'text': clipboard} : null,
      );
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    }

    Widget host(Widget child, {AiJobBackend? jobs}) => MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: store),
        Provider.value(value: stats),
        if (jobs != null) Provider<AiJobBackend>.value(value: jobs),
      ],
      child: MaterialApp(home: child),
    );
    Finder row(String s) => find.descendant(of: find.byType(BasketsScreen), matching: find.text(s));

    testWidgets('add a played game: paste the list, fix one, finish', (tester) async {
      phone(tester, clipboard: 'Dec 1 Game 1\n0:35 Jay 2 (Danny)\n1:10 Samual 2\n4:34 Chris 3');
      await tester.runAsync(setUp0);
      await tester.pumpWidget(host(TeamBuilderScreen(dayId: day.id, initialTeams: played().teams)));
      store.deleteGame(store.gamesFor(day.id).single.id);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Played already? Add its stats'));
      await tester.pumpAndSettle();
      final g = store.gamesFor(day.id).single;
      expect(find.byType(BasketsScreen), findsOneWidget, reason: 'no AI here, so straight to typing');

      await tester.tap(find.text('Paste a list'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Did you mean Samuel?'), findsOneWidget);
      await tester.tap(find.text('Fix the red lines first'));
      await tester.pumpAndSettle();
      expect(store.eventsFor(g.id), isEmpty, reason: 'nothing is added while a line is wrong');
      await tester.enterText(find.byType(TextField), '0:35 Jay 2 (Danny)\n1:10 Samuel 2\n4:34 Chris 3');
      await tester.pump();
      await tester.tap(find.text('Add 3 baskets'));
      await tester.pumpAndSettle();
      expect(row('Jay · 2 pts'), findsOneWidget);
      expect(row('assist Danny'), findsOneWidget);
      expect(row('2–5'), findsOneWidget);

      // Chris (nickname Big C) made a 2, not a 3.
      await tester.tap(row('Big C · 3 pts'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('2 pts'));
      await tester.pump();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(teamScores(store.eventsFor(g.id)), [2, 4]);

      await tester.tap(find.text('Finish game'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Worth a check: Nobody got to'), findsOneWidget, reason: 'a hint, not a stop');
      await tester.tap(find.text('Finish'));
      await tester.pumpAndSettle();
      expect(g.isFinished, isTrue);
      expect(find.byType(GameSummaryScreen), findsOneWidget);
      expect(stats.career(p['Chris']!.id).pts, 2);
    });

    testWidgets('type baskets in one after another, then delete one', (tester) async {
      phone(tester);
      late Game g;
      await tester.runAsync(() async {
        await setUp0();
        g = played();
      });
      await tester.pumpWidget(host(BasketsScreen(gameId: g.id, showVideo: false)));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add a basket'));
      await tester.pumpAndSettle();
      expect(tester.widget<TextButton>(find.widgetWithText(TextButton, 'Add & next')).enabled, isFalse);

      final min = find.widgetWithText(TextField, 'Min'), sec = find.widgetWithText(TextField, 'Sec');
      String typed(Finder box) => tester.widget<TextField>(box).controller!.text;
      await tester.enterText(min, '0');
      await tester.pump();
      expect(tester.widget<TextField>(sec).focusNode!.hasFocus, isTrue, reason: 'no other minute starts with 0');
      await tester.enterText(sec, '35');
      await tester.tap(find.widgetWithText(ChoiceChip, 'Jay').first);
      await tester.pump();
      await tester.tap(find.widgetWithText(ChoiceChip, 'Danny').last);
      await tester.pump();
      await tester.tap(find.text('Add & next'));
      await tester.pumpAndSettle();
      expect(find.text('✓ Added: Jay, 2 at 0:35'), findsOneWidget);

      bool canAdd() => tester.widget<TextButton>(find.widgetWithText(TextButton, 'Add & next')).enabled;
      expect((typed(min), typed(sec)), ('', ''), reason: 'ready for the next one');
      await tester.tap(find.widgetWithText(ChoiceChip, 'Big C').first);
      await tester.enterText(min, '1');
      await tester.pump();
      expect(tester.widget<TextField>(min).focusNode!.hasFocus, isTrue, reason: 'it could be 10 or more');
      expect((find.text('Now the seconds.').evaluate().length, canAdd()), (1, false));
      await tester.testTextInput.receiveAction(TextInputAction.next);
      await tester.pump();
      expect(tester.widget<TextField>(sec).focusNode!.hasFocus, isTrue);
      await tester.enterText(sec, '99');
      await tester.pump();
      expect((find.text('Seconds only go up to 59.').evaluate().length, canAdd()), (1, false));
      await tester.enterText(sec, '9');
      await tester.pump();
      expect(canAdd(), isTrue);
      await tester.tap(find.text('3 pts'));
      await tester.pump();
      await tester.tap(find.text('Add it'));
      await tester.pumpAndSettle();
      final log = BasketLog(store, g);
      expect([for (final e in log.baskets) (log.secondsOf(e), e.points)], [(35, 2), (69, 3)]);
      expect(log.assistOf(log.baskets.first)?.playerId, p['Danny']!.id);

      await tester.tap(row('Jay · 2 pts'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete basket'));
      await tester.pumpAndSettle();
      expect(store.eventsFor(g.id), hasLength(1), reason: 'the assist goes with it');
      expect(tester.takeException(), isNull);
    });

    testWidgets('a basket\'s time: minutes and seconds, with no colon to find', (tester) async {
      phone(tester);
      late Game g;
      await tester.runAsync(() async {
        await setUp0();
        g = played();
      });
      BasketAnswer? answer;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async => answer = await showBasketEditor(
                  context,
                  game: g,
                  store: store,
                  start: BasketEdit(team: 0, playerId: p['Jay']!.id, sec: 71.6),
                  saveLabel: 'Save',
                  pausedAt: 200.4,
                  videoLength: 480,
                  timeRequired: true,
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      final min = find.widgetWithText(TextField, 'Min'), sec = find.widgetWithText(TextField, 'Sec');
      (String, String) typed() =>
          (tester.widget<TextField>(min).controller!.text, tester.widget<TextField>(sec).controller!.text);
      bool canSave() => tester.widget<FilledButton>(find.byWidgetPredicate((w) => w is FilledButton)).enabled;
      Future<double?> save() async {
        await tester.tap(find.text('Save'));
        await tester.pumpAndSettle();
        return answer!.basket!.sec;
      }

      Future<void> open() async {
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
      }

      await open();
      expect(typed(), ('1', '11'));
      expect(await save(), 71.6, reason: 'the exact moment stays unless the time is changed');

      await open();
      await tester.enterText(min, '5'); // an 8-minute video has no minute 50
      await tester.pump();
      expect(tester.widget<TextField>(sec).focusNode!.hasFocus, isTrue);
      expect(tester.widget<TextField>(sec).controller!.selection.textInside('11'), '11', reason: 'typing replaces it');
      await tester.enterText(sec, '12');
      await tester.pump();
      expect(await save(), 312);

      await open();
      await tester.enterText(min, '6:07'); // typed or pasted with a colon
      await tester.pump();
      expect(typed(), ('6', '07'));
      await tester.enterText(min, '9');
      await tester.pump();
      expect((find.text('The video is only 8:00 long.').evaluate().length, canSave()), (1, false));
      await tester.enterText(min, '');
      await tester.enterText(sec, '');
      await tester.pump();
      expect(canSave(), isFalse, reason: 'this one needs a time');
      await tester.enterText(sec, '35');
      await tester.pump();
      expect(canSave(), isTrue, reason: 'no minutes means 0');
      await tester.tap(find.text('Use 3:20'));
      await tester.pump();
      expect(typed(), ('3', '20'));
      expect(await save(), 200.4);
      expect(tester.takeException(), isNull);
    });

    testWidgets('typing it in takes the request back from the AI first', (tester) async {
      phone(tester);
      final jobs = _Jobs();
      late Game g;
      await tester.runAsync(() async {
        await setUp0();
        g = played();
        g.videos.add(link());
      });
      jobs.job = AiJob(gameId: g.id, state: AiJobState.waiting, step: 'plays');
      await tester.pumpWidget(host(GameSummaryScreen(gameId: g.id), jobs: jobs));
      await tester.pump();
      await tester.pump();
      expect(find.text('Type it in instead'), findsOneWidget);
      expect(jobs.cancelled, isEmpty);
      jobs.job = AiJob(gameId: g.id, state: AiJobState.running, step: 'plays');
      await tester.pumpWidget(host(GameSummaryScreen(key: UniqueKey(), gameId: g.id), jobs: jobs));
      await tester.pump();
      await tester.pump();
      expect(find.text('Type it in instead'), findsNothing, reason: 'the AI is in the middle of it');
    });
  });
}
