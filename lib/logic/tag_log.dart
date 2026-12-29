import 'dart:math';

import '../data/app_store.dart';
import '../models/ai_draft.dart';
import '../models/game.dart';
import '../models/game_event.dart';
import '../models/video_link.dart';

/// A rebound, steal or block the AI saw in the video. It counts for nothing until someone checks it.
class AiTag {
  const AiTag({
    required this.id,
    required this.type,
    required this.part,
    required this.sec,
    this.team,
    this.playerId,
    this.note,
  });

  /// The tag it becomes has the same id.
  final String id;
  final EventType type;
  final VideoLink part;
  final int sec;

  /// 0 or 1, and who the AI thinks it was. Null if it couldn't tell.
  final int? team;
  final String? playerId;

  /// What the AI saw, in a few words.
  final String? note;
}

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

  /// The rebounds, steals and blocks in what the AI saw in the game's video [videoId], in the order they happened.
  /// A play that names its own video is in that one: a game can have more than one.
  List<AiTag> fromAi(List<Map<String, dynamic>> plays, {String? videoId}) {
    final parts = this.parts;
    VideoLink? partFor(Object? id) =>
        parts.where((v) => v.id == id).firstOrNull ?? (parts.length == 1 ? parts.single : null);
    final roster = game.aiDraft?.roster ?? const <DraftPerson>[];
    String? idOf(Object? code) {
      final id = roster.where((r) => r.code == code).firstOrNull?.playerId ?? code;
      return id is String && game.teamIndexOf(id) != null ? id : null;
    }

    final out = <AiTag>[];
    for (final (i, e) in plays.indexed) {
      final type = types.where((t) => t.name == e['type']).firstOrNull;
      final sec = _seconds(e['t']);
      final part = partFor(e['videoId'] ?? videoId);
      if (type == null || sec == null || part == null) continue;
      final who = idOf(e['player']);
      final note = (e['what'] as String?)?.replaceAllMapped(
        RegExp(r'\b[A-Z]+-\d+\b'),
        (m) => store.player(idOf(m[0]))?.displayName ?? 'someone',
      );
      out.add(
        AiTag(
          id: '${game.id}-ai-$i',
          type: type,
          part: part,
          sec: sec,
          team: who != null ? game.teamIndexOf(who) : roster.where((r) => r.code == e['player']).firstOrNull?.team,
          playerId: who,
          note: note,
        ),
      );
    }
    return out
      ..sort((a, b) => a.part.id == b.part.id ? a.sec.compareTo(b.sec) : a.part.anchorMs!.compareTo(b.part.anchorMs!));
  }

  /// "02:06" as seconds.
  static int? _seconds(Object? t) {
    final parts = [for (final x in '$t'.split(':')) int.tryParse(x)];
    return parts.length < 2 || parts.contains(null) ? null : parts.fold<int>(0, (sum, x) => sum * 60 + x!);
  }

  /// A tag by hand this close to one of the AI's is the same play.
  static const _near = 5;

  /// The tag for each of the AI's plays, by [AiTag.id]: made from it, or tapped in by someone who saw the same play.
  Map<String, GameEvent> tagsFor(List<AiTag> ai) {
    final now = tags, ids = {for (final s in ai) s.id};
    final out = {
      for (final e in now)
        if (ids.contains(e.id)) e.id: e,
    };
    final pairs = [
      for (final s in ai)
        if (!out.containsKey(s.id))
          for (final e in now)
            if (!ids.contains(e.id) && e.type == s.type && (s.team == null || e.team == s.team))
              if (partOf(e)?.id == s.part.id && (secondsOf(e)! - s.sec).abs() <= _near) (s, e),
    ]..sort((a, b) => (secondsOf(a.$2)! - a.$1.sec).abs().compareTo((secondsOf(b.$2)! - b.$1.sec).abs()));
    final used = <String>{};
    for (final (s, e) in pairs) {
      if (out.containsKey(s.id) || !used.add(e.id)) continue;
      out[s.id] = e;
    }
    return out;
  }

  /// The ones nobody has checked yet.
  List<AiTag> toCheck(List<AiTag> ai) {
    final done = tagsFor(ai);
    return [
      for (final s in ai)
        if (!done.containsKey(s.id) && !game.aiTagsLeftOut.contains(s.id)) s,
    ];
  }

  /// Checked: it was [playerId]'s [type]. Takes the place of [tag], what it was before.
  void keep(AiTag s, String playerId, EventType type, {GameEvent? tag}) {
    if (tag != null) store.removeEvent(tag);
    if (game.aiTagsLeftOut.remove(s.id)) store.saveGame(game);
    store.addEvent(
      GameEvent(
        id: s.id,
        gameId: game.id,
        team: game.teamIndexOf(playerId)!,
        playerId: playerId,
        type: type,
        at: s.part.momentAt(s.sec.toDouble()),
      ),
    );
  }

  /// Checked: it doesn't count.
  void leaveOut(AiTag s, {GameEvent? tag}) {
    if (tag != null) store.removeEvent(tag);
    game.aiTagsLeftOut.add(s.id);
    store.saveGame(game);
  }

  /// Undoes the last answer for [s]: back to [tag], left out, or not checked.
  void putBack(AiTag s, {GameEvent? tag, required bool leftOut}) {
    for (final e in tags.where((e) => e.id == s.id)) {
      store.removeEvent(e);
    }
    if (tag != null) store.addEvent(tag);
    leftOut ? game.aiTagsLeftOut.add(s.id) : game.aiTagsLeftOut.remove(s.id);
    store.saveGame(game);
  }

  /// Done: the game counts for rebounds, steals and blocks from now on, with 0 for whoever has none.
  void setDone(bool done) {
    game.extrasTagged = done;
    store.saveGame(game);
  }

  static bool canTag(Game g) => g.isFinished && g.videos.any((v) => v.isSynced);
}
