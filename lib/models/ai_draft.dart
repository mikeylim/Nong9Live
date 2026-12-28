import 'dart:ui' show Rect;

import 'game_event.dart';

enum DraftState { pending, accepted, rejected }

/// What the AI first said about a basket, kept to measure how often it's right.
class DraftGuess {
  const DraftGuess({required this.team, required this.type, this.playerId, this.assistId, this.code, this.assistCode});
  final int team;
  final EventType type;
  final String? playerId;
  final String? assistId;

  /// The AI's code for the scorer / passer (e.g. BLACK-2), when it named
  /// players by code; a person matches codes to players in the review.
  final String? code;
  final String? assistCode;

  Map<String, dynamic> toJson() => {
    'team': team,
    'type': type.name,
    'playerId': playerId,
    'assistId': assistId,
    if (code != null) 'code': code,
    if (assistCode != null) 'assistCode': assistCode,
  };

  factory DraftGuess.fromJson(Map<String, dynamic> j) => DraftGuess(
    team: (j['team'] as num?)?.toInt() ?? 0,
    type: EventType.values.where((t) => t.name == j['type']).firstOrNull ?? EventType.insideMade,
    playerId: j['playerId'] as String?,
    assistId: j['assistId'] as String?,
    code: j['code'] as String?,
    assistCode: j['assistCode'] as String?,
  );
}

/// A second of the video that shows one of the AI's codes well.
class DraftMoment {
  const DraftMoment({required this.sec, required this.box, this.where});
  final double sec;

  /// Around the player: left, top, right and bottom, as shares (0 to 1) of the picture.
  final List<double> box;

  /// Where to look, in words: "far left, by the bench".
  final String? where;

  Rect get rect => Rect.fromLTRB(box[0], box[1], box[2], box[3]);

  Map<String, dynamic> toJson() => {'sec': sec, 'box': box, if (where != null) 'where': where};

  /// Null if it isn't a proper moment.
  static DraftMoment? tryParse(Object? j) {
    if (j is! Map || j['sec'] is! num || j['box'] is! List) return null;
    final box = [for (final v in j['box'] as List) if (v is num) v.toDouble()];
    if (box.length != 4 || box[0] >= box[2] || box[1] >= box[3]) return null;
    return DraftMoment(sec: (j['sec'] as num).toDouble(), box: box, where: j['where'] as String?);
  }
}

/// A player as the AI saw them, under a code (e.g. WHITE-3), until a person
/// says who it is (or check-in photos already did).
class DraftPerson {
  DraftPerson({
    required this.code,
    required this.team,
    this.description,
    this.clearSec,
    this.moments = const [],
    this.playerId,
  });

  final String code;

  /// 0 or 1: the side they played on.
  final int team;

  /// What the AI saw: clothes, shoes, height...
  final String? description;

  /// A moment in the video where they're easy to see.
  final double? clearSec;

  /// Up to three moments that show them well, best first (none in drafts made before 1.19).
  final List<DraftMoment> moments;
  String? playerId;

  Map<String, dynamic> toJson() => {
    'code': code,
    'team': team,
    'description': description,
    'clearSec': clearSec,
    if (moments.isNotEmpty) 'moments': [for (final m in moments) m.toJson()],
    'playerId': playerId,
  };

  factory DraftPerson.fromJson(Map<String, dynamic> j) => DraftPerson(
    code: j['code'] as String? ?? '?',
    team: (j['team'] as num?)?.toInt() ?? 0,
    description: j['description'] as String?,
    clearSec: (j['clearSec'] as num?)?.toDouble(),
    moments: [for (final m in (j['moments'] as List?) ?? []) ?DraftMoment.tryParse(m)],
    playerId: j['playerId'] as String?,
  );
}

/// One basket in an AI draft. Nothing counts until a scorekeeper accepts it;
/// then it becomes real plays ([eventIds]) in the game.
class DraftPlay {
  DraftPlay({
    required this.id,
    required this.team,
    required this.type,
    required this.videoSec,
    this.playerId,
    this.assistId,
    this.code,
    this.assistCode,
    this.confidence = 'medium',
    this.note,
    this.offCamera = false,
    this.state = DraftState.pending,
    List<String>? eventIds,
    this.ai,
  }) : eventIds = eventIds ?? <String>[];

  final String id;

  /// 0 or 1: index into the game's sides.
  int team;

  /// insideMade, outsideMade or ftMade.
  EventType type;

  /// Where it happens in the game's video.
  double videoSec;
  String? playerId;
  String? assistId;

  /// The AI's codes for scorer and passer (see [DraftPerson]).
  final String? code;
  final String? assistCode;

  /// The AI's confidence: high, medium or low.
  String confidence;

  /// What the AI saw, or why it's flagged.
  String? note;

  /// Not visible in the video (cut, or the camera looked away).
  bool offCamera;
  DraftState state;

  /// The plays this basket became once accepted.
  List<String> eventIds;

  /// What the AI first said; null if the reviewer added this basket.
  final DraftGuess? ai;

  bool get addedByHand => ai == null;
  bool get needsLook => confidence != 'high' || offCamera || playerId == null;

  Map<String, dynamic> toJson() => {
    'id': id,
    'team': team,
    'type': type.name,
    'videoSec': videoSec,
    'playerId': playerId,
    'assistId': assistId,
    if (code != null) 'code': code,
    if (assistCode != null) 'assistCode': assistCode,
    'confidence': confidence,
    'note': note,
    if (offCamera) 'offCamera': true,
    'state': state.name,
    if (eventIds.isNotEmpty) 'eventIds': eventIds,
    if (ai != null) 'ai': ai!.toJson(),
  };

  factory DraftPlay.fromJson(Map<String, dynamic> j) => DraftPlay(
    id: j['id'] as String,
    team: (j['team'] as num?)?.toInt() ?? 0,
    type: EventType.values.where((t) => t.name == j['type']).firstOrNull ?? EventType.insideMade,
    videoSec: (j['videoSec'] as num?)?.toDouble() ?? 0,
    playerId: j['playerId'] as String?,
    assistId: j['assistId'] as String?,
    code: j['code'] as String?,
    assistCode: j['assistCode'] as String?,
    confidence: j['confidence'] as String? ?? 'medium',
    note: j['note'] as String?,
    offCamera: j['offCamera'] as bool? ?? false,
    state: DraftState.values.where((s) => s.name == j['state']).firstOrNull ?? DraftState.pending,
    eventIds: ((j['eventIds'] as List?) ?? []).cast<String>(),
    ai: j['ai'] is Map ? DraftGuess.fromJson((j['ai'] as Map).cast<String, dynamic>()) : null,
  );
}

/// Where the players' score calls got ahead of the baskets in the draft:
/// usually a basket cut from the video.
class DraftGap {
  DraftGap({
    required this.id,
    required this.fromSec,
    required this.toSec,
    required this.points,
    this.call,
    this.resolved = false,
  });

  final String id;
  final double fromSec;
  final double toSec;
  final int points;

  /// The score call that showed the gap, e.g. "5-2".
  final String? call;
  bool resolved;

  Map<String, dynamic> toJson() => {
    'id': id,
    'fromSec': fromSec,
    'toSec': toSec,
    'points': points,
    'call': call,
    if (resolved) 'resolved': true,
  };

  factory DraftGap.fromJson(Map<String, dynamic> j) => DraftGap(
    id: j['id'] as String,
    fromSec: (j['fromSec'] as num?)?.toDouble() ?? 0,
    toSec: (j['toSec'] as num?)?.toDouble() ?? 0,
    points: (j['points'] as num?)?.toInt() ?? 0,
    call: j['call'] as String?,
    resolved: j['resolved'] as bool? ?? false,
  );
}

/// The AI's play-by-play for a game, waiting for (or done with) review.
class AiDraft {
  AiDraft({
    required this.videoId,
    this.model,
    DateTime? createdAt,
    List<DraftPlay>? plays,
    List<DraftGap>? gaps,
    List<DraftPerson>? roster,
    this.reviewedAt,
  }) : createdAt = createdAt ?? DateTime.now(),
       plays = plays ?? <DraftPlay>[],
       gaps = gaps ?? <DraftGap>[],
       roster = roster ?? <DraftPerson>[];

  /// The [VideoLink.id] (in the game's videos) the draft was made from.
  final String videoId;
  final String? model;
  final DateTime createdAt;
  final List<DraftPlay> plays;
  final List<DraftGap> gaps;

  /// The players under the AI's codes (empty for drafts that already name
  /// players).
  final List<DraftPerson> roster;
  DateTime? reviewedAt;

  int get pending => plays.where((p) => p.state == DraftState.pending).length;
  int get openGaps => gaps.where((g) => !g.resolved).length;

  /// Codes nobody has said "that's …" to yet.
  List<DraftPerson> get unmatched => roster.where((r) => r.playerId == null).toList();

  /// The unmatched codes that unchecked baskets are waiting for. A code without a basket or an assist can stay open.
  List<DraftPerson> get needsName {
    final used = {
      for (final p in plays.where((p) => p.state == DraftState.pending)) ...[p.code, p.assistCode],
    };
    return unmatched.where((r) => used.contains(r.code)).toList();
  }

  bool get readyToFinish => pending == 0 && openGaps == 0;

  /// The player behind an AI code, once matched.
  String? playerOf(String? code) => code == null ? null : roster.where((r) => r.code == code).firstOrNull?.playerId;

  /// The reviewer changed the AI's answer for [p] (matching a code to a
  /// player isn't a change: it's what the AI meant).
  bool isChanged(DraftPlay p) {
    final g = p.ai;
    if (g == null) return false;
    final scorer = g.playerId ?? playerOf(g.code);
    final assist = g.assistId ?? playerOf(g.assistCode);
    return g.team != p.team || g.type != p.type || scorer != p.playerId || assist != p.assistId;
  }

  /// How the AI did, once reviewed.
  ({int right, int fixed, int wrong, int missed}) get score => (
    right: plays.where((p) => !p.addedByHand && p.state == DraftState.accepted && !isChanged(p)).length,
    fixed: plays.where((p) => !p.addedByHand && p.state == DraftState.accepted && isChanged(p)).length,
    wrong: plays.where((p) => !p.addedByHand && p.state == DraftState.rejected).length,
    missed: plays.where((p) => p.addedByHand && p.state == DraftState.accepted).length,
  );

  Map<String, dynamic> toJson() => {
    'videoId': videoId,
    'model': model,
    'createdAt': createdAt.toIso8601String(),
    'plays': plays.map((p) => p.toJson()).toList(),
    'gaps': gaps.map((g) => g.toJson()).toList(),
    if (roster.isNotEmpty) 'roster': roster.map((r) => r.toJson()).toList(),
    'reviewedAt': reviewedAt?.toIso8601String(),
  };

  factory AiDraft.fromJson(Map<String, dynamic> j) => AiDraft(
    videoId: j['videoId'] as String? ?? '',
    model: j['model'] as String?,
    createdAt: DateTime.tryParse(j['createdAt'] as String? ?? ''),
    plays: ((j['plays'] as List?) ?? []).map((p) => DraftPlay.fromJson((p as Map).cast<String, dynamic>())).toList(),
    gaps: ((j['gaps'] as List?) ?? []).map((g) => DraftGap.fromJson((g as Map).cast<String, dynamic>())).toList(),
    roster: ((j['roster'] as List?) ?? [])
        .map((r) => DraftPerson.fromJson((r as Map).cast<String, dynamic>()))
        .toList(),
    reviewedAt: DateTime.tryParse(j['reviewedAt'] as String? ?? ''),
  );
}
