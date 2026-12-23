import '../data/app_store.dart';
import '../models/game.dart';
import '../models/game_event.dart';
import '../models/video_link.dart';
import 'scoring.dart';
import 'youtube.dart';

/// One basket as a scorekeeper types it in.
class BasketEdit {
  BasketEdit({this.team, this.type = EventType.insideMade, this.playerId, this.assistId, this.sec});

  /// Null until someone (or "not sure" on one side) is picked.
  int? team;
  EventType type;
  String? playerId;
  String? assistId;

  /// Seconds into the video (or since tip-off without one); null if not known.
  double? sec;

  BasketEdit copy() => BasketEdit(team: team, type: type, playerId: playerId, assistId: assistId, sec: sec);
}

/// A game's baskets typed in by hand: when, who scored, how many points and
/// who passed. Used for games nobody scored live, and to fix finished ones.
class BasketLog {
  BasketLog(this.store, this.game);
  final AppStore store;
  final Game game;

  /// The game's videos whose times line up with the plays.
  List<VideoLink> get parts => game.videos.where((v) => v.isSynced).toList();

  List<GameEvent> get baskets => store.eventsFor(game.id).where((e) => e.type.isMade).toList();

  GameEvent? assistOf(GameEvent shot) =>
      store.eventsFor(game.id).where((e) => e.linkedId == shot.id && e.type == EventType.assist).firstOrNull;

  /// The video that shows [e], if any does.
  VideoLink? partOf(GameEvent e) => e.untimed ? null : videoCovering(game.videos, e.at);

  DateTime get _start => game.startedAt ?? game.createdAt;

  /// Seconds into the video for [e], or since tip-off if no video is synced.
  int? secondsOf(GameEvent e) {
    if (e.untimed) return null;
    if (parts.isNotEmpty) return partOf(e)?.secondsAt(e.at);
    final s = e.at.difference(_start).inSeconds;
    return s < 0 ? null : s;
  }

  BasketEdit editOf(GameEvent shot) => BasketEdit(
    team: shot.team,
    type: shot.type,
    playerId: shot.playerId,
    assistId: assistOf(shot)?.playerId,
    sec: secondsOf(shot)?.toDouble(),
  );

  /// A game typed in from its video starts when the video does, so a basket's
  /// time is its spot in the video. (A game scored live is synced by hand.)
  void lineUpVideo() {
    final v = game.videos.firstOrNull;
    if (!game.isDraft || game.aiDraft != null || v == null || v.isSynced) return;
    v.anchorMs = _start.millisecondsSinceEpoch;
    store.saveGame(game);
  }

  DateTime _momentOf(double sec, VideoLink? part) {
    final v = part ?? parts.firstOrNull;
    return v == null ? _start.add(Duration(milliseconds: (sec * 1000).round())) : v.momentAt(sec);
  }

  /// A basket without a known time goes after everything so far.
  DateTime get _afterLast =>
      (store.eventsFor(game.id).lastOrNull?.at ?? _start).add(const Duration(milliseconds: 1));

  void _put(BasketEdit b, DateTime at, {required bool untimed, int? clockMs}) {
    final shot = GameEvent(
      id: newId(),
      gameId: game.id,
      team: b.team!,
      playerId: b.playerId,
      type: b.type,
      points: game.rules.pointsFor(b.type),
      at: at,
      untimed: untimed,
      clockMs: clockMs,
    );
    store.addEvent(shot);
    if (b.assistId != null && b.assistId != b.playerId) {
      store.addEvent(
        GameEvent(
          id: newId(),
          gameId: game.id,
          team: b.team!,
          playerId: b.assistId,
          type: EventType.assist,
          linkedId: shot.id,
          at: at.add(const Duration(milliseconds: 500)),
          untimed: untimed,
          clockMs: clockMs,
        ),
      );
    }
  }

  void _add(BasketEdit b, VideoLink? part) =>
      _put(b, b.sec == null ? _afterLast : _momentOf(b.sec!, part), untimed: b.sec == null);

  /// Adds [b], its time counted in [part] (the first video by default).
  void add(BasketEdit b, {VideoLink? part}) => store.batch(() {
    _add(b, part);
    _stretch();
  });

  void addAll(Iterable<BasketEdit> list, {VideoLink? part}) => store.batch(() {
    for (final b in list) {
      _add(b, part);
    }
    _stretch();
  });

  /// Changes [shot] to [b]. Its exact moment stays unless the time was changed.
  void update(GameEvent shot, BasketEdit b) => store.batch(() {
    final was = secondsOf(shot), part = partOf(shot);
    final sameTime = b.sec?.floor() == was;
    store.removeEvent(shot); // takes its assist with it
    if (sameTime) {
      _put(b, shot.at, untimed: shot.untimed, clockMs: shot.clockMs);
    } else {
      _add(b, part);
    }
    _stretch();
  });

  void remove(GameEvent shot) => store.removeEvent(shot);

  /// A finished game never ends before its last basket.
  void _stretch() {
    final last = store.eventsFor(game.id).where((e) => !e.untimed).lastOrNull?.at;
    if (game.isDraft || game.endedAt == null || last == null || !last.isAfter(game.endedAt!)) return;
    game.endedAt = last.add(const Duration(seconds: 2));
    store.saveGame(game);
  }

  /// Things worth a second look before the game counts, in plain words.
  List<String> get doubts {
    final target = game.rules.targetScore;
    final shots = baskets;
    if (target == null || shots.isEmpty) return const [];
    final score = [0, 0];
    for (final (i, e) in shots.indexed) {
      score[e.team] += e.points;
      if (!targetReached(game.rules, score)) continue;
      if (i == shots.length - 1) return const [];
      final sec = secondsOf(e);
      final who = game.teams[leaderIndex(score)!].name;
      return ['$who already had ${score[e.team]}${sec == null ? '' : ' at ${formatVideoTime(sec)}'}, '
          'with ${shots.length - 1 - i == 1 ? 'a basket' : '${shots.length - 1 - i} baskets'} after that.'];
    }
    return ['Nobody got to $target.'];
  }

  /// All typed in: the game counts in the stats from now on.
  void finish() {
    final last = store.eventsFor(game.id).lastOrNull?.at ?? _start;
    game
      ..status = GameStatus.finished
      ..startedAt = _start
      ..endedAt = last.add(const Duration(seconds: 2));
    store.saveGame(game);
  }
}
