import 'package:flutter/material.dart';

import 'game.dart';

/// A set team that plays together for a while (e.g. a two-month season),
/// as opposed to the sides picked for a single pickup game.
class Team {
  Team({
    required this.id,
    required this.name,
    required this.colorValue,
    List<String>? playerIds,
    this.archived = false,
    DateTime? createdAt,
  }) : playerIds = playerIds ?? <String>[],
       createdAt = createdAt ?? DateTime.now();

  final String id;
  String name;

  /// The team's own color (standings, team page). Shirts are per game: a
  /// game side keeps the shirt color it was played in.
  int colorValue;
  List<String> playerIds;

  /// A past team (an earlier season): keeps its record, no longer picked.
  bool archived;
  final DateTime createdAt;

  Color get color => Color(colorValue);

  /// Readable text color on top of the team color.
  Color get onColor =>
      ThemeData.estimateBrightnessForColor(color) == Brightness.dark ? Colors.white : const Color(0xFF15171F);

  /// This team as one side of a game, with only the players in [present]
  /// (who showed up today) when given.
  TeamSide toSide({Set<String>? present}) => TeamSide(
    name: name,
    colorValue: colorValue,
    playerIds: [
      for (final id in playerIds)
        if (present == null || present.contains(id)) id,
    ],
    teamId: id,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'colorValue': colorValue,
    'playerIds': playerIds,
    'archived': archived,
    'createdAt': createdAt.toIso8601String(),
  };

  factory Team.fromJson(Map<String, dynamic> j) => Team(
    id: j['id'] as String,
    name: j['name'] as String? ?? 'Team',
    colorValue: (j['colorValue'] as num?)?.toInt() ?? 0xFF9E9E9E,
    playerIds: ((j['playerIds'] as List?) ?? []).cast<String>(),
    archived: j['archived'] as bool? ?? false,
    createdAt: DateTime.tryParse(j['createdAt'] as String? ?? ''),
  );
}
