import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nong9live/data/app_store.dart';
import 'package:nong9live/logic/stats.dart';
import 'package:nong9live/models/game.dart';
import 'package:nong9live/models/game_event.dart';
import 'package:nong9live/models/team.dart';
import 'package:nong9live/widgets/game_widgets.dart';

import 'helpers.dart';

void main() {
  testWidgets('scores and player bubbles line up on every row, whatever the team names', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);

    final store = await freshStore();
    Team team(String name, String initial) {
      final players = [for (var i = 1; i <= 5; i++) addPlayer(store, '$initial$i')];
      final t = Team(
        id: newId(),
        name: name,
        colorValue: 0xFF43A047,
        playerIds: [for (final p in players) p.id],
        createdAt: DateTime(2026, 12, 1),
      );
      store.saveTeam(t);
      return t;
    }

    final kenny = team('Team Kenny Womack', 'K');
    final yamamoto = team('Team Y', 'Y'); // short names left a gap before the score
    final desmond = team('Team Desmond', 'D');
    final day = store.createGameDay(date: DateTime(2026, 12, 15, 20), attendeeIds: const []);

    /// A finished game with these made shots (2s and 3s) for each side.
    Game game(int number, Team a, Team b, List<int> aShots, List<int> bShots) {
      final g = store.createGame(
        gameDayId: day.id,
        teams: [a.toSide()..colorValue = shirtWhite, b.toSide()..colorValue = shirtBlack],
        rules: GameRules(targetScore: 11),
        number: number,
      );
      final scorer = Scorer(store, g);
      for (final (side, shots) in [(0, aShots), (1, bShots)]) {
        final shooter = store.player(g.teams[side].playerIds.first);
        for (final pts in shots) {
          scorer.log(shooter, pts == 3 ? EventType.outsideMade : EventType.insideMade, team: side);
        }
      }
      store.finishGame(g);
      return g;
    }

    final stats = StatsEngine(store);
    final games = [
      game(1, yamamoto, kenny, [2, 2], [2, 2, 2, 2, 3]), // 4 - 11
      game(2, desmond, kenny, [2, 2, 2, 2], [3, 3, 3, 3]), // 8 - 12
    ];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Column(children: [for (final g in games) GameScoreCard(box: stats.boxScore(g), store: store)]),
      ),
    ));

    final scoreRights = {for (final s in ['4', '11', '8', '12']) s: tester.getTopRight(find.text(s)).dx};
    expect(scoreRights.values.toSet(), hasLength(1), reason: 'scores end at different places: $scoreRights');
    final bubbleRights = find.byType(AvatarStack).evaluate().map((e) => tester.getTopRight(find.byWidget(e.widget)).dx);
    expect(bubbleRights.toSet(), hasLength(1), reason: 'player bubbles end at different places: $bubbleRights');
    expect(tester.takeException(), isNull);
  });
}
