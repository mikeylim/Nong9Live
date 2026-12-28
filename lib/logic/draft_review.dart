import '../data/app_store.dart';
import '../models/ai_draft.dart';
import '../models/game.dart';
import '../models/game_event.dart';
import '../models/video_link.dart';

/// Turns an AI draft into a game's real plays, one checked basket at a time.
/// Only accepted baskets become plays, so the box score always shows what a
/// person has confirmed.
class DraftReview {
  DraftReview(this.store, this.game);
  final AppStore store;
  final Game game;

  AiDraft get draft => game.aiDraft!;

  /// The video the draft was made from.
  VideoLink? get video => game.videos.where((v) => v.id == draft.videoId).firstOrNull ?? game.videos.firstOrNull;

  /// The wall-clock moment for [sec] into the video (so plays line up with it).
  DateTime momentOf(double sec) {
    final v = video;
    if (v != null && v.isSynced) return v.momentAt(sec);
    return (game.startedAt ?? game.createdAt).add(Duration(milliseconds: (sec * 1000).round()));
  }

  void _removeEvents(DraftPlay p) {
    for (final id in p.eventIds) {
      final e = store.eventsFor(game.id).where((x) => x.id == id).firstOrNull;
      if (e != null) store.removeEvent(e); // takes a linked assist with it
    }
    p.eventIds = [];
  }

  void _accept(DraftPlay p) {
    _removeEvents(p);
    final at = momentOf(p.videoSec);
    final shot = GameEvent(
      id: newId(),
      gameId: game.id,
      team: p.team,
      playerId: p.playerId,
      type: p.type,
      points: game.rules.pointsFor(p.type),
      at: at,
    );
    store.addEvent(shot);
    p.eventIds = [shot.id];
    if (p.assistId != null && p.assistId != p.playerId) {
      final assist = GameEvent(
        id: newId(),
        gameId: game.id,
        team: p.team,
        playerId: p.assistId,
        type: EventType.assist,
        linkedId: shot.id,
        at: at.add(const Duration(milliseconds: 500)),
      );
      store.addEvent(assist);
      p.eventIds.add(assist.id);
    }
    p.state = DraftState.accepted;
  }

  /// Counts [p] (again, if it was changed after being accepted).
  void accept(DraftPlay p) => store.batch(() {
    _accept(p);
    store.saveGame(game);
  });

  /// Not a basket after all.
  void reject(DraftPlay p) => store.batch(() {
    _removeEvents(p);
    p.state = DraftState.rejected;
    store.saveGame(game);
  });

  /// Back to unchecked. A basket the reviewer added is removed instead.
  void undo(DraftPlay p) => store.batch(() {
    _removeEvents(p);
    if (p.addedByHand) {
      draft.plays.remove(p);
    } else {
      p.state = DraftState.pending;
    }
    store.saveGame(game);
  });

  /// A basket the AI missed, added by the reviewer; it counts right away.
  DraftPlay add({
    required int team,
    required EventType type,
    required double videoSec,
    String? playerId,
    String? assistId,
    bool offCamera = false,
  }) {
    final p = DraftPlay(
      id: newId(),
      team: team,
      type: type,
      videoSec: videoSec,
      playerId: playerId,
      assistId: assistId,
      confidence: 'high',
      offCamera: offCamera,
    );
    store.batch(() {
      draft.plays
        ..add(p)
        ..sort((a, b) => a.videoSec.compareTo(b.videoSec));
      _accept(p);
      store.saveGame(game);
    });
    return p;
  }

  /// "That's …": which player an AI code is (null to undo). Unchecked baskets
  /// scored or assisted under that code get the player. A player is one code.
  void match(String code, String? playerId) => store.batch(() {
    for (final r in draft.roster) {
      if (r.code == code) {
        r.playerId = playerId;
      } else if (playerId != null && r.playerId == playerId) {
        r.playerId = null;
      }
    }
    for (final p in draft.plays.where((p) => p.state == DraftState.pending)) {
      if (p.code != null) p.playerId = draft.playerOf(p.code);
      if (p.assistCode != null) p.assistId = draft.playerOf(p.assistCode);
    }
    store.saveGame(game);
  });

  /// "That's …" for someone who isn't in the line-up: a sub nobody wrote down. They join the side they played for.
  void matchSub(DraftPerson person, String playerId) => store.batch(() {
    game.teams[person.team.clamp(0, 1)].playerIds.add(playerId);
    store.nameByMostPlayers(game.teams);
    match(person.code, playerId);
  });

  /// A warning that's been dealt with (or doesn't matter).
  void resolve(DraftGap g) {
    g.resolved = true;
    store.saveGame(game);
  }

  /// Accepts every basket not checked yet.
  void acceptRest() => store.batch(() {
    for (final p in draft.plays.where((p) => p.state == DraftState.pending).toList()) {
      _accept(p);
    }
    store.saveGame(game);
  });

  /// Throws the draft away, with the baskets checked so far.
  void discard() => store.batch(() {
    draft.plays.forEach(_removeEvents);
    game.aiDraft = null;
    store.saveGame(game);
  });

  /// Review done: the game counts in stats from now on.
  void finish() {
    final events = store.eventsFor(game.id);
    game.status = GameStatus.finished;
    game.startedAt ??= momentOf(0);
    game.endedAt ??= events.isEmpty ? game.startedAt : events.last.at.add(const Duration(seconds: 2));
    draft.reviewedAt = DateTime.now();
    store.saveGame(game);
  }
}
