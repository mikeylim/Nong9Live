import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:hive_ce/hive.dart';
import 'package:uuid/uuid.dart';

import '../models/app_settings.dart';
import '../models/game.dart';
import '../models/game_day.dart';
import '../models/game_event.dart';
import '../models/player.dart';
import '../models/team.dart';

const _uuid = Uuid();
String newId() => _uuid.v4();

DateTime dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

enum ChangeKind { player, gameDay, game, settings, team }

/// A local edit, announced so the cloud sync can push it.
@immutable
class StoreChange {
  const StoreChange(this.kind, this.id);
  final ChangeKind kind;
  final String id;
  String get key => '${kind.name}/$id';

  @override
  bool operator ==(Object other) => other is StoreChange && other.kind == kind && other.id == id;
  @override
  int get hashCode => Object.hash(kind, id);
  @override
  String toString() => 'StoreChange($key)';
}

/// Single source of truth. Everything lives in memory (a pickup group's
/// history is small) and every change is written through to Hive as JSON.
///
/// Local edits are announced on [changes]; edits that arrive from the cloud
/// go through the `remote*` methods, which update the data without
/// announcing it again (that would echo it straight back to the cloud).
class AppStore extends ChangeNotifier {
  AppStore._(this._playersBox, this._daysBox, this._gamesBox, this._eventsBox, this._metaBox, this._teamsBox);

  static const backupFormat = 'nong9live-backup';
  static const backupVersion = 1;

  final Box<String> _playersBox;
  final Box<String> _daysBox;
  final Box<String> _gamesBox;
  final Box<String> _eventsBox;
  final Box<String> _metaBox;
  final Box<String> _teamsBox;

  final Map<String, Player> _players = {};
  final Map<String, Team> _teams = {};
  final Map<String, GameDay> _days = {};
  final Map<String, Game> _games = {};
  final Map<String, List<GameEvent>> _events = {};
  AppSettings settings = AppSettings();

  final _changes = StreamController<StoreChange>.broadcast(sync: true);

  /// Every local edit, as it happens.
  Stream<StoreChange> get changes => _changes.stream;

  int _revision = 0;
  int _batchDepth = 0;
  bool _batchDirty = false;
  bool _canEdit = true;

  /// Bumped on every change; lets derived data (stats) cache safely.
  int get revision => _revision;

  /// False for crew members who can only view (the UI hides editing).
  bool get canEdit => _canEdit;
  void setCanEdit(bool value) {
    if (value == _canEdit) return;
    _canEdit = value;
    notifyListeners();
  }

  /// Call after `Hive.initFlutter()`. [inMemory] keeps nothing on disk;
  /// [namespace] keeps a crew's data apart from this phone's own data.
  static Future<AppStore> open({bool inMemory = false, String? namespace}) async {
    Future<Box<String>> box(String base) => Hive.openBox<String>(
          namespace == null ? base : '${base}_$namespace',
          bytes: inMemory ? Uint8List(0) : null,
        );
    final store = AppStore._(
      await box('players'),
      await box('gameDays'),
      await box('games'),
      await box('events'),
      await box('meta'),
      await box('teams'),
    );
    store._load();
    return store;
  }

  void _load() {
    Map<String, dynamic> dec(String s) => (jsonDecode(s) as Map).cast<String, dynamic>();
    for (final s in _playersBox.values) {
      final p = Player.fromJson(dec(s));
      _players[p.id] = p;
    }
    for (final s in _daysBox.values) {
      final d = GameDay.fromJson(dec(s));
      _days[d.id] = d;
    }
    for (final s in _gamesBox.values) {
      final g = Game.fromJson(dec(s));
      _games[g.id] = g;
    }
    for (final s in _eventsBox.values) {
      final e = GameEvent.fromJson(dec(s));
      (_events[e.gameId] ??= []).add(e);
    }
    for (final list in _events.values) {
      list.sort((a, b) => a.at.compareTo(b.at));
    }
    for (final s in _teamsBox.values) {
      final t = Team.fromJson(dec(s));
      _teams[t.id] = t;
    }
    final rawSettings = _metaBox.get('settings');
    if (rawSettings != null) settings = AppSettings.fromJson(dec(rawSettings));
  }

  /// Whether anything is stored yet.
  bool get isEmpty => _players.isEmpty && _days.isEmpty && _games.isEmpty;

  void _changed() {
    _revision++;
    if (_batchDepth > 0) {
      _batchDirty = true;
      return;
    }
    notifyListeners();
  }

  void _emit(ChangeKind kind, String id) {
    if (_changes.hasListener) _changes.add(StoreChange(kind, id));
  }

  /// Applies many changes with a single UI refresh at the end.
  void batch(void Function() fn) {
    _batchDepth++;
    try {
      fn();
    } finally {
      _batchDepth--;
      if (_batchDepth == 0 && _batchDirty) {
        _batchDirty = false;
        notifyListeners();
      }
    }
  }

  void _put(Box<String> box, String id, Map<String, dynamic> json) {
    unawaited(box.put(id, jsonEncode(json)));
  }

  @override
  void dispose() {
    _changes.close();
    super.dispose();
  }

  // ------------------------------------------------------------- settings

  void saveSettings() {
    _put(_metaBox, 'settings', settings.toJson());
    _changed();
    _emit(ChangeKind.settings, 'crew');
  }

  // -------------------------------------------------------------- players

  /// Active players sorted by name.
  List<Player> get players => allPlayers.where((p) => !p.archived).toList();

  List<Player> get allPlayers =>
      _players.values.toList()..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

  Player? player(String? id) => id == null ? null : _players[id];

  void savePlayer(Player p) {
    _players[p.id] = p;
    _put(_playersBox, p.id, p.toJson());
    _changed();
    _emit(ChangeKind.player, p.id);
  }

  /// Whether a player appears in any game (then we archive instead of delete
  /// so box scores keep their names).
  bool playerHasGames(String id) => _games.values.any((g) => g.allPlayerIds.contains(id));

  void deletePlayer(String id) {
    if (playerHasGames(id)) {
      final p = _players[id];
      if (p == null) return;
      p.archived = true;
      savePlayer(p);
      return;
    }
    _players.remove(id);
    unawaited(_playersBox.delete(id));
    final touchedDays = <String>[];
    for (final d in _days.values) {
      if (d.attendeeIds.remove(id)) {
        _put(_daysBox, d.id, d.toJson());
        touchedDays.add(d.id);
      }
    }
    _changed();
    _emit(ChangeKind.player, id);
    for (final d in touchedDays) {
      _emit(ChangeKind.gameDay, d);
    }
  }

  // ---------------------------------------------------------------- teams

  /// Current teams, in the order they were made.
  List<Team> get teams => _teams.values.where((t) => !t.archived).toList()
    ..sort((a, b) => a.createdAt.compareTo(b.createdAt));

  /// Teams from earlier seasons, newest first.
  List<Team> get pastTeams => _teams.values.where((t) => t.archived).toList()
    ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

  Team? team(String? id) => id == null ? null : _teams[id];

  /// The current team [playerId] plays for, if any.
  Team? teamOf(String playerId) => teams.where((t) => t.playerIds.contains(playerId)).firstOrNull;

  /// Names each set team's side after the team most of its players are on, so a side of mostly subs counts for the
  /// team that really played. A tie changes nothing, nor would the same team on both sides. Pickup sides and teams
  /// from earlier seasons keep their names.
  void nameByMostPlayers(List<TeamSide> sides) {
    final now = [
      for (final s in sides)
        if (team(s.teamId) case final own? when !own.archived) _mostPlayers(s) ?? own else null,
    ];
    if (now[0] != null && now[0]?.id == now[1]?.id) return;
    for (final (i, t) in now.indexed) {
      if (t == null || t.id == sides[i].teamId) continue;
      sides[i]
        ..name = t.name
        ..teamId = t.id;
    }
  }

  /// The current team with the most players on [side]; null for a tie.
  Team? _mostPlayers(TeamSide side) {
    final counts = [for (final t in teams) (t, side.playerIds.where(t.playerIds.contains).length)]
      ..sort((a, b) => b.$2.compareTo(a.$2));
    if (counts.isEmpty || counts.first.$2 == 0) return null;
    return counts.length > 1 && counts[1].$2 == counts.first.$2 ? null : counts.first.$1;
  }

  /// [players] team by team, then whoever has no team (null); by name within each. Teams with nobody in
  /// [players] are left out, and a crew without teams gets one group.
  List<(Team?, List<Player>)> byTeam(Iterable<Player> players) {
    final sorted = players.toList()..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return [
      for (final t in <Team?>[...teams, null])
        if (sorted.where((p) => teamOf(p.id)?.id == t?.id).toList() case final group when group.isNotEmpty) (t, group),
    ];
  }

  /// Saves [t]. A player is on one current team at a time, so anyone on [t]
  /// leaves the team they were on.
  void saveTeam(Team t) {
    final touched = <Team>[];
    if (!t.archived) {
      for (final other in teams) {
        if (other.id == t.id) continue;
        final before = other.playerIds.length;
        other.playerIds.removeWhere(t.playerIds.contains);
        if (other.playerIds.length != before) touched.add(other);
      }
    }
    batch(() {
      for (final x in [...touched, t]) {
        _teams[x.id] = x;
        _put(_teamsBox, x.id, x.toJson());
        _changed();
        _emit(ChangeKind.team, x.id);
      }
    });
  }

  /// Whether a team has played (then it's retired instead of deleted, so its
  /// record and box scores keep their name).
  bool teamHasGames(String id) => _games.values.any((g) => g.teams.any((s) => s.teamId == id));

  /// Deletes a team, or retires it if it has played.
  void deleteTeam(String id) {
    final t = _teams[id];
    if (t == null) return;
    if (teamHasGames(id)) {
      t.archived = true;
      saveTeam(t);
      return;
    }
    _teams.remove(id);
    unawaited(_teamsBox.delete(id));
    _changed();
    _emit(ChangeKind.team, id);
  }

  /// A new season: every current team becomes a past team (records kept).
  void retireTeams() {
    batch(() {
      for (final t in teams) {
        t.archived = true;
        saveTeam(t);
      }
    });
  }

  // ------------------------------------------------------------ game days

  /// Most recent first.
  List<GameDay> get gameDays => _days.values.toList()
    ..sort((a, b) {
      final c = b.date.compareTo(a.date);
      return c != 0 ? c : b.createdAt.compareTo(a.createdAt);
    });

  GameDay? gameDay(String? id) => id == null ? null : _days[id];

  GameDay? gameDayOn(DateTime date) {
    final d = dateOnly(date);
    for (final day in gameDays) {
      if (dateOnly(day.date) == d) return day;
    }
    return null;
  }

  GameDay createGameDay({required DateTime date, String? location, required List<String> attendeeIds}) {
    final day = GameDay(
      id: newId(),
      date: date,
      location: location?.trim().isEmpty == true ? null : location?.trim(),
      attendeeIds: attendeeIds,
    );
    if (day.location != null && day.location != settings.lastLocation) {
      settings.lastLocation = day.location;
      _put(_metaBox, 'settings', settings.toJson());
      _emit(ChangeKind.settings, 'crew');
    }
    saveGameDay(day);
    return day;
  }

  void saveGameDay(GameDay d) {
    _days[d.id] = d;
    _put(_daysBox, d.id, d.toJson());
    _changed();
    _emit(ChangeKind.gameDay, d.id);
  }

  void deleteGameDay(String id) {
    final games = gamesFor(id);
    for (final g in games) {
      _deleteGameData(g.id);
    }
    _days.remove(id);
    unawaited(_daysBox.delete(id));
    _changed();
    for (final g in games) {
      _emit(ChangeKind.game, g.id);
    }
    _emit(ChangeKind.gameDay, id);
  }

  // ---------------------------------------------------------------- games

  Game? game(String? id) => id == null ? null : _games[id];

  List<Game> gamesFor(String dayId) =>
      _games.values.where((g) => g.gameDayId == dayId).toList()..sort((a, b) => a.number.compareTo(b.number));

  List<Game> get allGames => _games.values.toList();

  /// The most recently started game that is still in progress (not one
  /// that's only reopened to fix stats).
  Game? get liveGame {
    final live = _games.values.where((g) => g.isLive && !g.isFixing).toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return live.firstOrNull;
  }

  /// The number a new game on this run gets unless the scorekeeper picks one.
  ///
  /// On the night itself that's one past the highest. Games added later (from
  /// their videos) fill the first number that's missing.
  int nextGameNumber(String dayId, {DateTime? now}) {
    final taken = {for (final g in gamesFor(dayId)) g.number};
    final day = gameDay(dayId);
    // A run can go past midnight: the night ends at 5 am.
    final tonight = day == null || (now ?? DateTime.now()).isBefore(dateOnly(day.date).add(const Duration(hours: 29)));
    if (tonight) return taken.fold<int>(0, (m, n) => n > m ? n : m) + 1;
    var n = 1;
    while (taken.contains(n)) {
      n++;
    }
    return n;
  }

  /// The game before Game [number] on this run: the closest lower number.
  Game? gameBefore(String dayId, int number) => gamesFor(dayId).where((g) => g.number < number).lastOrNull;

  /// The game on this run that already uses [number], other than [exceptId].
  Game? gameNumbered(String dayId, int number, {String? exceptId}) =>
      gamesFor(dayId).where((g) => g.number == number && g.id != exceptId).firstOrNull;

  Game createGame({
    required String gameDayId,
    required List<TeamSide> teams,
    required GameRules rules,
    int? number,
  }) {
    final game = Game(
      id: newId(),
      gameDayId: gameDayId,
      number: number ?? nextGameNumber(gameDayId),
      teams: teams,
      rules: rules,
      startedAt: DateTime.now(),
      clockRemainingMs: rules.minutes == null ? null : rules.minutes! * 60000,
    );
    saveGame(game);
    return game;
  }

  /// A game that was played already, to be filled in from its [video] or by
  /// hand. A draft: it isn't in the stats until that's done.
  Game createPlayedGame({
    required String gameDayId,
    required List<TeamSide> teams,
    required GameRules rules,
    required int number,
    VideoLink? video,
  }) {
    final start = _playedStart(gameDayId, number);
    final game = Game(
      id: newId(),
      gameDayId: gameDayId,
      number: number,
      teams: teams,
      rules: rules,
      status: GameStatus.draft,
      startedAt: start,
      // The video starts with the game, so its times are the game's times.
      videos: [if (video != null) video..anchorMs = start.millisecondsSinceEpoch],
    );
    saveGame(game);
    return game;
  }

  /// When a played game tipped off isn't known. This keeps it on its night and
  /// in order: soon after the game before it, or when the run began.
  DateTime _playedStart(String dayId, int number) {
    final night = gameDay(dayId)!.date;
    final before = gameBefore(dayId, number);
    final end = before?.endedAt ?? before?.startedAt;
    final midnight = dateOnly(night);
    final sameNight = end != null && !end.isBefore(midnight) && end.difference(midnight).inHours < 29;
    return sameNight ? end.add(const Duration(minutes: 2)) : night;
  }

  /// Gives [g] a new number, e.g. to match the game's video. If another game
  /// on the same run already has that number, the two swap.
  /// Returns the game it swapped with, if any.
  Game? renumberGame(Game g, int number) {
    if (g.number == number) return null;
    final other = gameNumbered(g.gameDayId, number, exceptId: g.id);
    batch(() {
      if (other != null) {
        other.number = g.number;
        saveGame(other);
      }
      g.number = number;
      saveGame(g);
    });
    return other;
  }

  void saveGame(Game g) {
    _games[g.id] = g;
    _put(_gamesBox, g.id, g.toJson());
    _changed();
    _emit(ChangeKind.game, g.id);
  }

  void finishGame(Game g) {
    if (g.clockRunning) {
      g.clockRemainingMs = g.clockRemainingAt(DateTime.now());
      g.clockStartedAt = null;
    }
    // Rebounds, steals and blocks logged during the game itself: it counts for them. One added in a later fix doesn't
    // mean the whole game was gone through.
    if (!g.isFixing && settings.trackExtras && eventsFor(g.id).any((e) => e.type.isExtra)) g.extrasTagged = true;
    g.status = GameStatus.finished;
    g.endedAt ??= DateTime.now(); // a stats fix keeps the game's length
    saveGame(g);
  }

  /// Reopening this soon after the end means play goes on (an early "End
  /// game"); later it's a stats fix.
  static const resumeWindow = Duration(minutes: 5);

  /// Reopens a finished game. Within [resumeWindow] of the end the game
  /// carries on as if it never ended. After that it's a stats fix
  /// ([Game.isFixing]): the game keeps its length, so its clock doesn't run
  /// and the time spent fixing never counts.
  void reopenGame(Game g, {DateTime? now}) {
    final t = now ?? DateTime.now();
    g.status = GameStatus.live;
    if (g.endedAt != null && t.difference(g.endedAt!) < resumeWindow) g.endedAt = null;
    saveGame(g);
  }

  /// The time stamped on a new play. While fixing stats it's right after the
  /// last play, never "now", so a fix can't stretch the game.
  DateTime playTime(Game g, {DateTime? now}) {
    if (!g.isFixing) return now ?? DateTime.now();
    final last = eventsFor(g.id).lastOrNull?.at ?? g.startedAt ?? g.endedAt!;
    return last.add(const Duration(milliseconds: 1));
  }

  void _deleteGameData(String gameId) {
    final events = _events.remove(gameId) ?? const <GameEvent>[];
    if (events.isNotEmpty) unawaited(_eventsBox.deleteAll(events.map((e) => e.id)));
    _games.remove(gameId);
    unawaited(_gamesBox.delete(gameId));
  }

  void deleteGame(String gameId) {
    _deleteGameData(gameId);
    _changed();
    _emit(ChangeKind.game, gameId);
  }

  // --------------------------------------------------------------- events

  List<GameEvent> eventsFor(String gameId) => List.unmodifiable(_events[gameId] ?? const []);

  void addEvent(GameEvent e) {
    final list = _events[e.gameId] ??= [];
    list.add(e);
    if (list.length > 1 && list[list.length - 2].at.isAfter(e.at)) {
      list.sort((a, b) => a.at.compareTo(b.at));
    }
    _put(_eventsBox, e.id, e.toJson());
    _changed();
    _emit(ChangeKind.game, e.gameId);
  }

  /// Removes an event plus anything linked to it (e.g. the assist on a shot).
  void removeEvent(GameEvent e) {
    final list = _events[e.gameId];
    if (list == null) return;
    final doomed = list.where((x) => x.id == e.id || x.linkedId == e.id).toList();
    for (final x in doomed) {
      list.remove(x);
      unawaited(_eventsBox.delete(x.id));
    }
    _changed();
    _emit(ChangeKind.game, e.gameId);
  }

  /// Moves a play (and its linked assist/rebound) to [at], e.g. its moment in
  /// the video, which also gives it a trusted time.
  void retimeEvent(GameEvent e, DateTime at) {
    final list = _events[e.gameId];
    if (list == null) return;
    final shift = at.difference(e.at);
    for (var i = 0; i < list.length; i++) {
      final x = list[i];
      if (x.id != e.id && x.linkedId != e.id) continue;
      list[i] = x.copyWith(at: x.at.add(shift), untimed: false);
      _put(_eventsBox, x.id, list[i].toJson());
    }
    list.sort((a, b) => a.at.compareTo(b.at));
    _changed();
    _emit(ChangeKind.game, e.gameId);
  }

  /// Undo the latest primary event (and its linked assist/rebound).
  GameEvent? undoLast(String gameId) {
    final list = _events[gameId];
    if (list == null || list.isEmpty) return null;
    var target = list.last;
    if (target.linkedId != null) {
      target = list.firstWhere((x) => x.id == target.linkedId, orElse: () => target);
    }
    removeEvent(target);
    return target;
  }

  // ------------------------------------------------------- remote changes
  // Changes that came from the cloud: stored and shown, never re-announced.

  void remotePutPlayer(Player p) {
    _players[p.id] = p;
    _put(_playersBox, p.id, p.toJson());
    _changed();
  }

  void remoteDeletePlayer(String id) {
    if (_players.remove(id) == null) return;
    unawaited(_playersBox.delete(id));
    _changed();
  }

  void remotePutTeam(Team t) {
    _teams[t.id] = t;
    _put(_teamsBox, t.id, t.toJson());
    _changed();
  }

  void remoteDeleteTeam(String id) {
    if (_teams.remove(id) == null) return;
    unawaited(_teamsBox.delete(id));
    _changed();
  }

  void remotePutGameDay(GameDay d) {
    _days[d.id] = d;
    _put(_daysBox, d.id, d.toJson());
    _changed();
  }

  void remoteDeleteGameDay(String id) {
    if (_days.remove(id) == null) return;
    unawaited(_daysBox.delete(id));
    _changed();
  }

  /// Replaces a game and its whole play-by-play.
  void remotePutGame(Game g, List<GameEvent> events) {
    final old = _events[g.id] ?? const <GameEvent>[];
    final keep = {for (final e in events) e.id};
    final gone = old.where((e) => !keep.contains(e.id)).map((e) => e.id).toList();
    if (gone.isNotEmpty) unawaited(_eventsBox.deleteAll(gone));
    _games[g.id] = g;
    _events[g.id] = [...events]..sort((a, b) => a.at.compareTo(b.at));
    _put(_gamesBox, g.id, g.toJson());
    unawaited(_eventsBox.putAll({for (final e in events) e.id: jsonEncode(e.toJson())}));
    _changed();
  }

  void remoteDeleteGame(String id) {
    if (!_games.containsKey(id)) return;
    _deleteGameData(id);
    _changed();
  }

  /// Crew-wide settings (name, default rules...) changed elsewhere.
  void remoteCrewSettings(Map<String, dynamic> crew) {
    settings.applyCrewJson(crew);
    _put(_metaBox, 'settings', settings.toJson());
    _changed();
  }

  // --------------------------------------------------------------- backup

  Map<String, dynamic> toBackup() => {
        'format': backupFormat,
        'version': backupVersion,
        'exportedAt': DateTime.now().toIso8601String(),
        'settings': settings.toJson(),
        'players': _players.values.map((p) => p.toJson()).toList(),
        'gameDays': _days.values.map((d) => d.toJson()).toList(),
        'games': _games.values.map((g) => g.toJson()).toList(),
        'events': [for (final l in _events.values) ...l.map((e) => e.toJson())],
        'teams': _teams.values.map((t) => t.toJson()).toList(),
      };

  Set<StoreChange> _allKeys() => {
        for (final id in _players.keys) StoreChange(ChangeKind.player, id),
        for (final id in _days.keys) StoreChange(ChangeKind.gameDay, id),
        for (final id in _games.keys) StoreChange(ChangeKind.game, id),
        for (final id in _teams.keys) StoreChange(ChangeKind.team, id),
      };

  /// Replaces all data with a backup. Throws [FormatException] if invalid.
  Future<void> restoreBackup(Map<String, dynamic> json) async {
    if (json['format'] != backupFormat) {
      throw const FormatException('Not a Nong9 Live backup file');
    }
    List<Map<String, dynamic>> list(String k) =>
        ((json[k] as List?) ?? []).map((e) => (e as Map).cast<String, dynamic>()).toList();
    // Parse everything first so a bad file can't leave us half-restored.
    final players = list('players').map(Player.fromJson).toList();
    final days = list('gameDays').map(GameDay.fromJson).toList();
    final games = list('games').map(Game.fromJson).toList();
    final events = list('events').map(GameEvent.fromJson).toList();
    final teams = list('teams').map(Team.fromJson).toList();
    final newSettings =
        json['settings'] is Map ? AppSettings.fromJson((json['settings'] as Map).cast<String, dynamic>()) : settings;

    final before = _allKeys();
    await _clear();
    for (final p in players) {
      _players[p.id] = p;
    }
    for (final d in days) {
      _days[d.id] = d;
    }
    for (final g in games) {
      _games[g.id] = g;
    }
    for (final e in events) {
      (_events[e.gameId] ??= []).add(e);
    }
    for (final l in _events.values) {
      l.sort((a, b) => a.at.compareTo(b.at));
    }
    for (final t in teams) {
      _teams[t.id] = t;
    }
    settings = newSettings;
    String enc(Map<String, dynamic> m) => jsonEncode(m);
    await _playersBox.putAll({for (final p in players) p.id: enc(p.toJson())});
    await _daysBox.putAll({for (final d in days) d.id: enc(d.toJson())});
    await _gamesBox.putAll({for (final g in games) g.id: enc(g.toJson())});
    await _eventsBox.putAll({for (final e in events) e.id: enc(e.toJson())});
    await _teamsBox.putAll({for (final t in teams) t.id: enc(t.toJson())});
    await _metaBox.put('settings', enc(settings.toJson()));
    _changed();
    // Announce everything new, plus whatever the backup no longer has.
    for (final c in {...before, ..._allKeys()}) {
      _emit(c.kind, c.id);
    }
    _emit(ChangeKind.settings, 'crew');
  }

  Future<void> _clear() async {
    _players.clear();
    _days.clear();
    _games.clear();
    _events.clear();
    _teams.clear();
    await Future.wait([
      _playersBox.clear(),
      _daysBox.clear(),
      _gamesBox.clear(),
      _eventsBox.clear(),
      _teamsBox.clear(),
    ]);
  }

  /// Deletes every player, run and game (in a crew: for everyone).
  Future<void> clearAll() async {
    final before = _allKeys();
    await _clear();
    _changed();
    for (final c in before) {
      _emit(c.kind, c.id);
    }
  }
}
