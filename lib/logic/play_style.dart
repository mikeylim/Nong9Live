import '../models/player.dart';
import 'stats.dart';

/// What a player's profile is measured on, per game. Everything comes from recorded games; nobody types these in.
/// Winning isn't one: it's the team's result, not a way of playing.
enum StyleAxis {
  scoring('Scoring', 'PTS'),
  inside('Inside', '2PT'),
  threes('Threes', '3PT'),
  passing('Passing', 'AST'),
  offPass('Off a pass', 'CATCH'),
  solo('Solo baskets', 'SOLO'),
  rebounding('Rebounds', 'REB'),
  defense('Steals + blocks', 'DEF');

  const StyleAxis(this.label, this.short);
  final String label;
  final String short;

  /// Only there when the crew tracks rebounds, steals and blocks.
  bool get isExtra => this == rebounding || this == defense;

  double valueOf(StatLine l) => switch (this) {
    scoring => l.per(l.pts),
    inside => l.per(l.inM),
    threes => l.per(l.outM),
    passing => l.per(l.ast),
    offPass => l.per(l.assisted),
    solo => l.per(l.solo),
    rebounding => l.perTagged(l.reb),
    defense => l.perTagged(l.stl + l.blk),
  };
}

/// Something a player stands out for, with the numbers that say so.
class StyleTag {
  const StyleTag(this.label, this.why);
  final String label;
  final String why;
}

class PlayStyle {
  const PlayStyle({required this.line, required this.levels, required this.leads, required this.tags});
  final StatLine line;

  /// 0..10 on each axis, where 10 is the best in the crew. Rebounds and defense are missing until enough of the
  /// player's games are tagged for them.
  final Map<StyleAxis, double> levels;

  /// The axes this player leads the crew in.
  final Set<StyleAxis> leads;
  final List<StyleTag> tags;
}

/// Everyone's play style, each measured against the rest of the crew. Players with fewer than the crew's minimum
/// games have none yet: one hot game says little.
class CrewStyles {
  CrewStyles(this.stats) {
    final store = stats.store;
    minGames = store.settings.minGamesForLeaders;
    axes = [
      for (final a in StyleAxis.values)
        if (store.settings.trackExtras || !a.isExtra) a,
    ];
    for (final p in store.allPlayers) {
      final l = stats.career(p.id);
      if (l.gp >= minGames) _lines[p.id] = l;
    }
    for (final a in axes) {
      _best[a] = _rated(a).fold(0.0, (m, l) => a.valueOf(l) > m ? a.valueOf(l) : m);
    }
  }

  final StatsEngine stats;
  late final int minGames;
  late final List<StyleAxis> axes;
  final _lines = <String, StatLine>{};
  final _best = <StyleAxis, double>{};

  bool _counts(StyleAxis a, StatLine l) => !a.isExtra || l.gpTagged >= minGames;
  Iterable<StatLine> _rated(StyleAxis a) => _lines.values.where((l) => _counts(a, l));

  double _level(StyleAxis a, StatLine l) => _best[a] == 0 ? 0 : 10 * a.valueOf(l) / _best[a]!;

  /// 1 for the crew's best; ties share a place.
  int _rank(StyleAxis a, StatLine l) => 1 + _rated(a).where((x) => a.valueOf(x) > a.valueOf(l) + 1e-9).length;

  PlayStyle? of(String playerId) {
    final l = _lines[playerId];
    if (l == null) return null;
    return PlayStyle(
      line: l,
      levels: {
        for (final a in axes)
          if (_counts(a, l)) a: _level(a, l),
      },
      leads: {
        for (final a in axes)
          if (_counts(a, l) && a.valueOf(l) > 0 && _rank(a, l) == 1) a,
      },
      tags: _tags(playerId, l),
    );
  }

  /// For balancing random teams, 0..10: scoring, passing and winning. Someone without enough games counts as average.
  double strength(Player p) {
    double wins(StatLine l) => l.winPct ?? 0;
    final bestWins = _lines.values.fold(0.0, (m, l) => wins(l) > m ? wins(l) : m);
    double of(StatLine l) =>
        (_level(StyleAxis.scoring, l) + _level(StyleAxis.passing, l) + (bestWins == 0 ? 0 : 10 * wins(l) / bestWins)) /
        3;
    final l = _lines[p.id];
    if (l != null) return of(l);
    if (_lines.isEmpty) return 5;
    return _lines.values.map(of).reduce((a, b) => a + b) / _lines.length;
  }

  /// Top three in the crew, with enough made to mean something. There are no weaknesses: misses and defense aren't
  /// recorded, so a low number may just be a job the numbers can't see.
  List<StyleTag> _tags(String playerId, StatLine l) {
    String per(StyleAxis a, String what) =>
        '${a.valueOf(l).toStringAsFixed(1)} $what a game, #${_rank(a, l)} in the crew';
    bool top(StyleAxis a, int made, int atLeast) => axes.contains(a) && _counts(a, l) && made >= atLeast && _rank(a, l) <= 3;
    final teamPts = stats.gameLog(playerId).fold(0, (sum, g) => sum + g.score[g.team]);
    final share = teamPts == 0 ? 0.0 : l.pts / teamPts;
    return [
      if (top(StyleAxis.scoring, l.pts, 10)) StyleTag('Go-to scorer', per(StyleAxis.scoring, 'points')),
      if (l.pts >= 10 && share >= 0.35)
        StyleTag('Carries the offense', '${(share * 100).round()}% of the team\'s points in their games'),
      if (top(StyleAxis.threes, l.outM, 3)) StyleTag('Three-point threat', per(StyleAxis.threes, 'threes')),
      if (top(StyleAxis.inside, l.inM, 5)) StyleTag('Scores inside', per(StyleAxis.inside, 'twos')),
      if (top(StyleAxis.passing, l.ast, 3)) StyleTag('Sets up teammates', per(StyleAxis.passing, 'assists')),
      if (l.fgm >= 5 && l.assisted / l.fgm >= 0.6)
        StyleTag('Gets open', '${l.assisted} of ${l.fgm} baskets came off a pass'),
      if (top(StyleAxis.rebounding, l.reb, 5)) StyleTag('Rebounder', per(StyleAxis.rebounding, 'rebounds')),
      if (top(StyleAxis.defense, l.stl + l.blk, 3)) StyleTag('Defender', per(StyleAxis.defense, 'steals + blocks')),
    ];
  }
}
