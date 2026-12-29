import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nong9live/data/app_store.dart';
import 'package:nong9live/logic/stats.dart';
import 'package:nong9live/models/ai_draft.dart';
import 'package:nong9live/models/game.dart';
import 'package:nong9live/models/game_day.dart';
import 'package:nong9live/models/game_event.dart';
import 'package:nong9live/screens/game/baskets_screen.dart';
import 'package:nong9live/screens/game/game_summary_screen.dart';
import 'package:nong9live/screens/video/video_screen.dart';
import 'package:nong9live/screens/video/video_widgets.dart';
import 'package:nong9live/theme/app_theme.dart';
import 'package:nong9live/widgets/game_widgets.dart';
import 'package:provider/provider.dart';
// ignore: depend_on_referenced_packages
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
// ignore: depend_on_referenced_packages
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

import 'helpers.dart';

/// A web view that shows nothing: the YouTube player needs one to exist, not to work.
class _NoWebView extends WebViewPlatform {
  @override
  PlatformWebViewController createPlatformWebViewController(PlatformWebViewControllerCreationParams params) =>
      _Controller(params);
  @override
  PlatformNavigationDelegate createPlatformNavigationDelegate(PlatformNavigationDelegateCreationParams params) =>
      _Navigation(params);
  @override
  PlatformWebViewWidget createPlatformWebViewWidget(PlatformWebViewWidgetCreationParams params) => _View(params);
}

class _Controller extends Fake with MockPlatformInterfaceMixin implements PlatformWebViewController {
  _Controller(this.params);
  @override
  final PlatformWebViewControllerCreationParams params;

  /// The player's page never finishes loading, so nothing waits for a video.
  @override
  Future<void> loadHtmlString(String html, {String? baseUrl}) => Completer<void>().future;
  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

class _Navigation extends Fake with MockPlatformInterfaceMixin implements PlatformNavigationDelegate {
  _Navigation(this.params);
  @override
  final PlatformNavigationDelegateCreationParams params;
  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

class _View extends PlatformWebViewWidget {
  _View(super.params) : super.implementation();
  @override
  Widget build(BuildContext context) => const ColoredBox(color: Colors.black);
}

void main() {
  late AppStore store;
  late GameDay day;
  late Game game;

  Future<void> open(WidgetTester tester, {required bool synced, bool canEdit = true, bool gamePage = false}) async {
    WebViewPlatform.instance = _NoWebView();
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      store = await freshStore();
      final jay = addPlayer(store, 'Jay'), danny = addPlayer(store, 'Danny');
      day = store.createGameDay(date: DateTime(2026, 12, 15), attendeeIds: [jay.id, danny.id]);
      final start = DateTime(2026, 12, 15, 20);
      game = store.createGame(
        gameDayId: day.id,
        teams: [
          TeamSide(name: 'Black', colorValue: 0xFF000000, playerIds: [jay.id]),
          TeamSide(name: 'White', colorValue: 0xFFFFFFFF, playerIds: [danny.id]),
        ],
        rules: GameRules(),
      )
        ..status = GameStatus.finished
        ..startedAt = start
        ..videos.add(
          VideoLink(
            id: 'v',
            url: 'https://youtu.be/abc',
            videoId: 'abc',
            anchorMs: synced ? start.millisecondsSinceEpoch : null,
          ),
        );
      store.saveGame(game);
      final log = Scorer(store, game, start: start);
      log.log(jay, EventType.insideMade);
      log.log(danny, EventType.outsideMade);
    });
    store.setCanEdit(canEdit);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: store),
          Provider(create: (_) => StatsEngine(store)),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildTheme(Brightness.dark),
          home: gamePage
              ? GameSummaryScreen(gameId: game.id)
              : VideoScreen(dayId: day.id, videoLinkId: 'v', gameId: game.id),
        ),
      ),
    );
    await tester.pump();
  }

  final menu = find.byType(PopupMenuButton<VoidCallback>);

  Future<void> openMenu(WidgetTester tester) async {
    await tester.tap(menu);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  testWidgets('a synced video goes straight to its plays, with Re-sync in the menu', (tester) async {
    await open(tester, synced: true);
    expect(find.textContaining('scoresheet'), findsNothing);
    expect(find.text('Sync now'), findsNothing);
    expect(find.byIcon(Icons.play_circle_fill_rounded), findsNWidgets(2));
    expect(find.textContaining('press and hold the play'), findsOneWidget);
    final width = tester.getSize(find.byType(VideoScreen)).width;
    expect(tester.getSize(find.byType(GameVideoPlayer)), Size(width, width * 9 / 16));
    await openMenu(tester);
    expect(find.text('Re-sync video'), findsOneWidget);
  });

  testWidgets('the menu opens the baskets, and a fix shows with the video', (tester) async {
    await open(tester, synced: true);
    await openMenu(tester);
    await tester.tap(find.text('Edit baskets & times'));
    // The player never answers here, so the baskets open once it's given up on.
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 500));
    }
    expect(find.byType(BasketsScreen), findsOneWidget);
    expect(find.text('Baskets · ${game.title}'), findsOneWidget);
    expect(find.text('Jay · 2 pts'), findsOneWidget);

    store.removeEvent(store.eventsFor(game.id).firstWhere((e) => e.type == EventType.insideMade));
    await tester.pump();
    await tester.pageBack();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(BasketsScreen), findsNothing);
    expect(find.textContaining('Jay scores inside'), findsNothing);
    expect(find.textContaining('Danny hits a three'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('the menu opens the teams', (tester) async {
    await open(tester, synced: true);
    await openMenu(tester);
    await tester.tap(find.text('Edit teams & shirts'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Teams & shirts'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('baskets are fixed here only when they are not being scored or checked elsewhere', (tester) async {
    Future<void> check(void Function() change, {required bool baskets, required bool teams}) async {
      await open(tester, synced: true);
      change();
      store.saveGame(game);
      await tester.pump(const Duration(seconds: 1));
      await openMenu(tester);
      expect(find.text('Edit baskets & times'), baskets ? findsOneWidget : findsNothing);
      expect(find.text('Edit teams & shirts'), teams ? findsOneWidget : findsNothing);
      expect(find.text('Re-sync video'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 10));
    }

    await check(() => game.status = GameStatus.live, baskets: false, teams: false);
    // Being typed in by hand.
    await check(() => game.status = GameStatus.draft, baskets: true, teams: true);
    await check(() {
      game
        ..status = GameStatus.draft
        ..aiDraft = AiDraft(videoId: 'v');
    }, baskets: false, teams: true);
  });

  testWidgets('plays run from first to last, on the game page and with the video', (tester) async {
    for (final gamePage in [true, false]) {
      await open(tester, synced: true, gamePage: gamePage);
      await tester.pump(const Duration(seconds: 1));
      final first = find.textContaining('Jay scores inside'), last = find.textContaining('Danny hits a three');
      await tester.scrollUntilVisible(last, 200, scrollable: find.byType(Scrollable).first);
      expect(tester.getTopLeft(first).dy, lessThan(tester.getTopLeft(last).dy), reason: 'game page: $gamePage');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 10));
    }
  });

  testWidgets('a play tapped on the game page is the one in view with the video, under the same filter', (tester) async {
    await open(tester, synced: true, gamePage: true);
    final [jay, danny] = [for (final t in game.teams) store.player(t.playerIds.single)!];
    store.settings.trackExtras = true;
    final log = Scorer(store, game, start: DateTime(2026, 12, 15, 20, 1));
    for (var i = 0; i < 15; i++) {
      log.log(jay, EventType.rebound);
    }
    log.log(danny, EventType.steal);
    for (var i = 0; i < 15; i++) {
      log.log(jay, EventType.insideMade);
    }
    store.saveGame(game..extrasTagged = true);
    await tester.pump(const Duration(seconds: 1));
    final page = find.descendant(of: find.byType(GameSummaryScreen), matching: find.byType(Scrollable)).first;
    final video = find.byType(VideoScreen);
    Finder row(String text) => find.descendant(of: video, matching: find.widgetWithText(Card, text));
    bool marked(Finder card) => tester.widget<Card>(card).shape != null;
    void inTheMiddle(Finder card) {
      final list = tester.getRect(find.descendant(of: video, matching: find.byType(SingleChildScrollView)).first);
      expect(tester.getCenter(card).dy, closeTo(list.center.dy, 60));
    }

    Future<void> openPlay(Finder play) async {
      await tester.scrollUntilVisible(play, 150, scrollable: page);
      await tester.ensureVisible(play);
      await tester.pump();
      await tester.tap(play);
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 300));
      }
    }

    await tester.scrollUntilVisible(find.text('All plays'), 150, scrollable: page);
    await tester.ensureVisible(find.text('All plays'));
    await tester.pump();
    await tester.tap(find.text('All plays'));
    await tester.pump();
    await openPlay(find.text('Danny steal'));
    PlayFilter filter() => tester.widget(find.descendant(of: video, matching: find.byType(PlayFilter)));
    expect(filter().all, isTrue);
    expect(marked(row('Danny steal')), isTrue);
    inTheMiddle(row('Danny steal'));

    // Tapping another play marks that one.
    await tester.tap(row('Jay rebound').last);
    await tester.pump();
    expect([marked(row('Danny steal')), marked(row('Jay rebound').last)], [false, true]);

    // From the baskets, it opens on the baskets.
    await tester.pageBack();
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
    await tester.scrollUntilVisible(find.text('Scoring only'), -150, scrollable: page);
    await tester.ensureVisible(find.text('Scoring only'));
    await tester.pump();
    await tester.tap(find.text('Scoring only'));
    await tester.pump();
    await openPlay(find.textContaining('Danny hits a three'));
    expect(filter().all, isFalse);
    expect(row('Danny steal'), findsNothing);
    final three = find.descendant(
      of: video,
      matching: find.ancestor(of: find.textContaining('Danny hits a three'), matching: find.byType(Card)),
    );
    expect(marked(three), isTrue);
    await tester.pumpWidget(const SizedBox());
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(seconds: 10)); // the stand-in player gives up on its jump
    }
  });

  testWidgets('members following a live game see the latest play on top', (tester) async {
    await open(tester, synced: true, canEdit: false, gamePage: true);
    store.saveGame(game..status = GameStatus.live);
    await tester.pump(const Duration(seconds: 1));
    final first = find.textContaining('Jay scores inside'), last = find.textContaining('Danny hits a three');
    await tester.scrollUntilVisible(first, 200, scrollable: find.byType(Scrollable).first);
    expect(tester.getTopLeft(last).dy, lessThan(tester.getTopLeft(first).dy));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('members see the plays and nothing about syncing', (tester) async {
    await open(tester, synced: true, canEdit: false);
    expect(find.byIcon(Icons.play_circle_fill_rounded), findsNWidgets(2));
    expect(menu, findsNothing);
    expect(find.textContaining('press and hold'), findsNothing);
  });

  testWidgets('a video that is not synced still says how', (tester) async {
    await open(tester, synced: false);
    expect(find.text('Sync now'), findsOneWidget);
    expect(find.byIcon(Icons.play_circle_fill_rounded), findsNothing);
    await openMenu(tester);
    expect(find.text('Edit baskets & times'), findsOneWidget);
    expect(find.text('Re-sync video'), findsNothing);
  });

  testWidgets('no time of day or tip-off time is shown for a finished game', (tester) async {
    final clock = find.textContaining(RegExp(r'\d:\d\d\s?[AP]M'));
    for (final gamePage in [true, false]) {
      for (final synced in [true, false]) {
        await open(tester, synced: synced, gamePage: gamePage);
        await tester.pump(const Duration(seconds: 1));
        await tester.scrollUntilVisible(
          find.textContaining('Danny hits a three'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(clock, findsNothing, reason: 'game page: $gamePage, synced: $synced');
        expect(find.textContaining('Tip-off'), findsNothing);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 10));
      }
    }
  });

  testWidgets('syncing lists the baskets by score, not by time of day', (tester) async {
    await open(tester, synced: false);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: SyncSheet(videoSeconds: 65, games: [game], store: store)),
      ),
    );
    expect(find.text('What happens at 1:05?'), findsOneWidget);
    expect(find.text('${game.title} tip-off'), findsOneWidget);
    expect(find.text('Black vs White'), findsOneWidget);
    expect(find.text('2-0'), findsOneWidget);
    expect(find.text('2-3'), findsOneWidget);
    expect(find.textContaining('PM'), findsNothing);
    await tester.pump(const Duration(seconds: 10));
  });
}
