import 'package:flutter/material.dart';

import 'ai_draft.dart';
import 'game_event.dart';
import 'video_link.dart';

enum ScoringMode {
  /// Regular basketball: FT 1, inside 2, outside 3.
  standard('2s & 3s', 'Regular scoring'),

  /// Pickup "1s and 2s": inside 1, outside 2.
  streetball('1s & 2s', 'Streetball scoring');

  const ScoringMode(this.short, this.label);
  final String short;
  final String label;

  int get insidePoints => this == standard ? 2 : 1;
  int get outsidePoints => this == standard ? 3 : 2;
  String get insideLabel => '${insidePoints}PT';
  String get outsideLabel => '${outsidePoints}PT';
}

class GameRules {
  GameRules({
    this.scoring = ScoringMode.standard,
    this.targetScore,
    this.winByTwo = false,
    this.minutes,
  });

  ScoringMode scoring;

  /// "First to N" (null = no target).
  int? targetScore;
  bool winByTwo;

  /// Optional running game clock length.
  int? minutes;

  String get summary {
    final parts = <String>[scoring.short];
    if (targetScore != null) parts.add('to $targetScore${winByTwo ? ' (win by 2)' : ''}');
    if (minutes != null) parts.add('$minutes min');
    return parts.join(' · ');
  }

  int pointsFor(EventType t) => switch (t) {
        EventType.ftMade => 1,
        EventType.insideMade => scoring.insidePoints,
        EventType.outsideMade => scoring.outsidePoints,
        _ => 0,
      };

  GameRules copy() => GameRules.fromJson(toJson());

  Map<String, dynamic> toJson() => {
        'scoring': scoring.name,
        'targetScore': targetScore,
        'winByTwo': winByTwo,
        'minutes': minutes,
      };

  factory GameRules.fromJson(Map<String, dynamic> j) => GameRules(
        scoring: ScoringMode.values.where((s) => s.name == j['scoring']).firstOrNull ??
            ScoringMode.standard,
        targetScore: (j['targetScore'] as num?)?.toInt(),
        winByTwo: j['winByTwo'] as bool? ?? false,
        minutes: (j['minutes'] as num?)?.toInt(),
      );
}

/// Pickup teams are usually just shirt colors.
const teamColorPresets = <(String, Color)>[
  ('White', Color(0xFFF1F1F1)),
  ('Black', Color(0xFF2B2B2B)),
  ('Red', Color(0xFFE53935)),
  ('Blue', Color(0xFF1E88E5)),
  ('Green', Color(0xFF43A047)),
  ('Yellow', Color(0xFFFDD835)),
  ('Orange', Color(0xFFFF6B1A)),
  ('Purple', Color(0xFF8E24AA)),
  ('Gray', Color(0xFF9E9E9E)),
  ('Navy', Color(0xFF283593)),
];

/// The shirts most pickup games are played in.
final shirtBlack = teamColorPresets[1].$2.toARGB32();
final shirtWhite = teamColorPresets[0].$2.toARGB32();

/// "Black" for a black shirt, etc. ("Team" for a color that isn't a preset).
String shirtName(int color) => teamColorPresets.where((c) => c.$2.toARGB32() == color).firstOrNull?.$1 ?? 'Team';

/// Puts [side] in another shirt. A pickup side named after its shirt
/// ("Black") is renamed with it; a set team keeps its name.
void setShirt(TeamSide side, int color) {
  if (side.teamId == null && side.name == shirtName(side.colorValue)) side.name = shirtName(color);
  side.colorValue = color;
}

/// The two sides trade shirts (the teams stay put).
void swapShirts(TeamSide a, TeamSide b) {
  final first = a.colorValue, second = b.colorValue;
  setShirt(a, second);
  setShirt(b, first);
}

/// A side's name without a leading "Team ": "Team Danny" -> "Danny".
String sideShortName(TeamSide side) => teamShortName(side.name);

String teamShortName(String name) {
  final short = name.replaceFirst(RegExp(r'^team\s+', caseSensitive: false), '').trim();
  return short.isEmpty ? name : short;
}

/// The letter on a side's button: its shirt ("W", "B") when it plays in a
/// shirt colour, otherwise its name's first letter (never "T" for "Team ...").
String sideLetter(TeamSide side) {
  final shirt = teamColorPresets.where((c) => c.$2.toARGB32() == side.colorValue).firstOrNull?.$1;
  final word = shirt ?? sideShortName(side);
  return word.isEmpty ? '?' : word.characters.first.toUpperCase();
}

class TeamSide {
  TeamSide({required this.name, required this.colorValue, List<String>? playerIds, this.teamId})
      : playerIds = playerIds ?? <String>[];

  String name;
  int colorValue;
  List<String> playerIds;

  /// The set team playing this side, if any (null for pickup sides).
  String? teamId;

  Color get color => Color(colorValue);

  /// Readable text color on top of the team color.
  Color get onColor =>
      ThemeData.estimateBrightnessForColor(color) == Brightness.dark ? Colors.white : const Color(0xFF15171F);

  TeamSide copy() => TeamSide(name: name, colorValue: colorValue, playerIds: [...playerIds], teamId: teamId);

  Map<String, dynamic> toJson() => {
        'name': name,
        'colorValue': colorValue,
        'playerIds': playerIds,
        if (teamId != null) 'teamId': teamId,
      };

  factory TeamSide.fromJson(Map<String, dynamic> j) => TeamSide(
        name: j['name'] as String? ?? 'Team',
        colorValue: (j['colorValue'] as num?)?.toInt() ?? 0xFF9E9E9E,
        playerIds: ((j['playerIds'] as List?) ?? []).cast<String>(),
        teamId: j['teamId'] as String?,
      );
}

enum GameStatus {
  live,
  finished,

  /// Made by the AI from a video and waiting for a scorekeeper to check it:
  /// shown, but not counted in any stats yet. (Older app versions read an
  /// unknown status as finished.)
  draft,
}

class Game {
  Game({
    required this.id,
    required this.gameDayId,
    required this.number,
    required this.teams,
    required this.rules,
    this.status = GameStatus.live,
    DateTime? createdAt,
    this.startedAt,
    this.endedAt,
    this.clockRemainingMs,
    this.clockStartedAt,
    this.mvpOverrideId,
    List<VideoLink>? videos,
    this.aiDraft,
    this.extrasTagged = false,
    Set<String>? aiTagsLeftOut,
  })  : createdAt = createdAt ?? DateTime.now(),
        videos = videos ?? <VideoLink>[],
        aiTagsLeftOut = aiTagsLeftOut ?? <String>{};

  final String id;
  final String gameDayId;
  int number;
  List<TeamSide> teams;
  GameRules rules;
  GameStatus status;
  final DateTime createdAt;
  DateTime? startedAt;
  DateTime? endedAt;

  /// Clock state. While running, [clockStartedAt] is when it was last
  /// resumed and [clockRemainingMs] is what was left at that moment.
  int? clockRemainingMs;
  DateTime? clockStartedAt;
  String? mvpOverrideId;

  /// YouTube recording(s) of this game: usually one, more if it was filmed
  /// in parts.
  List<VideoLink> videos;

  /// The AI's play-by-play from [videos], while (and after) it's reviewed.
  AiDraft? aiDraft;

  /// Someone went through the whole game for rebounds, steals and blocks. Until then it's left out of those stats:
  /// "nobody looked" isn't the same as "none".
  bool extrasTagged;

  /// The AI's rebounds, steals and blocks someone checked and left out, so they aren't asked about again.
  final Set<String> aiTagsLeftOut;

  bool get isLive => status == GameStatus.live;
  bool get isDraft => status == GameStatus.draft;

  /// What a draft is called on its cards.
  String get draftLabel => aiDraft == null ? 'DRAFT' : 'AI DRAFT';

  /// Reopened after the game to fix stats: it keeps its length ([endedAt]),
  /// and new plays go at the end with no video time.
  bool get isFixing => isLive && endedAt != null;
  bool get isFinished => status == GameStatus.finished;
  bool get hasClock => rules.minutes != null;
  bool get clockRunning => clockStartedAt != null;

  int clockRemainingAt(DateTime now) {
    final base = clockRemainingMs ?? (rules.minutes ?? 0) * 60000;
    if (clockStartedAt == null) return base;
    return (base - now.difference(clockStartedAt!).inMilliseconds).clamp(0, base);
  }

  int? teamIndexOf(String playerId) {
    for (var i = 0; i < teams.length; i++) {
      if (teams[i].playerIds.contains(playerId)) return i;
    }
    return null;
  }

  Set<String> get allPlayerIds => {for (final t in teams) ...t.playerIds};

  String get title => 'Game $number';

  Duration? get duration =>
      startedAt == null ? null : (endedAt ?? DateTime.now()).difference(startedAt!);

  Map<String, dynamic> toJson() => {
        'id': id,
        'gameDayId': gameDayId,
        'number': number,
        'teams': teams.map((t) => t.toJson()).toList(),
        'rules': rules.toJson(),
        'status': status.name,
        'createdAt': createdAt.toIso8601String(),
        'startedAt': startedAt?.toIso8601String(),
        'endedAt': endedAt?.toIso8601String(),
        'clockRemainingMs': clockRemainingMs,
        'clockStartedAt': clockStartedAt?.toIso8601String(),
        'mvpOverrideId': mvpOverrideId,
        if (videos.isNotEmpty) 'videos': videos.map((v) => v.toJson()).toList(),
        if (aiDraft != null) 'aiDraft': aiDraft!.toJson(),
        if (extrasTagged) 'extrasTagged': true,
        if (aiTagsLeftOut.isNotEmpty) 'aiTagsLeftOut': aiTagsLeftOut.toList(),
      };

  factory Game.fromJson(Map<String, dynamic> j) => Game(
        id: j['id'] as String,
        gameDayId: j['gameDayId'] as String,
        number: (j['number'] as num?)?.toInt() ?? 1,
        teams: ((j['teams'] as List?) ?? [])
            .map((t) => TeamSide.fromJson((t as Map).cast<String, dynamic>()))
            .toList(),
        rules: GameRules.fromJson(((j['rules'] as Map?) ?? {}).cast<String, dynamic>()),
        status: GameStatus.values.where((s) => s.name == j['status']).firstOrNull ?? GameStatus.finished,
        createdAt: DateTime.tryParse(j['createdAt'] as String? ?? ''),
        startedAt: DateTime.tryParse(j['startedAt'] as String? ?? ''),
        endedAt: DateTime.tryParse(j['endedAt'] as String? ?? ''),
        clockRemainingMs: (j['clockRemainingMs'] as num?)?.toInt(),
        clockStartedAt: DateTime.tryParse(j['clockStartedAt'] as String? ?? ''),
        mvpOverrideId: j['mvpOverrideId'] as String?,
        videos: ((j['videos'] as List?) ?? [])
            .map((v) => VideoLink.fromJson((v as Map).cast<String, dynamic>()))
            .toList(),
        aiDraft: j['aiDraft'] is Map ? AiDraft.fromJson((j['aiDraft'] as Map).cast<String, dynamic>()) : null,
        extrasTagged: j['extrasTagged'] as bool? ?? false,
        aiTagsLeftOut: {for (final id in (j['aiTagsLeftOut'] as List?) ?? []) id as String},
      );
}
