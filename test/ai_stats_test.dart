import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nong9live/cloud/ai_jobs.dart';
import 'package:nong9live/data/app_store.dart';
import 'package:nong9live/logic/draft_review.dart';
import 'package:nong9live/logic/stats.dart';
import 'package:nong9live/logic/who_pictures.dart';
import 'package:nong9live/models/ai_draft.dart';
import 'package:nong9live/models/game.dart';
import 'package:nong9live/models/game_day.dart';
import 'package:nong9live/models/game_event.dart';
import 'package:nong9live/models/player.dart';
import 'package:nong9live/screens/game/game_summary_screen.dart';
import 'package:nong9live/screens/game/team_builder_screen.dart';
import 'package:nong9live/screens/review/draft_review_screen.dart';
import 'package:nong9live/services/announcer.dart';
import 'package:nong9live/services/sound_service.dart';
import 'package:nong9live/widgets/moment_picture.dart';
import 'package:provider/provider.dart';

import 'helpers.dart';

class FakeAiJobs implements AiJobBackend {
  final jobs = <String, StreamController<AiJob?>>{};
  final requests = <(String, String)>[];

  StreamController<AiJob?> _c(String id) => jobs[id] ??= StreamController<AiJob?>.broadcast();

  void emit(String gameId, AiJob? job) => _c(gameId).add(job);

  @override
  Stream<AiJob?> watch(String gameId) async* {
    yield null; // nothing asked yet
    yield* _c(gameId).stream;
  }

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

/// A one-pixel picture.
final _dot = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==');

void main() {
  late AppStore store;
  late Map<String, Player> p;
  late GameDay day;
  late FakeAiJobs jobs;

  Future<void> setUp0() async {
    store = await freshStore();
    store.settings.keepScreenOn = false;
    p = {
      for (final n in ['Jay', 'Danny', 'Chris', 'Sam']) n: addPlayer(store, n),
    };
    day = store.createGameDay(date: DateTime(2026, 12, 15, 20), attendeeIds: [for (final x in p.values) x.id]);
    jobs = FakeAiJobs();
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

  /// A game made from a video (no plays yet), Jay & Danny in black vs Chris & Sam in white.
  Game videoGame({AiDraft? draft}) {
    final g = store.createGame(
      gameDayId: day.id,
      teams: [
        TeamSide(name: 'Black', colorValue: shirtBlack, playerIds: [p['Jay']!.id, p['Danny']!.id]),
        TeamSide(name: 'White', colorValue: shirtWhite, playerIds: [p['Chris']!.id, p['Sam']!.id]),
      ],
      rules: GameRules(targetScore: 11),
    );
    g
      ..status = GameStatus.draft
      ..videos.add(VideoLink(id: 'v1', url: 'https://youtu.be/GMlXdpZMYOk', videoId: 'GMlXdpZMYOk'))
      ..aiDraft = draft;
    store.saveGame(g);
    return g;
  }

  /// What the server writes without check-in photos: players by code only.
  AiDraft codeDraft() {
    DraftPlay basket(int team, EventType type, double sec, String code, {String? assist}) {
      final guess = DraftGuess(team: team, type: type, code: code, assistCode: assist);
      return DraftPlay(id: newId(), team: team, type: type, videoSec: sec, code: code, assistCode: assist, ai: guess);
    }

    return AiDraft(
      videoId: 'v1',
      plays: [
        basket(0, EventType.insideMade, 30, 'BLACK-1', assist: 'BLACK-2'),
        basket(1, EventType.outsideMade, 90, 'WHITE-2'),
      ],
      roster: [
        DraftPerson(code: 'BLACK-1', team: 0, description: 'leggings', clearSec: 21),
        DraftPerson(code: 'BLACK-2', team: 0, description: 'red shorts'),
        DraftPerson(code: 'WHITE-1', team: 1, description: 'raptors tee'),
        DraftPerson(code: 'WHITE-2', team: 1, description: 'navy sleeves'),
      ],
    );
  }

  test('a code draft survives save and load; matching a code names its baskets', () async {
    await setUp0();
    final g = videoGame(draft: codeDraft());
    final back = Game.fromJson(g.toJson()).aiDraft!;
    expect(back.roster.map((r) => r.code), ['BLACK-1', 'BLACK-2', 'WHITE-1', 'WHITE-2']);
    expect(back.plays.first.assistCode, 'BLACK-2');
    expect(back.plays.first.ai!.code, 'BLACK-1');

    final r = DraftReview(store, g);
    r.match('BLACK-1', p['Danny']!.id);
    r.match('BLACK-2', p['Jay']!.id);
    expect([g.aiDraft!.plays.first.playerId, g.aiDraft!.plays.first.assistId], [p['Danny']!.id, p['Jay']!.id]);
    expect(g.aiDraft!.isChanged(g.aiDraft!.plays.first), isFalse, reason: 'naming a code is not a correction');

    // One player is one code: giving Danny to BLACK-2 takes him off BLACK-1.
    r.match('BLACK-2', p['Danny']!.id);
    expect(g.aiDraft!.playerOf('BLACK-1'), isNull);
    expect(g.aiDraft!.unmatched.map((x) => x.code), ['BLACK-1', 'WHITE-1', 'WHITE-2']);
  });

  testWidgets("review: match who's who first, then the baskets carry names", (tester) async {
    phone(tester);
    late Game g;
    await tester.runAsync(() async {
      await setUp0();
      g = videoGame(draft: codeDraft());
    });
    await tester.pumpWidget(host(DraftReviewScreen(gameId: g.id, showVideo: false)));
    await tester.pumpAndSettle();
    expect(find.text("Who's who · 4 of 4 to match"), findsOneWidget);
    expect(find.text('Match the players first'), findsOneWidget);
    final list = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(find.text('BLACK-1 · 2 pts'), 300, scrollable: list);
    expect(find.text('BLACK-1 · 2 pts'), findsOneWidget, reason: 'the AI code until someone says who it is');

    await tester.scrollUntilVisible(find.widgetWithText(ChoiceChip, 'Jay').first, -300, scrollable: list);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Jay').first);
    await tester.pumpAndSettle();
    expect(find.text("Who's who · 3 of 4 to match"), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Jay · 2 pts'), 300, scrollable: list);
    expect(find.text('Jay · 2 pts'), findsOneWidget);
  });

  DraftMoment at(double sec, {String? where}) => DraftMoment(sec: sec, box: const [0.1, 0.3, 0.2, 0.7], where: where);

  /// The code draft with moments: BLACK-1 seen three times, WHITE-2 once.
  AiDraft pictureDraft() {
    final d = codeDraft();
    return AiDraft(
      videoId: d.videoId,
      plays: d.plays,
      roster: [
        for (final r in d.roster)
          DraftPerson(
            code: r.code,
            team: r.team,
            description: r.description,
            moments: switch (r.code) {
              'BLACK-1' => [at(200, where: 'far left'), at(230), at(20)],
              'WHITE-2' => [at(65)],
              _ => const [],
            },
          ),
      ],
    );
  }

  test("moments survive save and load; ones that make no sense don't", () async {
    await setUp0();
    final back = Game.fromJson(videoGame(draft: pictureDraft()).toJson()).aiDraft!.roster.first;
    expect([for (final m in back.moments) m.sec], [200, 230, 20]);
    expect(back.moments.first.where, 'far left');
    expect(back.moments.first.box, [0.1, 0.3, 0.2, 0.7]);
    for (final bad in [
      null,
      {'sec': 3},
      {
        'sec': 3,
        'box': [0.1, 0.2, 0.3],
      },
      {
        'sec': 3,
        'box': [0.5, 0.2, 0.3, 0.9],
      },
    ]) {
      expect(DraftMoment.tryParse(bad), isNull, reason: '$bad');
    }
  });

  test('pictures: the best moment and the one furthest from it, everyone once before anyone twice', () async {
    final people = pictureDraft().roster;
    final asked = <double>[];
    final p = WhoPictures(
      gameId: 'order',
      people: people,
      take: (m) async {
        asked.add(m.sec);
        return m.sec == 65 ? null : Uint8List(1);
      },
    );
    expect(p.complete, isFalse);
    await p.start();
    expect(asked, [200, 65, 20]);
    expect([p.running, p.stopped, p.complete], [false, false, true], reason: "one that can't be taken isn't retried");
    expect(p.of(people.first.moments.first), isNotNull);
    expect(p.of(people.last.moments.first), isNull);

    // Coming back to the same game keeps them; another game starts over.
    WhoPictures again(String id) => WhoPictures(gameId: id, people: people, take: (_) async => null);
    expect(again('order').of(people.first.moments.first), isNotNull);
    expect(again('other').of(people.first.moments.first), isNull);
  });

  test('stopping leaves the rest for later', () async {
    final asked = <double>[];
    final waiting = <Completer<Uint8List?>>[];
    final p = WhoPictures(
      gameId: 'stop',
      people: pictureDraft().roster,
      take: (m) {
        asked.add(m.sec);
        waiting.add(Completer());
        return waiting.last.future;
      },
    );
    final first = p.start();
    waiting.last.complete(Uint8List(1));
    await pumpEventQueue();
    expect((p.current?.sec, p.done, p.total), (65, 1, 3));
    p.stop();
    waiting.last.complete(Uint8List(1)); // too late: it may show something else
    await first;
    expect((p.running, p.stopped), (false, true));
    expect(asked, [200, 65]);
    unawaited(p.start());
    expect((p.current?.sec, p.total), (65, 2));
    p.dispose();
  });

  test('a sub nobody wrote down joins the side they played for', () async {
    await setUp0();
    final g = videoGame(draft: codeDraft());
    final guest = addPlayer(store, 'Leo');
    final r = DraftReview(store, g);
    r.matchSub(g.aiDraft!.roster.last, guest.id); // WHITE-2
    expect(g.teams[1].playerIds, contains(guest.id));
    expect(g.teams[0].playerIds, isNot(contains(guest.id)));
    expect(g.aiDraft!.plays.last.playerId, guest.id);
  });

  test('only codes with baskets to check hold up the review', () async {
    await setUp0();
    final g = videoGame(draft: codeDraft());
    expect(g.aiDraft!.needsName.map((x) => x.code), ['BLACK-1', 'BLACK-2', 'WHITE-2']);
    final r = DraftReview(store, g);
    r.reject(g.aiDraft!.plays.last);
    expect(g.aiDraft!.needsName.map((x) => x.code), ['BLACK-1', 'BLACK-2']);
  });

  testWidgets("who's who shows pictures; tapping one opens the whole frame", (tester) async {
    phone(tester);
    late Game g;
    await tester.runAsync(() async {
      await setUp0();
      g = videoGame(draft: pictureDraft());
      addPlayer(store, 'Leo');
    });
    final waiting = <Completer<Uint8List?>>[];
    await tester.pumpWidget(
      host(
        DraftReviewScreen(
          gameId: g.id,
          showVideo: false,
          takePicture: (_) => (waiting..add(Completer())).last.future,
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Taking pictures from the video: 1 of 3'), findsOneWidget);
    expect(find.byType(MomentPicture), findsNWidgets(3));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    waiting.last.complete(_dot);
    await tester.pump();
    await tester.pump();
    expect(find.text('Taking pictures from the video: 2 of 3'), findsOneWidget);
    expect(find.byType(FramedPicture), findsOneWidget);
    await tester.tap(find.text('Stop'));
    await tester.pumpAndSettle();
    expect(find.text('Some pictures are missing.'), findsOneWidget);

    await tester.tap(find.byType(MomentPicture).first);
    await tester.pumpAndSettle();
    expect(find.text('BLACK-1 · 3:20 · far left'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();

    // Not in the line-up: pick them from the crew.
    final other = find.widgetWithText(ActionChip, 'Someone else').first;
    await tester.ensureVisible(other);
    await tester.pumpAndSettle();
    await tester.tap(other);
    await tester.pumpAndSettle();
    expect(find.text('Who is BLACK-1?'), findsOneWidget);
    await tester.tap(find.widgetWithText(ListTile, 'Leo'));
    await tester.pumpAndSettle();
    expect(find.text("Who's who · 3 of 4 to match"), findsOneWidget);
    expect(find.widgetWithText(ChoiceChip, 'Leo'), findsNWidgets(2)); // under both black codes now
  });

  testWidgets('game page: make stats with AI, then follow its progress', (tester) async {
    phone(tester);
    late Game g;
    await tester.runAsync(() async {
      await setUp0();
      g = videoGame();
    });
    await tester.pumpWidget(host(GameSummaryScreen(gameId: g.id)));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.auto_awesome_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start'));
    await tester.pumpAndSettle();
    expect(jobs.requests, [(g.id, 'v1')]);

    jobs.emit(g.id, AiJob(gameId: g.id, state: AiJobState.running, step: 'plays'));
    await tester.pump();
    await tester.pump();
    expect(find.text('AI is on it · step 2 of 4'), findsOneWidget);
    expect(find.textContaining('Watching the game'), findsOneWidget);

    jobs.emit(g.id, AiJob(gameId: g.id, state: AiJobState.waiting, step: 'recheck', message: 'Gemini is busy.'));
    await tester.pump();
    await tester.pump();
    expect(find.text('AI is waiting · step 3 of 4'), findsOneWidget);

    jobs.emit(g.id, AiJob(gameId: g.id, state: AiJobState.failed, step: 'roster', message: 'Wrong video?'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Wrong video?'), findsOneWidget);
    await tester.tap(find.text('Try again'));
    await tester.pump();
    expect(jobs.requests, hasLength(2));

    // The server writes the draft into the game: the review banner takes over.
    g.aiDraft = codeDraft();
    store.saveGame(g);
    await tester.pump();
    expect(find.text('AI draft: 4 to check'), findsNothing); // 2 baskets + nothing else pending
    expect(find.text('AI draft: 2 to check'), findsOneWidget);
    expect(find.textContaining('AI is'), findsNothing);
  });

  testWidgets('game setup: a game nobody scored is added from its video', (tester) async {
    phone(tester);
    await tester.runAsync(setUp0);
    await tester.pumpWidget(host(TeamBuilderScreen(dayId: day.id)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Random'));
    await tester.pump();
    await tester.tap(find.text('Played already? Add its stats'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Make stats with AI'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'https://youtu.be/...'), 'https://youtu.be/GMlXdpZMYOk');
    await tester.pump();
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();

    final g = store.gamesFor(day.id).single;
    expect(g.isDraft, isTrue, reason: 'not live, and not in the stats until reviewed');
    expect(g.videos.single.videoId, 'GMlXdpZMYOk');
    expect(find.byIcon(Icons.auto_awesome_rounded), findsOneWidget, reason: 'the Make stats with AI button');
  });
}
