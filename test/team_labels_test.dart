import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nong9live/data/app_store.dart';
import 'package:nong9live/logic/stats.dart';
import 'package:nong9live/models/game.dart';
import 'package:nong9live/models/team.dart';
import 'package:nong9live/screens/game/live_game_screen.dart';
import 'package:nong9live/screens/game/team_builder_screen.dart';
import 'package:nong9live/services/announcer.dart';
import 'package:nong9live/services/sound_service.dart';
import 'package:provider/provider.dart';

import 'helpers.dart';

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

Future<void> frames(WidgetTester tester, [int n = 6]) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 150));
  }
}

void main() {
  late AppStore store;
  late String dayId;

  /// Two set teams named "Team ..." (the crew's style), long names included.
  Future<void> setUp0() async {
    store = await freshStore();
    store.settings.keepScreenOn = false;
    store.settings.announcer = false;
    store.settings.sfx = false;
    final ids = [
      for (final n in ['Yamamoto', 'Charlie', 'Bernard', 'Kenny Womack']) addPlayer(store, n).id,
    ];
    dayId = store.createGameDay(date: DateTime(2026, 12, 15), attendeeIds: ids).id;
    store.saveTeam(Team(id: 'a', name: 'Team Yamamoto', colorValue: 0xFF43A047, playerIds: ids.sublist(0, 2)));
    store.saveTeam(Team(id: 'b', name: 'Team Kenny Womack', colorValue: 0xFFE53935, playerIds: ids.sublist(2)));
  }

  Widget host(Widget child) => MultiProvider(
    providers: [
      ChangeNotifierProvider.value(value: store),
      Provider<SoundService>.value(value: _Quiet()),
      Provider(create: (_) => StatsEngine(store)),
      Provider(create: (_) => Announcer(Random(0))),
    ],
    child: MaterialApp(home: child),
  );

  void phone(WidgetTester tester) {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
  }

  test('side letters and short names never come out as "T" for "Team ..."', () {
    expect(sideLetter(TeamSide(name: 'Team Yamamoto', colorValue: shirtWhite)), 'W');
    expect(sideLetter(TeamSide(name: 'Team Kenny Womack', colorValue: shirtBlack)), 'B');
    expect(sideLetter(TeamSide(name: 'Team Yamamoto', colorValue: 0xFF123456)), 'Y');
    expect(sideShortName(TeamSide(name: 'Team Kenny Womack', colorValue: 0)), 'Kenny Womack');
    expect(sideShortName(TeamSide(name: 'Black', colorValue: 0)), 'Black');
  });

  testWidgets('game setup: each player\'s buttons show the white and black shirts', (tester) async {
    phone(tester);
    await tester.runAsync(setUp0);
    await tester.pumpWidget(host(TeamBuilderScreen(dayId: dayId)));
    await frames(tester);
    // Four players, a white (W) and a black (B) button each; no "T" anywhere.
    expect(find.text('W'), findsNWidgets(4));
    expect(find.text('B'), findsNWidgets(4));
    expect(find.text('T'), findsNothing);
    expect(find.bySemanticsLabel('Yamamoto: Team Yamamoto'), findsOneWidget);
  });

  testWidgets('players per team defaults to 5, even with teams of 6; fewer when fewer came', (tester) async {
    phone(tester);
    late String full, small;
    await tester.runAsync(() async {
      store = await freshStore();
      final ids = [for (var i = 0; i < 12; i++) addPlayer(store, 'P$i').id];
      store.saveTeam(Team(id: 'a', name: 'Team A', colorValue: 0xFF43A047, playerIds: ids.sublist(0, 6)));
      store.saveTeam(Team(id: 'b', name: 'Team B', colorValue: 0xFFE53935, playerIds: ids.sublist(6)));
      full = store.createGameDay(date: DateTime(2026, 12, 15), attendeeIds: ids).id;
      small = store.createGameDay(date: DateTime(2026, 12, 22), attendeeIds: ids.sublist(0, 6)).id;
    });
    Text counter() => tester.widget<Text>(
      find.descendant(
        of: find.ancestor(of: find.text('Players per team'), matching: find.byType(Row)).first,
        matching: find.byWidgetPredicate((w) => w is Text && int.tryParse(w.data ?? '') != null),
      ),
    );

    await tester.pumpWidget(host(TeamBuilderScreen(dayId: full)));
    await frames(tester);
    expect(counter().data, '5');
    expect(find.text('Tip off · 6 vs 6'), findsOneWidget, reason: 'each team brings everyone here, sub included');

    await tester.pumpWidget(host(TeamBuilderScreen(key: const ValueKey('small'), dayId: small)));
    await frames(tester);
    expect(counter().data, '3');
  });

  testWidgets('teams & subs: names stay readable next to long team names', (tester) async {
    phone(tester);
    late Game g;
    await tester.runAsync(() async {
      await setUp0();
      final [a, b] = store.teams;
      g = store.createGame(
        gameDayId: dayId,
        teams: [a.toSide()..colorValue = shirtWhite, b.toSide()..colorValue = shirtBlack],
        rules: GameRules(targetScore: 11),
      );
    });
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(host(LiveGameScreen(gameId: g.id)));
    await frames(tester);
    await tester.tap(find.byType(PopupMenuButton<String>));
    await frames(tester);
    await tester.tap(find.text('Edit teams & shirts'));
    await frames(tester);

    Finder inSheet(Finder f) => find.descendant(of: find.byType(BottomSheet), matching: f);
    expect(inSheet(find.text('Team Yamamoto · 2')), findsOneWidget, reason: 'grouped by team');
    for (final name in ['Charlie', 'Bernard']) {
      await tester.scrollUntilVisible(inSheet(find.text(name)), 80, scrollable: inSheet(find.byType(Scrollable)).first);
      final size = tester.getSize(inSheet(find.text(name)));
      expect(size.width, greaterThan(size.height), reason: '$name is written across, not one letter per line');
    }
    expect(find.text('Kenny Womack'), findsWidgets); // the short team name on the buttons
    expect(tester.takeException(), isNull);

    semantics.dispose();
    await tester.pumpWidget(const SizedBox());
    await frames(tester, 20);
  });
}
