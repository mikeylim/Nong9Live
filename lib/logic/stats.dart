import 'package:flutter/material.dart' show Color;

import '../data/app_store.dart';
import '../models/game.dart';
import '../models/game_day.dart';
import '../models/game_event.dart';
import '../models/player.dart';
import '../models/team.dart';
import 'format.dart';
import 'scoring.dart';

/// Accumulated box-score numbers (one game, a day, or a whole career).
class StatLine {
  int gp = 0, wins = 0, losses = 0;

  /// The games among [gp] that count for rebounds, steals and blocks (see [Game.extrasTagged]).
  int gpTagged = 0;
  int pts = 0, ftm = 0, fta = 0, inM = 0, inA = 0, outM = 0, outA = 0;
  int reb = 0, ast = 0, stl = 0, blk = 0, tov = 0, pf = 0, airballs = 0;

  /// Baskets that came off a teammate's pass.
  int assisted = 0;

  /// Points teammates scored off this player's passes.
  int assistPts = 0;

  /// Shots that won a game to a target score.
  int winners = 0;

  /// Points this player had a hand in: scored, or passed for.
  int get created => pts + assistPts;

  int get fgm => inM + outM;
  int get fga => inA + outA;

  /// Baskets with no assist: the player made the shot happen.
  int get solo => fgm - assisted;

  static double? _pct(int m, int a) => a == 0 ? null : m / a;
  double? get fgPct => _pct(fgm, fga);
  double? get outPct => _pct(outM, outA);
  double? get ftPct => _pct(ftm, fta);
  double? get winPct => wins + losses == 0 ? null : wins / (wins + losses);

  bool get isEmpty =>
      pts == 0 && fga == 0 && fta == 0 && reb == 0 && ast == 0 && stl == 0 && blk == 0 && tov == 0 && pf == 0;

  double per(num v) => gp == 0 ? 0 : v / gp;

  /// Whether there's anything to say about rebounds, steals and blocks. If not, show nothing rather than 0.
  bool get hasExtras => gpTagged > 0;

  /// Per game, for rebounds, steals and blocks: over the games that were tagged for them.
  double perTagged(num v) => gpTagged == 0 ? 0 : v / gpTagged;

  /// Simplified Hollinger Game Score: one number for "how good was that".
  double get gameScore => coreScore + 0.5 * reb + stl + 0.7 * blk;

  /// [gameScore] without rebounds, steals and blocks, to compare games that weren't all tagged for them.
  double get coreScore => pts + 0.4 * fgm - 0.7 * fga - 0.4 * (fta - ftm) + 0.7 * ast - 0.4 * pf - tov;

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
    gpTagged += o.gpTagged;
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
    assisted += o.assisted;
    assistPts += o.assistPts;
    winners += o.winners;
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
    this.extras = false,
  });

  final Game game;
  final List<int> scores;

  /// Per team: playerId -> line, in roster order.
  final List<Map<String, StatLine>> players;

  /// Per team totals including team-only (unattributed) events.
  final List<StatLine> teamTotals;
  final int? winner;
  final String? mvpId;

  /// Whether rebounds, steals and blocks are in it: the crew tracks them, and this game was tagged (or is being
  /// scored right now).
  final bool extras;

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

/// When a game was played. Stats added days later from the video carry that later start, so a start that isn't on the
/// run's night (until 6 am) gives way to the run's own date, in game order.
DateTime playedAt(Game game, GameDay? day) {
  final start = game.startedAt, date = day?.date;
  if (date == null) return start ?? game.createdAt;
  final midnight = DateTime(date.year, date.month, date.day);
  if (start != null && !start.isBefore(midnight) && start.difference(midnight).inHours < 30) return start;
  return date.add(Duration(minutes: game.number));
}

/// Sorts games as they were played, first one first: by night, then by game number. Start times won't do within a
/// night: a game added later has a made-up one.
int comparePlayed(Game a, GameDay? dayA, Game b, GameDay? dayB) {
  if (a.gameDayId == b.gameDayId) return a.number.compareTo(b.number);
  final c = (dayA?.date ?? playedAt(a, null)).compareTo(dayB?.date ?? playedAt(b, null));
  return c != 0 ? c : a.gameDayId.compareTo(b.gameDayId);
}

/// One team's results on one game day.
class DayTeamResult {
  DayTeamResult({required this.name, required this.color, this.team});
  final String name;
  final Color color;

  /// Null while the team itself hasn't reached this device.
  final Team? team;
  int wins = 0, losses = 0, ties = 0, diff = 0;
  int get gp => wins + losses + ties;
}

/// A set team's results over every game it played.
class TeamRecord {
  TeamRecord(this.team);
  final Team team;
  int wins = 0, losses = 0, ties = 0, pointsFor = 0, pointsAgainst = 0;

  /// Its finished games, newest first.
  final games = <BoxScore>[];

  /// Each player's numbers in this team's games (including anyone who subbed in).
  final players = <String, StatLine>{};

  int get gp => games.length;
  int get diff => pointsFor - pointsAgainst;
  double get winPct => wins + losses == 0 ? 0 : wins / (wins + losses);

  /// Null until it has won or lost a game.
  double? get winRate => wins + losses == 0 ? null : winPct;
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

  DateTime get when => playedAt(game, day);

  /// The date of its run (a game after midnight still belongs to that night).
  DateTime get date => day?.date ?? when;
}

enum StatsRange {
  allTime('All time'),
  last14('Last 2 weeks', 14),
  last30('Last 30 days', 30);

  const StatsRange(this.label, [this.days]);
  final String label;

  /// How many days back it goes; null for everything.
  final int? days;

  /// Counted in whole days, so a run doesn't drop out partway through an evening.
  bool includes(DateTime d, DateTime now) {
    final back = days;
    if (back == null) return true;
    return DateTime.utc(now.year, now.month, now.day).difference(DateTime.utc(d.year, d.month, d.day)).inDays <= back;
  }
}

/// The leaderboards, in the order they're shown: only what the crew really records. Answer sheets list made
/// shots and assists, so there's no 3P% (nobody logs missed threes; it would read 100%) or fouls. Rebounds, steals
/// and blocks are there only when the crew tracks them: use [shown], not [values].
enum StatCategory {
  totalPoints('Total points', 'PTS', '💯'),
  totalAssists('Total assists', 'AST', '🤝'),
  threes('Threes made', '3PM', '🔥'),
  wins('Wins', 'W', '👑'),
  points('Points per game', 'PPG', '🏀'),
  assists('Assists per game', 'APG', '🎯'),
  winPct('Win %', 'WIN%', '🏆'),
  games('Games played', 'GP', '📅'),
  rebounds('Rebounds per game', 'RPG', '🧲'),
  steals('Steals per game', 'SPG', '🥷'),
  blocks('Blocks per game', 'BPG', '🚫');

  const StatCategory(this.label, this.short, this.emoji);
  final String label;
  final String short;
  final String emoji;

  bool get isExtra => this == rebounds || this == steals || this == blocks;

  static List<StatCategory> shown({required bool extras}) => [
        for (final c in values)
          if (extras || !c.isExtra) c,
      ];

  /// A plain count, so there's no minimum number of games to qualify.
  bool get isTotal => const {wins, totalPoints, totalAssists, threes, games}.contains(this);

  /// The games behind an average: rebounds, steals and blocks only have the ones tagged for them.
  int gamesIn(StatLine l) => isExtra ? l.gpTagged : l.gp;

  double? valueOf(StatLine l) => switch (this) {
        _ when isExtra && !l.hasExtras => null,
        points => l.per(l.pts),
        assists => l.per(l.ast),
        winPct => l.winPct,
        wins => l.wins.toDouble(),
        totalPoints => l.pts.toDouble(),
        totalAssists => l.ast.toDouble(),
        threes => l.outM.toDouble(),
        rebounds => l.perTagged(l.reb),
        steals => l.perTagged(l.stl),
        blocks => l.perTagged(l.blk),
        games => l.gp.toDouble(),
      };

  String format(double v) {
    if (this == winPct) return '${(v * 100).toStringAsFixed(1)}%';
    return v.toStringAsFixed(isTotal ? 0 : 1);
  }

  String detail(StatLine l) => switch (this) {
        points => '${l.pts} pts · ${l.gp} GP',
        assists => '${l.ast} ast · ${l.gp} GP',
        winPct || wins || games => '${l.wins}-${l.losses}',
        totalPoints => '${formatAvg(l.per(l.pts))} PPG · ${l.gp} GP',
        totalAssists => '${formatAvg(l.per(l.ast))} APG · ${l.gp} GP',
        threes => '${l.gp} GP',
        rebounds => '${l.reb} reb · ${l.gpTagged} GP',
        steals => '${l.stl} stl · ${l.gpTagged} GP',
        blocks => '${l.blk} blk · ${l.gpTagged} GP',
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
  GameRecord(this.label, this.emoji, this.value, this.holders);
  final String label;
  final String emoji;
  final int value;

  /// Everyone who has done it and in which game, first to do it first.
  final List<(Player, PlayerGameLine)> holders;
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
    final extras = store.settings.trackExtras && (g.extrasTagged || g.isLive);
    StatLine newLine() => StatLine()
      ..gp = 1
      ..gpTagged = extras ? 1 : 0;
    final players = [
      for (final t in g.teams) {for (final id in t.playerIds) id: newLine()},
    ];
    final totals = [newLine(), newLine()];
    final passedTo = {
      for (final e in events)
        if (e.type == EventType.assist) e.linkedId,
    };
    final byId = {for (final e in events) e.id: e};
    // Credit the player even if they were moved between teams mid-game.
    StatLine lineOf(String pid, int team) =>
        players[team][pid] ?? players[1 - team][pid] ?? (players[team][pid] = newLine());
    for (final e in events) {
      if (e.team < 0 || e.team > 1) continue;
      if (e.type.isExtra && !extras) continue;
      totals[e.team].add(e);
      final pid = e.playerId;
      if (pid == null) continue;
      final line = lineOf(pid, e.team);
      line.add(e);
      if (e.type == EventType.assist) line.assistPts += byId[e.linkedId]?.points ?? 0;
      if (e.type.isMade && e.type.isFieldGoal && passedTo.contains(e.id)) line.assisted++;
    }
    final scores = teamScores(events);
    final winner = g.isFinished ? leaderIndex(scores) : null;
    if (winner != null) {
      final last = events.where((e) => e.points > 0).last;
      if (last.playerId case final pid? when last.team == winner && targetReached(g.rules, scores)) {
        lineOf(pid, winner).winners++;
      }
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
      extras: extras,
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
      l.sort((a, b) => comparePlayed(b.game, b.day, a.game, a.day));
    }
    return _logs = logs;
  }

  TeamRecord teamRecord(Team t) {
    final r = TeamRecord(t);
    final games = store.allGames.where((g) => g.isFinished && g.teams.any((s) => s.teamId == t.id)).toList()
      ..sort((a, b) => comparePlayed(b, store.gameDay(b.gameDayId), a, store.gameDay(a.gameDayId)));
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
    return (_allLogs[playerId] ?? const []).where((l) => range.includes(l.date, n)).toList();
  }

  StatLine career(String playerId, {StatsRange range = StatsRange.allTime, DateTime? now}) {
    final total = StatLine();
    for (final l in gameLog(playerId, range: range, now: now)) {
      total.merge(l.line);
    }
    return total;
  }

  List<LeaderRow> leaders(StatCategory c, {StatsRange range = StatsRange.allTime, int? minGames, DateTime? now}) {
    final min = c.isTotal ? 1 : (minGames ?? store.settings.minGamesForLeaders);
    final rows = <LeaderRow>[];
    for (final p in store.allPlayers) {
      final line = career(p.id, range: range, now: now);
      if (c.gamesIn(line) < min) continue;
      final v = c.valueOf(line);
      if (v == null) continue;
      rows.add(LeaderRow(p, v, line));
    }
    rows.sort((a, b) {
      final cmp = b.value.compareTo(a.value);
      return cmp != 0 ? cmp : b.line.gp.compareTo(a.line.gp);
    });
    return rows;
  }

  /// Where [playerId] stands in the crew on [value], as (place, players ranked). Null until they've played the
  /// crew's minimum number of games (of the ones [tagged] for rebounds, steals and blocks, for those).
  (int, int)? rank(
    String playerId,
    double Function(StatLine) value, {
    bool tagged = false,
    StatsRange range = StatsRange.allTime,
    DateTime? now,
  }) {
    final min = store.settings.minGamesForLeaders;
    int games(StatLine l) => tagged ? l.gpTagged : l.gp;
    final mine = career(playerId, range: range, now: now);
    if (games(mine) < min) return null;
    final all = [
      for (final p in store.allPlayers)
        if (career(p.id, range: range, now: now) case final l when games(l) >= min) value(l),
    ];
    return (1 + all.where((v) => v > value(mine)).length, all.length);
  }

  /// Teammates whose baskets came off [playerId]'s passes ([to]), and whose passes [playerId] scored from ([from]),
  /// with how many, most first.
  ({List<(Player, int)> to, List<(Player, int)> from}) connections(
    String playerId, {
    StatsRange range = StatsRange.allTime,
    DateTime? now,
  }) {
    final to = <String, int>{}, from = <String, int>{};
    for (final l in gameLog(playerId, range: range, now: now)) {
      final events = store.eventsFor(l.game.id);
      final scorers = {
        for (final e in events)
          if (e.type.isMade) e.id: e.playerId,
      };
      for (final e in events.where((e) => e.type == EventType.assist)) {
        final passer = e.playerId, scorer = scorers[e.linkedId];
        if (passer == null || scorer == null) continue;
        if (passer == playerId) to[scorer] = (to[scorer] ?? 0) + 1;
        if (scorer == playerId) from[passer] = (from[passer] ?? 0) + 1;
      }
    }
    List<(Player, int)> most(Map<String, int> counts) => [
          for (final e in counts.entries)
            if (store.player(e.key) case final p?) (p, e.value),
        ]..sort((a, b) => b.$2 != a.$2 ? b.$2.compareTo(a.$2) : a.$1.name.compareTo(b.$1.name));
    return (to: most(to), from: most(from));
  }

  /// [playerId]'s numbers against each set team they've faced. Their own team isn't one of them, even if they
  /// played against it once as a sub.
  List<(Team, StatLine)> versus(String playerId, {StatsRange range = StatsRange.allTime, DateTime? now}) {
    final lines = <String, StatLine>{};
    for (final l in gameLog(playerId, range: range, now: now)) {
      final id = l.game.teams[1 - l.team].teamId;
      if (id != null) (lines[id] ??= StatLine()).merge(l.line);
    }
    return [
      for (final t in [...store.teams, ...store.pastTeams])
        if (lines[t.id] case final line? when !t.playerIds.contains(playerId)) (t, line),
    ];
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

  /// Best single-game performance for each stat, across everyone, with every tie.
  List<GameRecord> records({StatsRange range = StatsRange.allTime, DateTime? now}) {
    final defs = <(String, String, int Function(StatLine))>[
      ('Most points', '🏀', (l) => l.pts),
      ('Most assists', '🎯', (l) => l.ast),
      ('Most threes', '🔥', (l) => l.outM),
      if (store.settings.trackExtras) ...[
        ('Most rebounds', '🧲', (l) => l.reb),
        ('Most steals', '🥷', (l) => l.stl),
        ('Most blocks', '🚫', (l) => l.blk),
      ],
    ];
    final n = now ?? DateTime.now();
    final out = <GameRecord>[];
    for (final (label, emoji, get) in defs) {
      var best = 1;
      var holders = <(Player, PlayerGameLine)>[];
      for (final entry in _allLogs.entries) {
        final p = store.player(entry.key);
        if (p == null) continue;
        for (final l in entry.value) {
          final v = get(l.line);
          if (v < best || !range.includes(l.date, n)) continue;
          if (v > best) holders = [];
          best = v;
          holders.add((p, l));
        }
      }
      if (holders.isEmpty) continue;
      holders.sort((a, b) {
        final c = comparePlayed(a.$2.game, a.$2.day, b.$2.game, b.$2.day);
        return c != 0 ? c : a.$1.name.compareTo(b.$1.name);
      });
      out.add(GameRecord(label, emoji, best, holders));
    }
    return out;
  }

  /// How each team did on one game day (finished games only), most wins first.
  /// Sides made up just for a game ("Black") aren't teams, so they're left out.
  List<DayTeamResult> dayTeams(String dayId) {
    final out = <String, DayTeamResult>{};
    for (final g in store.gamesFor(dayId).where((g) => g.isFinished)) {
      final box = boxScore(g);
      for (var t = 0; t < 2; t++) {
        final side = g.teams[t], id = side.teamId;
        if (id == null) continue;
        final team = store.team(id);
        final r = out[id] ??= DayTeamResult(
          name: team?.name ?? side.name,
          color: team?.color ?? side.color,
          team: team,
        );
        r.diff += box.scores[t] - box.scores[1 - t];
        switch (box.resultFor(t)) {
          case GameResult.win:
            r.wins++;
          case GameResult.loss:
            r.losses++;
          case GameResult.tie || null:
            r.ties++;
        }
      }
    }
    return out.values.toList()
      ..sort((a, b) {
        final w = b.wins.compareTo(a.wins);
        if (w != 0) return w;
        final l = a.losses.compareTo(b.losses);
        return l != 0 ? l : b.diff.compareTo(a.diff);
      });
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

  /// Whether a night's rebounds, steals and blocks can be compared: every finished game was tagged for them.
  /// Otherwise whoever played in the tagged games would look better.
  bool dayExtras(String dayId) {
    final done = store.gamesFor(dayId).where((g) => g.isFinished);
    return done.isNotEmpty && done.every((g) => boxScore(g).extras);
  }

  /// Highest combined game score of the day.
  String? dayMvp(String dayId) {
    String? best;
    var bestScore = double.negativeInfinity;
    final extras = dayExtras(dayId);
    for (final e in dayTotals(dayId).entries) {
      if (e.value.isEmpty) continue;
      // Pickup MVPs come from winning: each win is worth a few points.
      final s = (extras ? e.value.gameScore : e.value.coreScore) + e.value.wins * 4;
      if (s > bestScore) {
        bestScore = s;
        best = e.key;
      }
    }
    return best;
  }
}
