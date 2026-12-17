import 'game_event.dart';

enum DraftState { pending, accepted, rejected }

/// What the AI first said about a basket, kept to measure how often it's right.
class DraftGuess {
  const DraftGuess({required this.team, required this.type, this.playerId, this.assistId});
  final int team;
  final EventType type;
  final String? playerId;
  final String? assistId;

  Map<String, dynamic> toJson() => {'team': team, 'type': type.name, 'playerId': playerId, 'assistId': assistId};

  factory DraftGuess.fromJson(Map<String, dynamic> j) => DraftGuess(
    team: (j['team'] as num?)?.toInt() ?? 0,
    type: EventType.values.where((t) => t.name == j['type']).firstOrNull ?? EventType.insideMade,
    playerId: j['playerId'] as String?,
    assistId: j['assistId'] as String?,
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

  /// The reviewer changed the AI's answer.
  bool get changed {
    final g = ai;
    return g != null && (g.team != team || g.type != type || g.playerId != playerId || g.assistId != assistId);
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'team': team,
    'type': type.name,
    'videoSec': videoSec,
    'playerId': playerId,
    'assistId': assistId,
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
    this.reviewedAt,
  }) : createdAt = createdAt ?? DateTime.now(),
       plays = plays ?? <DraftPlay>[],
       gaps = gaps ?? <DraftGap>[];

  /// The [VideoLink.id] (in the game's videos) the draft was made from.
  final String videoId;
  final String? model;
  final DateTime createdAt;
  final List<DraftPlay> plays;
  final List<DraftGap> gaps;
  DateTime? reviewedAt;

  int get pending => plays.where((p) => p.state == DraftState.pending).length;
  int get openGaps => gaps.where((g) => !g.resolved).length;
  bool get readyToFinish => pending == 0 && openGaps == 0;

  /// How the AI did, once reviewed.
  ({int right, int fixed, int wrong, int missed}) get score => (
    right: plays.where((p) => !p.addedByHand && p.state == DraftState.accepted && !p.changed).length,
    fixed: plays.where((p) => !p.addedByHand && p.state == DraftState.accepted && p.changed).length,
    wrong: plays.where((p) => !p.addedByHand && p.state == DraftState.rejected).length,
    missed: plays.where((p) => p.addedByHand && p.state == DraftState.accepted).length,
  );

  Map<String, dynamic> toJson() => {
    'videoId': videoId,
    'model': model,
    'createdAt': createdAt.toIso8601String(),
    'plays': plays.map((p) => p.toJson()).toList(),
    'gaps': gaps.map((g) => g.toJson()).toList(),
    'reviewedAt': reviewedAt?.toIso8601String(),
  };

  factory AiDraft.fromJson(Map<String, dynamic> j) => AiDraft(
    videoId: j['videoId'] as String? ?? '',
    model: j['model'] as String?,
    createdAt: DateTime.tryParse(j['createdAt'] as String? ?? ''),
    plays: ((j['plays'] as List?) ?? []).map((p) => DraftPlay.fromJson((p as Map).cast<String, dynamic>())).toList(),
    gaps: ((j['gaps'] as List?) ?? []).map((g) => DraftGap.fromJson((g as Map).cast<String, dynamic>())).toList(),
    reviewedAt: DateTime.tryParse(j['reviewedAt'] as String? ?? ''),
  );
}
