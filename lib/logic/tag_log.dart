import 'dart:math';

import '../data/app_store.dart';
import '../models/game.dart';
import '../models/game_event.dart';
import '../models/video_link.dart';
import 'stats.dart';

/// A finished game's rebounds, steals and blocks, tapped in while its video plays.
class TagLog {
  TagLog(this.store, this.game);
  final AppStore store;
  final Game game;

  static const types = [EventType.rebound, EventType.steal, EventType.block];

  /// Seconds from the play to the tap: you see it, then find the button.
  static const reaction = 1.5;

  /// The game's videos whose times line up with the plays.
  List<VideoLink> get parts => game.videos.where((v) => v.isSynced).toList();

  /// In the order they happened.
  List<GameEvent> get tags => store.eventsFor(game.id).where((e) => e.type.isExtra).toList();

  VideoLink? partOf(GameEvent e) => e.untimed ? null : videoCovering(game.videos, e.at);

  /// Seconds into its video, or null if it has no spot in one.
  int? secondsOf(GameEvent e) => partOf(e)?.secondsAt(e.at);

  /// Where to carry on: the last tag's video and time. Null if there are none.
  (VideoLink, int)? get lastSpot {
    for (final e in tags.reversed) {
      if (partOf(e) case final v?) return (v, v.secondsAt(e.at)!);
    }
    return null;
  }

  /// A tap [sec] into [part], which was playing at [speed].
  GameEvent add(String playerId, EventType type, {required VideoLink part, required double sec, double speed = 1}) {
    final e = GameEvent(
      id: newId(),
      gameId: game.id,
      team: game.teamIndexOf(playerId)!,
      playerId: playerId,
      type: type,
      at: part.momentAt(max(0, sec - reaction * speed)),
    );
    store.addEvent(e);
    return e;
  }

  void remove(GameEvent e) => store.removeEvent(e);

  /// Done: the game counts for rebounds, steals and blocks from now on, with 0 for whoever has none.
  void setDone(bool done) {
    game.extrasTagged = done;
    store.saveGame(game);
  }

  static bool canTag(Game g) => g.isFinished && g.videos.any((v) => v.isSynced);

  /// Every game that can be tagged, as they were played.
  static List<Game> _all(AppStore store) => store.allGames.where(canTag).toList()
    ..sort((a, b) => comparePlayed(a, store.gameDay(a.gameDayId), b, store.gameDay(b.gameDayId)));

  static ({int done, int of}) progress(AppStore store) {
    final all = _all(store);
    return (done: all.where((g) => g.extrasTagged).length, of: all.length);
  }

  /// The next game still to do after [g], starting over at the first one. Null when they're all done.
  static Game? next(AppStore store, Game g) {
    final all = _all(store), at = all.indexWhere((x) => x.id == g.id);
    return [...all.skip(at + 1), ...all.take(max(at, 0))].where((x) => !x.extrasTagged).firstOrNull;
  }
}
