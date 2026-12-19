import '../data/app_store.dart';
import '../models/game.dart';
import '../models/game_day.dart';
import '../models/game_event.dart';
import '../models/player.dart';
import '../models/team.dart';
import 'scoring.dart';

/// Accumulated box-score numbers (one game, a day, or a whole career).
class StatLine {
  int gp = 0, wins = 0, losses = 0;
  int pts = 0, ftm = 0, fta = 0, inM = 0, inA = 0, outM = 0, outA = 0;
  int reb = 0, ast = 0, stl = 0, blk = 0, tov = 0, pf = 0, airballs = 0;

  int get fgm => inM + outM;
  int get fga => inA + outA;

  static double? _pct(int m, int a) => a == 0 ? null : m / a;
  double? get fgPct => _pct(fgm, fga);
  double? get outPct => _pct(outM, outA);
  double? get ftPct => _pct(ftm, fta);
  double? get winPct => wins + losses == 0 ? null : wins / (wins + losses);

  bool get isEmpty =>
      pts == 0 && fga == 0 && fta == 0 && reb == 0 && ast == 0 && stl == 0 && blk == 0 && tov == 0 && pf == 0;

  double per(num v) => gp == 0 ? 0 : v / gp;

  /// Simplified Hollinger Game Score: one number for "how good was that".
  double get gameScore =>
      pts + 0.4 * fgm - 0.7 * fga - 0.4 * (fta - ftm) + 0.5 * reb + stl + 0.7 * ast + 0.7 * blk - 0.4 * pf - tov;

  void add(GameEvent e) {
    pts += e.points;
    switch (e.type) {
      case EventType.ftMade:
        ftm++;
        fta++;
      case EventType.ftMiss:
        fta++;
      case EventType.insideMade:
        inM++;
        inA++;
      case EventType.insideMiss:
        inA++;
      case EventType.outsideMade:
        outM++;
        outA++;
      case EventType.outsideMiss:
        outA++;
      case EventType.rebound:
        reb++;
      case EventType.assist:
        ast++;
      case EventType.steal:
        stl++;
      case EventType.block:
        blk++;
      case EventType.turnover:
        tov++;
      case EventType.foul:
        pf++;
    }
    if (e.airball) airballs++;
  }

  void merge(StatLine o) {
    gp += o.gp;
    wins += o.wins;
    losses += o.losses;
    pts += o.pts;
    ftm += o.ftm;
    fta += o.fta;
    inM += o.inM;
    inA += o.inA;
    outM += o.outM;
    outA += o.outA;
    reb += o.reb;
    ast += o.ast;
    stl += o.stl;
    blk += o.blk;
    tov += o.tov;
    pf += o.pf;
    airballs += o.airballs;
  }
}

enum GameResult { win, loss, tie }

class BoxScore {
  BoxScore({
    required this.game,
    required this.scores,
    required this.players,
    required this.teamTotals,
    required this.winner,
    required this.mvpId,
  });

  final Game game;
  final List<int> scores;

  /// Per team: playerId -> line, in roster order.
  final List<Map<String, StatLine>> players;

  /// Per team totals including team-only (unattributed) events.
  final List<StatLine> teamTotals;
  final int? winner;
  final String? mvpId;

  StatLine? lineFor(String playerId) {
    for (final t in players) {
      final l = t[playerId];
      if (l != null) return l;
    }
    return null;
  }

  GameResult? resultFor(int team) {
    if (!game.isFinished) return null;
    if (winner == null) return GameResult.tie;
    return winner == team ? GameResult.win : GameResult.loss;
  }
}

/// A set team's results over every game it played.
class TeamRecord {
  TeamRecord(this.team);
  final Team team;
  int wins = 0, losses = 0, ties = 0, pointsFor = 0, pointsAgainst = 0;

  /// Its finished games, newest first.
  final games = <BoxScore>[];

  /// Each player's numbers in this team's games (subs included).
  final players = <String, StatLine>{};

  int get gp => games.length;
  int get diff => pointsFor - pointsAgainst;
  double get winPct => wins + losses == 0 ? 0 : wins / (wins + losses);
  String get label => ties > 0 ? '$wins–$losses–$ties' : '$wins–$losses';
}

class PlayerGameLine {
  PlayerGameLine(this.game, this.day, this.team, this.line, this.result, this.score);
  final Game game;
  final GameDay? day;
  final int team;
  final StatLine line;
  final GameResult? result;
  final List<int> score;

  DateTime get when => game.startedAt ?? day?.date ?? game.createdAt;
}

enum StatsRange {
  allTime('All time'),
  thisYear('This year'),
  last30('Last 30 days');

  const StatsRange(this.label);
  final String label;

  bool includes(DateTime d, DateTime now) => switch (this) {
        StatsRange.allTime => true,
        StatsRange.thisYear => d.year == now.year,
        StatsRange.last30 => now.difference(d).inDays <= 30,
      };
}

enum StatCategory {
  points('Points', 'PPG', '🏀'),
  rebounds('Rebounds', 'RPG', '🧲'),
  assists('Assists', 'APG', '🎯'),
  steals('Steals', 'SPG', '🥷'),
  blocks('Blocks', 'BPG', '🚫'),
  winPct('Win %', 'WIN%', '🏆'),
  wins('Wins', 'W', '👑'),
  impact('Impact', 'GmSc', '⚡'),
  fgPct('Field goal %', 'FG%', '🎯'),
  outPct('3-point %', '3P%', '🔥'),
  ftPct('Free throw %', 'FT%', '🧘'),
  games('Games played', 'GP', '📅'),
  airballs('Airballs', 'AIR', '💨'),
  fouls('Fouls', 'PF', '🟨'),
  turnovers('Turnovers', 'TO', '🙈');

  const StatCategory(this.label, this.short, this.emoji);
  final String label;
  final String short;
  final String emoji;

  bool get isPercent => this == fgPct || this == outPct || this == ftPct || this == winPct;
  bool get isTotal => this == wins || this == games;

  /// Leaderboards where "more" is funny rather than good.
  bool get isShame => this == airballs || this == fouls || this == turnovers;

  double? valueOf(StatLine l) => switch (this) {
        points => l.per(l.pts),
        rebounds => l.per(l.reb),
        assists => l.per(l.ast),
        steals => l.per(l.stl),
        blocks => l.per(l.blk),
        winPct => l.winPct,
        wins => l.wins.toDouble(),
        impact => l.per(l.gameScore),
        fgPct => l.fga >= 10 ? l.fgPct : null,
        outPct => l.outA >= 5 ? l.outPct : null,
        ftPct => l.fta >= 5 ? l.ftPct : null,
        games => l.gp.toDouble(),
        airballs => l.airballs.toDouble(),
        fouls => l.per(l.pf),
        turnovers => l.per(l.tov),
      };

  String format(double v) {
    if (isPercent) return '${(v * 100).toStringAsFixed(1)}%';
    if (isTotal || this == airballs) return v.toStringAsFixed(0);
    return v.toStringAsFixed(1);
  }

  String detail(StatLine l) => switch (this) {
        fgPct => '${l.fgm}/${l.fga} FG',
        outPct => '${l.outM}/${l.outA} 3P',
        ftPct => '${l.ftm}/${l.fta} FT',
        winPct || wins => '${l.wins}-${l.losses}',
        airballs => '${l.gp} GP',
        points => '${l.pts} pts · ${l.gp} GP',
        rebounds => '${l.reb} reb · ${l.gp} GP',
        assists => '${l.ast} ast · ${l.gp} GP',
        steals => '${l.stl} stl · ${l.gp} GP',
        blocks => '${l.blk} blk · ${l.gp} GP',
        _ => '${l.gp} GP',
      };
}

class LeaderRow {
  LeaderRow(this.player, this.value, this.line);
  final Player player;
  final double value;
  final StatLine line;
}

class TeammateRow {
  TeammateRow(this.player, this.games, this.wins);
  final Player player;
  final int games;
  final int wins;
  double get winPct => games == 0 ? 0 : wins / games;
}

class GameRecord {
  GameRecord(this.label, this.emoji, this.value, this.player, this.gameLine);
  final String label;
  final String emoji;
  final int value;
  final Player player;
  final PlayerGameLine gameLine;
}

/// Read-only stats over the store, cached until the store changes.
class StatsEngine {
  StatsEngine(this.store);
  final AppStore store;

  int _rev = -1;
  final Map<String, BoxScore> _box = {};
  Map<String, List<PlayerGameLine>>? _logs;

  void _sync() {
    if (_rev != store.revision) {
      _rev = store.revision;
      _box.clear();
      _logs = null;
    }
  }

  BoxScore boxScore(Game g) {
    _sync();
    return _box[g.id] ??= _computeBox(g);
  }

  BoxScore _computeBox(Game g) {
    final events = store.eventsFor(g.id);
    final players = [
      for (final t in g.teams) {for (final id in t.playerIds) id: StatLine()..gp = 1},
    ];
    final totals = [StatLine()..gp = 1, StatLine()..gp = 1];
    for (final e in events) {
      if (e.team < 0 || e.team > 1) continue;
      totals[e.team].add(e);
      final pid = e.playerId;
      if (pid == null) continue;
      // Credit the player even if they were moved between teams mid-game.
      final line = players[e.team][pid] ?? players[1 - e.team][pid];
      if (line != null) {
        line.add(e);
      } else {
        players[e.team][pid] = StatLine()
          ..gp = 1
          ..add(e);
      }
    }
    final scores = teamScores(events);
    final winner = g.isFinished ? leaderIndex(scores) : null;
    if (winner != null) {
      for (var t = 0; t < 2; t++) {
        for (final l in players[t].values) {
          if (t == winner) {
            l.wins = 1;
          } else {
            l.losses = 1;
          }
        }
      }
    }
    return BoxScore(
      game: g,
      scores: scores,
      players: players,
      teamTotals: totals,
      winner: winner,
      mvpId: g.mvpOverrideId ?? _pickMvp(players, winner),
    );
  }

  String? _pickMvp(List<Map<String, StatLine>> players, int? winner) {
    String? best;
    var bestScore = double.negativeInfinity;
    final pool = winner == null ? [...players[0].entries, ...players[1].entries] : players[winner].entries;
    for (final e in pool) {
      if (e.value.isEmpty) continue;
      final s = e.value.gameScore;
      if (s > bestScore) {
        bestScore = s;
        best = e.key;
      }
    }
    return best;
  }

  /// Every finished game each player appeared in, newest first.
  Map<String, List<PlayerGameLine>> get _allLogs {
    _sync();
    if (_logs != null) return _logs!;
    final logs = <String, List<PlayerGameLine>>{};
    for (final g in store.allGames.where((g) => g.isFinished)) {
      final box = boxScore(g);
      final day = store.gameDay(g.gameDayId);
      for (var t = 0; t < 2; t++) {
        for (final entry in box.players[t].entries) {
          (logs[entry.key] ??= []).add(PlayerGameLine(g, day, t, entry.value, box.resultFor(t), box.scores));
        }
      }
    }
    for (final l in logs.values) {
      l.sort((a, b) => b.when.compareTo(a.when));
    }
    return _logs = logs;
  }

  TeamRecord teamRecord(Team t) {
    final r = TeamRecord(t);
    final games = store.allGames.where((g) => g.isFinished && g.teams.any((s) => s.teamId == t.id)).toList()
      ..sort((a, b) => (b.startedAt ?? b.createdAt).compareTo(a.startedAt ?? a.createdAt));
    for (final g in games) {
      final side = g.teams.indexWhere((s) => s.teamId == t.id);
      final box = boxScore(g);
      r.games.add(box);
      r.pointsFor += box.scores[side];
      r.pointsAgainst += box.scores[1 - side];
      switch (box.resultFor(side)) {
        case GameResult.win:
          r.wins++;
        case GameResult.loss:
          r.losses++;
        case GameResult.tie:
          r.ties++;
        case null:
          break;
      }
      for (final e in box.players[side].entries) {
        r.players.putIfAbsent(e.key, StatLine.new).merge(e.value);
      }
    }
    return r;
  }

  /// Current teams, best record first.
  List<TeamRecord> standings() => store.teams.map(teamRecord).toList()
    ..sort((a, b) {
      final c = b.winPct.compareTo(a.winPct);
      if (c != 0) return c;
      final w = b.wins.compareTo(a.wins);
      return w != 0 ? w : b.diff.compareTo(a.diff);
    });

  /// The set teams to suggest for Game [number] on [dayId] (the next new game
  /// by default): the winner of the game before stays and the team that has
  /// waited longest comes on (a rematch with two teams). Games are in order of
  /// their numbers, so adding an earlier game from its video works too.
  ///
  /// Null when there's nothing to go on: fewer than two current teams have
  /// someone here, or the game just before isn't in the app or has no result.
  List<Team>? nextMatchup(String dayId, {int? number}) {
    final day = store.gameDay(dayId);
    if (day == null) return null;
    final here = day.attendeeIds.toSet();
    final teams = store.teams.where((t) => t.playerIds.any(here.contains)).toList();
    if (teams.length < 2) return null;
    final n = number ?? store.nextGameNumber(dayId);
    final last = store.gameBefore(dayId, n);
    if (last == null) return [teams[0], teams[1]];
    if (last.number != n - 1 || !last.isFinished) return null;
    final lastPlayed = <String, int>{
      for (final g in store.gamesFor(dayId).where((g) => g.number < n))
        for (final s in g.teams)
          if (s.teamId != null) s.teamId!: g.number,
    };
    int waitedLonger(Team a, Team b) {
      final c = (lastPlayed[a.id] ?? 0).compareTo(lastPlayed[b.id] ?? 0);
      return c != 0 ? c : teams.indexOf(a).compareTo(teams.indexOf(b));
    }

    final w = boxScore(last).winner;
    final stay = w == null ? null : teams.where((t) => t.id == last.teams[w].teamId).firstOrNull;
    if (stay == null) {
      final order = [...teams]..sort(waitedLonger);
      return [order[0], order[1]];
    }
    final others = teams.where((t) => t.id != stay.id).toList()..sort(waitedLonger);
    return [stay, others.first];
  }

  /// [nextMatchup] as game sides, in shirts: the winner keeps the shirt it
  /// wore, the team coming on takes the loser's. The first game of the day
  /// (or after a tie) is black vs white.
  List<TeamSide>? nextSides(String dayId, {int? number}) {
    final n = number ?? store.nextGameNumber(dayId);
    final teams = nextMatchup(dayId, number: n);
    if (teams == null) return null;
    final here = store.gameDay(dayId)!.attendeeIds.toSet();
    var shirts = [shirtBlack, shirtWhite];
    final last = store.gameBefore(dayId, n);
    final w = last == null ? null : boxScore(last).winner;
    if (last != null && w != null && last.teams[w].teamId == teams[0].id) {
      final kept = last.teams[w].colorValue, handedOn = last.teams[1 - w].colorValue;
      if (kept != handedOn) shirts = [kept, handedOn];
    }
    return [
      for (var i = 0; i < 2; i++) teams[i].toSide(present: here)..colorValue = shirts[i],
    ];
  }

  List<PlayerGameLine> gameLog(String playerId, {StatsRange range = StatsRange.allTime, DateTime? now}) {
    final n = now ?? DateTime.now();
    return (_allLogs[playerId] ?? const []).where((l) => range.includes(l.when, n)).toList();
  }

  StatLine career(String playerId, {StatsRange range = StatsRange.allTime, DateTime? now}) {
    final total = StatLine();
    for (final l in gameLog(playerId, range: range, now: now)) {
      total.merge(l.line);
    }
    return total;
  }

  List<LeaderRow> leaders(StatCategory c, {StatsRange range = StatsRange.allTime, int? minGames, DateTime? now}) {
    final min = c.isTotal || c == StatCategory.airballs ? 1 : (minGames ?? store.settings.minGamesForLeaders);
    final rows = <LeaderRow>[];
    for (final p in store.allPlayers) {
      final line = career(p.id, range: range, now: now);
      if (line.gp < min) continue;
      final v = c.valueOf(line);
      if (v == null) continue;
      if (c.isShame && v == 0) continue;
      rows.add(LeaderRow(p, v, line));
    }
    rows.sort((a, b) {
      final cmp = b.value.compareTo(a.value);
      return cmp != 0 ? cmp : b.line.gp.compareTo(a.line.gp);
    });
    return rows;
  }

  /// Win rate with each teammate, best duos first.
  List<TeammateRow> teammates(String playerId, {int minGames = 2}) {
    final games = <String, int>{};
    final wins = <String, int>{};
    for (final l in _allLogs[playerId] ?? const <PlayerGameLine>[]) {
      if (l.result == null) continue;
      for (final mate in l.game.teams[l.team].playerIds) {
        if (mate == playerId) continue;
        games[mate] = (games[mate] ?? 0) + 1;
        if (l.result == GameResult.win) wins[mate] = (wins[mate] ?? 0) + 1;
      }
    }
    final rows = <TeammateRow>[];
    for (final e in games.entries) {
      final p = store.player(e.key);
      if (p == null || e.value < minGames) continue;
      rows.add(TeammateRow(p, e.value, wins[e.key] ?? 0));
    }
    rows.sort((a, b) {
      final c = b.winPct.compareTo(a.winPct);
      return c != 0 ? c : b.games.compareTo(a.games);
    });
    return rows;
  }

  /// e.g. "W3" (three straight wins) or "L2"; null with no decided games.
  String? streak(String playerId) {
    final log = (_allLogs[playerId] ?? const <PlayerGameLine>[])
        .where((l) => l.result == GameResult.win || l.result == GameResult.loss)
        .toList();
    if (log.isEmpty) return null;
    final first = log.first.result;
    var n = 0;
    for (final l in log) {
      if (l.result != first) break;
      n++;
    }
    return '${first == GameResult.win ? 'W' : 'L'}$n';
  }

  /// Best single-game performance for each stat, across everyone.
  List<GameRecord> records({StatsRange range = StatsRange.allTime, DateTime? now}) {
    final defs = <(String, String, int Function(StatLine))>[
      ('Most points', '🏀', (l) => l.pts),
      ('Most threes', '🔥', (l) => l.outM),
      ('Most rebounds', '🧲', (l) => l.reb),
      ('Most assists', '🎯', (l) => l.ast),
      ('Most steals', '🥷', (l) => l.stl),
      ('Most blocks', '🚫', (l) => l.blk),
      ('Most airballs', '💨', (l) => l.airballs),
    ];
    final n = now ?? DateTime.now();
    final out = <GameRecord>[];
    for (final (label, emoji, get) in defs) {
      GameRecord? best;
      for (final entry in _allLogs.entries) {
        final p = store.player(entry.key);
        if (p == null) continue;
        for (final l in entry.value) {
          if (!range.includes(l.when, n)) continue;
          final v = get(l.line);
          if (v > 0 && (best == null || v > best.value)) best = GameRecord(label, emoji, v, p, l);
        }
      }
      if (best != null) out.add(best);
    }
    return out;
  }

  /// Per-player totals for one game day (all its finished games).
  Map<String, StatLine> dayTotals(String dayId) {
    final out = <String, StatLine>{};
    for (final g in store.gamesFor(dayId).where((g) => g.isFinished)) {
      final box = boxScore(g);
      for (final team in box.players) {
        for (final e in team.entries) {
          (out[e.key] ??= StatLine()).merge(e.value);
        }
      }
    }
    return out;
  }

  /// Highest combined game score of the day.
  String? dayMvp(String dayId) {
    String? best;
    var bestScore = double.negativeInfinity;
    for (final e in dayTotals(dayId).entries) {
      if (e.value.isEmpty) continue;
      // Pickup MVPs come from winning: each win is worth a few points.
      final s = e.value.gameScore + e.value.wins * 4;
      if (s > bestScore) {
        bestScore = s;
        best = e.key;
      }
    }
    return best;
  }
}
