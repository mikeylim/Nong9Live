import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nong9live/data/app_store.dart';
import 'package:nong9live/logic/draft_review.dart';
import 'package:nong9live/logic/scoring.dart';
import 'package:nong9live/logic/stats.dart';
import 'package:nong9live/models/ai_draft.dart';
import 'package:nong9live/models/game.dart';
import 'package:nong9live/models/game_day.dart';
import 'package:nong9live/models/game_event.dart';
import 'package:nong9live/models/player.dart';
import 'package:nong9live/screens/review/draft_review_screen.dart';
import 'package:provider/provider.dart';

import 'helpers.dart';

void main() {
  late AppStore store;
  late StatsEngine stats;
  late Map<String, Player> p;
  late Game game;
  final tip = DateTime(2026, 12, 15, 20);

  /// A draft game (Black: Jay, Danny vs White: Chris, Sam) with three AI
  /// baskets and one warning, its video synced so 0:00 is tip-off.
  Future<void> setUpDraft() async {
    store = await freshStore();
    stats = StatsEngine(store);
    p = {
      for (final n in ['Jay', 'Danny', 'Chris', 'Sam']) n: addPlayer(store, n),
    };
    final day = store.createGameDay(date: tip, attendeeIds: [for (final x in p.values) x.id]);
    DraftPlay basket(int team, EventType type, double sec, String scorer, {String? assist, String conf = 'high'}) {
      final guess = DraftGuess(
        team: team,
        type: type,
        playerId: p[scorer]!.id,
        assistId: assist == null ? null : p[assist]!.id,
      );
      return DraftPlay(
        id: newId(),
        team: team,
        type: type,
        videoSec: sec,
        playerId: guess.playerId,
        assistId: guess.assistId,
        confidence: conf,
        note: '$scorer scores',
        ai: guess,
      );
    }

    game = Game(
      id: newId(),
      gameDayId: day.id,
      number: 3,
      teams: [
        TeamSide(name: 'Black', colorValue: shirtBlack, playerIds: [p['Jay']!.id, p['Danny']!.id]),
        TeamSide(name: 'White', colorValue: shirtWhite, playerIds: [p['Chris']!.id, p['Sam']!.id]),
      ],
      rules: GameRules(targetScore: 11),
      status: GameStatus.draft,
      startedAt: tip,
      videos: [VideoLink(id: 'v', url: 'https://youtu.be/x', videoId: 'x', anchorMs: tip.millisecondsSinceEpoch)],
      aiDraft: AiDraft(
        videoId: 'v',
        model: 'gemini-4-hydrogen',
        plays: [
          basket(0, EventType.insideMade, 30, 'Jay', assist: 'Danny'),
          basket(1, EventType.outsideMade, 75, 'Chris', conf: 'low'),
          basket(0, EventType.outsideMade, 120, 'Danny'),
        ],
        gaps: [DraftGap(id: 'g', fromSec: 140, toSec: 200, points: 2, call: '5-3')],
      ),
    );
    store.saveGame(game);
  }

  test('a draft game keeps its draft and status through save and load', () async {
    await setUpDraft();
    final back = Game.fromJson(game.toJson());
    expect(back.isDraft, isTrue);
    expect(back.aiDraft!.plays.map((x) => x.videoSec), [30, 75, 120]);
    expect(back.aiDraft!.plays[1].confidence, 'low');
    expect(back.aiDraft!.plays[1].needsLook, isTrue);
    expect(back.aiDraft!.gaps.single.call, '5-3');
    expect(back.aiDraft!.plays.first.ai!.assistId, p['Danny']!.id);
    // An older app reading an unknown status treats the game as finished.
    expect(Game.fromJson({...game.toJson(), 'status': 'someday'}).isFinished, isTrue);
  });

  test('only checked baskets count; the stats wait until the review is finished', () async {
    await setUpDraft();
    final r = DraftReview(store, game);
    final [first, second, third] = r.draft.plays;

    r.accept(first);
    var events = store.eventsFor(game.id);
    expect(events.map((e) => e.type), [EventType.insideMade, EventType.assist]);
    expect(events.first.at, tip.add(const Duration(seconds: 30)), reason: 'lined up with the video');
    expect(stats.career(p['Jay']!.id).gp, 0, reason: 'a draft is not in the stats');

    // It was Sam's three, not Chris's: fix, then count.
    second.playerId = p['Sam']!.id;
    r.accept(second);
    r.reject(third);
    r.add(team: 0, type: EventType.insideMade, videoSec: 190, playerId: p['Danny']!.id, offCamera: true);
    r.resolve(r.draft.gaps.single);
    expect(teamScores(store.eventsFor(game.id)), [4, 3]);
    expect(r.draft.readyToFinish, isTrue);

    r.finish();
    expect(game.isFinished, isTrue);
    expect(game.endedAt, tip.add(const Duration(seconds: 192)));
    expect(stats.career(p['Sam']!.id).pts, 3);
    expect(stats.career(p['Jay']!.id).ast + stats.career(p['Danny']!.id).ast, 1);
    final s = r.draft.score;
    expect([s.right, s.fixed, s.wrong, s.missed], [1, 1, 1, 1]);

    // Undo puts a basket back to unchecked and takes its plays away.
    r.undo(first);
    expect(store.eventsFor(game.id).where((e) => e.playerId == p['Jay']!.id), isEmpty);
    expect(first.state, DraftState.pending);
  });

  testWidgets('reviewing on the phone: check, fix, remove, add the cut basket, finish', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.6;
    addTearDown(tester.view.reset);
    await tester.runAsync(setUpDraft);
    await tester.pumpWidget(
      MultiProvider(
        providers: [ChangeNotifierProvider.value(value: store)],
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => DraftReviewScreen(gameId: game.id, showVideo: false)),
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('🤖 0 of 3 checked'), findsOneWidget);
    expect(find.textContaining('2 points missing between 2:20 and 3:20'), findsOneWidget);
    expect(find.text('check this'), findsOneWidget); // the low-confidence one

    // ✓ the first basket.
    await tester.tap(find.byTooltip('Right: count it').first);
    await tester.pumpAndSettle();
    expect(find.text('🤖 1 of 3 checked'), findsOneWidget);

    // Fix the second: it was Sam.
    await tester.tap(find.text('Chris · 3 pts'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, 'Sam').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save and count it'));
    await tester.pumpAndSettle();
    expect(find.text('Sam · 3 pts'), findsOneWidget);
    expect(find.text('fixed'), findsOneWidget);

    // ✕ the third.
    await tester.tap(find.byTooltip('Not a basket'));
    await tester.pumpAndSettle();

    // Add the basket the warning is about.
    await tester.tap(find.text('Add the basket'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, 'Danny').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add it'));
    await tester.pumpAndSettle();
    expect(find.textContaining('points missing'), findsNothing);

    await tester.tap(find.text('Finish review'));
    await tester.pumpAndSettle();
    expect(
      find.text("The AI got 1 basket right. You fixed 1. You removed 1 that wasn't a basket. You added 1 it missed."),
      findsOneWidget,
    );
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(game.isFinished, isTrue);
    expect(teamScores(store.eventsFor(game.id)), [4, 3]);
    expect(find.text('open'), findsOneWidget, reason: 'back where we started');
  });
}
