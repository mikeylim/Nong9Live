import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../data/app_store.dart';
import '../../logic/format.dart';
import '../../logic/play_style.dart';
import '../../logic/stats.dart';
import '../../logic/team_balancer.dart';
import '../../models/game.dart';
import '../../models/player.dart';
import '../../models/team.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common.dart';
import '../../widgets/game_widgets.dart';
import '../../cloud/ai_jobs.dart';
import '../video/video_widgets.dart';
import 'baskets_screen.dart';
import 'game_summary_screen.dart';
import 'live_game_screen.dart';

/// Players per side unless fewer people are here: 5 on 5.
const defaultTeamSize = 5;

/// Pick teams + rules for the next game, then tip off.
class TeamBuilderScreen extends StatefulWidget {
  const TeamBuilderScreen({super.key, required this.dayId, this.initialTeams, this.lockFirstTeam = false, this.number});
  final String dayId;

  /// The game number to start with; the next one if null.
  final int? number;
  final List<TeamSide>? initialTeams;

  /// "Winner stays": keep team 1 fixed and fill challengers from the bench.
  final bool lockFirstTeam;

  @override
  State<TeamBuilderScreen> createState() => _TeamBuilderScreenState();
}

class _TeamBuilderScreenState extends State<TeamBuilderScreen> {
  final _rng = Random();
  late List<TeamSide> _teams;
  late GameRules _rules;
  late int _size;
  final _locked = [false, false];
  bool _showEveryone = false;
  Game? _previous;

  /// A number the scorekeeper picked, e.g. to match the video; else the next one.
  int? _number;

  /// Where the suggested teams and shirts come from, or why there are none.
  String? _note;

  /// The suggestion as it was made: until someone changes it, picking
  /// another game number makes a new one.
  String? _suggested;

  AppStore get _store => context.read<AppStore>();

  @override
  void initState() {
    super.initState();
    final store = _store;
    final day = store.gameDay(widget.dayId)!;
    _number = widget.number;
    if (widget.initialTeams != null) {
      _previous = store.gameBefore(widget.dayId, _gameNumber);
      _teams = widget.initialTeams!.map((t) => t.copy()).toList();
    } else {
      _suggest();
    }
    _rules = (_previous?.rules ?? store.settings.defaultRules).copy();
    // 5 a side (full-court pickup), or fewer when not enough people are here. Set teams with a sub
    // still bring everyone who's here; this is how many Balance and Random pick.
    _size = min(defaultTeamSize, max(1, day.attendeeIds.length ~/ 2));
    _locked[0] = widget.lockFirstTeam;
  }

  /// Teams and shirts for this game number, from the game just before it
  /// (winner stays in its shirt, the team that has waited longest comes on in
  /// the loser's). Without a result to go on, it leaves the teams to you.
  void _suggest() {
    final stats = context.read<StatsEngine>();
    final n = _gameNumber;
    final last = _previous = _store.gameBefore(widget.dayId, n);
    final matchup = stats.nextSides(widget.dayId, number: n);
    _note = null;
    if (matchup != null) {
      _teams = matchup;
      final w = last == null ? null : stats.boxScore(last).winner;
      if (w != null && last!.teams[w].teamId == matchup[0].teamId) {
        _note =
            'Suggested from ${last.title}, which ${last.teams[w].name} won in '
            '${shirtName(last.teams[w].colorValue).toLowerCase()}.';
      }
    } else if (last != null) {
      _teams = [
        for (final t in last.teams)
          TeamSide(name: t.teamId == null ? t.name : shirtName(t.colorValue), colorValue: t.colorValue),
      ];
      if (last.number != n - 1) {
        _note = "Game ${n - 1} isn't in the app, so pick the teams and shirts yourself.";
      } else if (!last.isFinished) {
        _note = '${last.title} has no result yet, so pick the teams and shirts yourself.';
      }
    } else {
      _teams = [
        TeamSide(name: shirtName(shirtBlack), colorValue: shirtBlack),
        TeamSide(name: shirtName(shirtWhite), colorValue: shirtWhite),
      ];
    }
    _suggested = _snapshot();
  }

  String _snapshot() => jsonEncode([for (final t in _teams) t.toJson()]);

  /// Swaps the two sides' shirts (the teams stay put).
  void _swapShirts() => setState(() => swapShirts(_teams[0], _teams[1]));

  /// Who's checked in for this run.
  Set<String> get _here => _store.gameDay(widget.dayId)!.attendeeIds.toSet();

  /// Puts set team [t] on a side (or takes it off if it's already on one).
  void _pickSetTeam(Team t) {
    final at = _teams.indexWhere((s) => s.teamId == t.id);
    if (at >= 0) {
      if (_locked[at]) return;
      final shirt = _teams[at].colorValue;
      setState(() => _teams[at] = TeamSide(name: shirtName(shirt), colorValue: shirt));
      return;
    }
    final open = [
      for (var i = 0; i < 2; i++)
        if (!_locked[i]) i,
    ];
    if (open.isEmpty) return;
    final i = open.firstWhere((i) => _teams[i].teamId == null, orElse: () => open.last);
    setState(() {
      // The team plays in the shirt this side is wearing, not its team color.
      _teams[i] = t.toSide(present: _here)..colorValue = _teams[i].colorValue;
      _teams[1 - i].playerIds.removeWhere(_teams[i].playerIds.contains);
      _store.nameByMostPlayers(_teams);
    });
  }

  Widget _setTeamPicker(ColorScheme cs) {
    final teams = _store.teams;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
            child: Text(
              'Your teams: tap two for the matchup',
              style: TextStyle(fontWeight: FontWeight.w700, color: cs.onSurfaceVariant),
            ),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final t in teams)
                FilterChip(
                  avatar: TeamSwatch(color: t.color, size: 16),
                  label: Text(t.name),
                  selected: _teams.any((s) => s.teamId == t.id),
                  showCheckmark: false,
                  onSelected: (_) => _pickSetTeam(t),
                ),
            ],
          ),
          if (_note != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
              child: Text(_note!, style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13)),
            ),
        ],
      ),
    );
  }

  List<Player> get _pool {
    final store = _store;
    final day = store.gameDay(widget.dayId)!;
    final here = day.attendeeIds.map(store.player).whereType<Player>().toList();
    final assigned = _teams.expand((t) => t.playerIds).toSet();
    final ids = here.map((p) => p.id).toSet();
    final extra = store.players.where((p) => !ids.contains(p.id) && (_showEveryone || assigned.contains(p.id)));
    return [...here, ...extra];
  }

  int? _teamOf(String id) {
    for (var i = 0; i < 2; i++) {
      if (_teams[i].playerIds.contains(id)) return i;
    }
    return null;
  }

  /// How many games each player has already played today (fair rotation).
  Map<String, int> get _gamesToday {
    final m = <String, int>{};
    for (final g in _store.gamesFor(widget.dayId)) {
      for (final id in g.allPlayerIds) {
        m[id] = (m[id] ?? 0) + 1;
      }
    }
    return m;
  }

  /// Picks [count] players from [candidates], favoring who played least.
  List<Player> _prioritized(List<Player> candidates, int count) {
    final played = _gamesToday;
    final shuffled = [...candidates]..shuffle(_rng);
    shuffled.sort((a, b) => (played[a.id] ?? 0).compareTo(played[b.id] ?? 0));
    return shuffled.take(count).toList();
  }

  void _cycle(Player p) {
    final t = _teamOf(p.id);
    if (t != null && _locked[t]) {
      toast(context, '${_teams[t].name} is locked. Unlock it to make changes.');
      return;
    }
    setState(() {
      if (t != null) _teams[t].playerIds.remove(p.id);
      final next = t == null ? 0 : (t == 0 ? 1 : null);
      if (next != null && !_locked[next]) {
        _teams[next].playerIds.add(p.id);
      } else if (next == 0 && _locked[0] && !_locked[1]) {
        _teams[1].playerIds.add(p.id);
      }
      _store.nameByMostPlayers(_teams);
    });
  }

  void _makeTeams({required bool balanced}) {
    final pool = _pool;
    final strengthOf = CrewStyles(context.read<StatsEngine>()).strength;
    setState(() {
      for (var i = 0; i < 2; i++) {
        if (!_locked[i]) _teams[i].teamId = null;
      }
      final lockedIdx = _locked[0] ? 0 : (_locked[1] ? 1 : null);
      if (lockedIdx != null) {
        // Fill the other side from the bench.
        final keep = _teams[lockedIdx].playerIds.toSet();
        final bench = pool.where((p) => !keep.contains(p.id)).toList();
        final size = keep.isEmpty ? _size : keep.length;
        final other = 1 - lockedIdx;
        List<Player> chosen;
        if (balanced) {
          final target = TeamBalancer.totalStrength(keep.map(_store.player).whereType<Player>(), strengthOf);
          chosen = _closestSubset(_prioritized(bench, min(bench.length, size + 2)), size, target, strengthOf);
        } else {
          chosen = _prioritized(bench, size);
        }
        _teams[other].playerIds = chosen.map((p) => p.id).toList();
        return;
      }
      final chosen = _prioritized(pool, min(pool.length, _size * 2));
      final split = balanced ? TeamBalancer.balance(chosen, _rng, strengthOf: strengthOf) : TeamBalancer.random(chosen, _rng);
      _teams[0].playerIds = split[0];
      _teams[1].playerIds = split[1];
    });
  }

  /// Subset of [cands] of size [k] whose total strength is closest to [target].
  List<Player> _closestSubset(List<Player> cands, int k, double target, double Function(Player) strengthOf) {
    if (cands.length <= k) return cands;
    List<Player>? best;
    var bestDiff = double.infinity;
    void search(int start, List<Player> acc) {
      if (acc.length == k) {
        final d = (TeamBalancer.totalStrength(acc, strengthOf) - target).abs() + _rng.nextDouble() * 0.2;
        if (d < bestDiff) {
          bestDiff = d;
          best = [...acc];
        }
        return;
      }
      for (var i = start; i <= cands.length - (k - acc.length); i++) {
        acc.add(cands[i]);
        search(i + 1, acc);
        acc.removeLast();
      }
    }

    search(0, []);
    return best ?? cands.take(k).toList();
  }

  Future<void> _editTeam(int i) async {
    final picked = await pickTeamColor(context, current: _teams[i].color);
    if (picked == null) return;
    setState(() {
      final wasPreset = teamColorPresets.any((c) => c.$1 == _teams[i].name);
      _teams[i].colorValue = picked.$2.toARGB32();
      if (wasPreset || _teams[i].name.isEmpty) _teams[i].name = picked.$1;
    });
  }

  Future<void> _renameTeam(int i) async {
    final c = TextEditingController(text: _teams[i].name);
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Team name'),
        content: TextField(
          controller: c,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: const Text('Save')),
        ],
      ),
    );
    if (name != null && name.trim().isNotEmpty) setState(() => _teams[i].name = name.trim());
  }

  /// The picked number, unless another game took it since.
  int get _gameNumber {
    final n = _number;
    return n != null && _store.gameNumbered(widget.dayId, n) == null ? n : _store.nextGameNumber(widget.dayId);
  }

  Future<void> _pickNumber() async {
    final n = await askGameNumber(context, store: _store, dayId: widget.dayId, current: _gameNumber);
    if (n == null || !mounted) return;
    setState(() {
      final untouched = _suggested != null && _suggested == _snapshot() && !_locked.contains(true);
      _number = n;
      _note = null;
      if (untouched) _suggest();
    });
  }

  /// A game nobody scored live: type its baskets in, or have the AI draft
  /// them from the video (on the game's page).
  Future<void> _playedAlready() async {
    if (_teams.any((t) => t.playerIds.isEmpty)) {
      toast(context, 'Pick who played on each team first.');
      return;
    }
    var typeIn = true;
    if (aiJobsOf(context) != null) {
      final picked = await showModalBottomSheet<bool>(context: context, builder: (_) => const _PlayedAlreadySheet());
      if (picked == null || !mounted) return;
      typeIn = picked;
    }
    final video = typeIn ? null : await promptVideoLink(context, titleHint: 'Title (optional)');
    if (!mounted || (!typeIn && video == null)) return;
    final game = _store.createPlayedGame(
      gameDayId: widget.dayId,
      teams: _teams.map((t) => t.copy()).toList(),
      rules: _rules.copy(),
      number: _gameNumber,
      video: video,
    );
    // The game's page either way, so that's where "back" goes from typing in.
    final nav = Navigator.of(context);
    nav.pushReplacement(MaterialPageRoute(builder: (_) => GameSummaryScreen(gameId: game.id)));
    if (typeIn) nav.push(MaterialPageRoute(builder: (_) => BasketsScreen(gameId: game.id)));
  }

  void _start() {
    final store = _store;
    final game = store.createGame(
      gameDayId: widget.dayId,
      teams: _teams.map((t) => t.copy()).toList(),
      rules: _rules.copy(),
      number: _gameNumber,
    );
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(builder: (_) => LiveGameScreen(gameId: game.id, justStarted: true)),
    );
  }

  @override
  Widget build(BuildContext context) {
    context.watch<AppStore>();
    final pool = _pool;
    final played = _gamesToday;
    final cs = Theme.of(context).colorScheme;
    final number = _gameNumber;
    final bench = pool.where((p) => _teamOf(p.id) == null).toList();

    return Scaffold(
      appBar: AppBar(
        title: Tooltip(
          message: 'Change game number',
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: _pickNumber,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(child: Text('Game $number · Teams', overflow: TextOverflow.ellipsis)),
                  const SizedBox(width: 6),
                  Icon(Icons.edit_rounded, size: 18, color: cs.onSurfaceVariant),
                ],
              ),
            ),
          ),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 120),
        children: [
          if (_store.teams.isNotEmpty) _setTeamPicker(cs),
          Row(
            children: [
              for (var i = 0; i < 2; i++) ...[if (i == 1) const SizedBox(width: 10), Expanded(child: _teamHeader(i))],
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Players per team',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontWeight: FontWeight.w700, color: cs.onSurfaceVariant),
                ),
              ),
              IconButton.filledTonal(
                onPressed: _size > 1 ? () => setState(() => _size--) : null,
                icon: const Icon(Icons.remove_rounded),
              ),
              SizedBox(
                width: 44,
                child: Center(child: Text('$_size', style: scoreStyle(26))),
              ),
              IconButton.filledTonal(
                onPressed: _size < 12 ? () => setState(() => _size++) : null,
                icon: const Icon(Icons.add_rounded),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                FilledButton.tonalIcon(
                  icon: const Text('⚖️'),
                  label: const Text('Balance'),
                  onPressed: () => _makeTeams(balanced: true),
                ),
                const SizedBox(width: 8),
                FilledButton.tonalIcon(
                  icon: const Text('🎲'),
                  label: const Text('Random'),
                  onPressed: () => _makeTeams(balanced: false),
                ),
                if (_previous != null) ...[
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.replay_rounded),
                    label: const Text('Same as last'),
                    onPressed: () => setState(() {
                      _teams = _previous!.teams.map((t) => t.copy()).toList();
                      _locked[0] = _locked[1] = false;
                    }),
                  ),
                ],
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  icon: const Icon(Icons.swap_horiz_rounded),
                  label: const Text('Swap shirts'),
                  onPressed: _swapShirts,
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  icon: const Icon(Icons.clear_all_rounded),
                  label: const Text('Clear'),
                  onPressed: () => setState(() {
                    for (var i = 0; i < 2; i++) {
                      if (!_locked[i]) _teams[i].playerIds.clear();
                    }
                  }),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 12, 4, 6),
            child: Text(
              'Tap a player to move them: bench → ${_teams[0].name} → ${_teams[1].name}. '
              '${_teams.any((t) => t.teamId != null) ? 'A side plays as the team most of its players are on. ' : ''}'
              'Balance uses points, assists and win rate; whoever has played the fewest games today gets in first.',
              style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
            ),
          ),
          Card(
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (final (team, group) in _store.byTeam(pool)) ...[
                  if (_store.teams.isNotEmpty) TeamGroupHeader(team: team, count: group.length),
                  for (final p in group) _playerRow(p, played[p.id] ?? 0),
                ],
                SwitchListTile(
                  value: _showEveryone,
                  onChanged: (v) => setState(() => _showEveryone = v),
                  title: const Text('Show whole roster', style: TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: const Text('Include players not checked in today'),
                ),
              ],
            ),
          ),
          if (bench.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
              child: Text(
                'Sitting out: ${bench.map((p) => p.displayName).join(', ')}',
                style: TextStyle(color: cs.onSurfaceVariant, fontWeight: FontWeight.w600),
              ),
            ),
          const SectionHeader('Rules', padding: EdgeInsets.fromLTRB(4, 24, 0, 10)),
          _RulesEditor(rules: _rules, onChanged: () => setState(() {})),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              FilledButton.icon(
                icon: const Icon(Icons.sports_rounded),
                label: Text(
                  _teams.every((t) => t.playerIds.isEmpty)
                      ? 'Tip off (team score only)'
                      : 'Tip off · ${_teams[0].playerIds.length} vs ${_teams[1].playerIds.length}',
                ),
                onPressed: _start,
              ),
              TextButton.icon(
                icon: const Icon(Icons.history_rounded),
                label: const Text('Played already? Add its stats'),
                onPressed: _playedAlready,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _teamHeader(int i) {
    final t = _teams[i];
    final cs = Theme.of(context).colorScheme;
    final players = t.playerIds.map(_store.player).whereType<Player>().toList();
    final here = _here;
    final missing = _store.team(t.teamId)?.playerIds.where((id) => !here.contains(id)).length ?? 0;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: () => _editTeam(i),
            child: Container(
              height: 46,
              color: t.color,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Row(
                children: [
                  Icon(Icons.palette_rounded, size: 18, color: t.onColor.withValues(alpha: 0.8)),
                  const Spacer(),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: _locked[i] ? 'Unlock team' : 'Lock team (winner stays)',
                    icon: Icon(_locked[i] ? Icons.lock_rounded : Icons.lock_open_rounded, color: t.onColor, size: 20),
                    onPressed: () => setState(() {
                      _locked[i] = !_locked[i];
                      if (_locked[i]) _locked[1 - i] = false;
                    }),
                  ),
                ],
              ),
            ),
          ),
          InkWell(
            onTap: () => _renameTeam(i),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          t.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                      ),
                      Icon(Icons.edit_rounded, size: 14, color: cs.onSurfaceVariant),
                    ],
                  ),
                  Text(
                    '${players.length} players'
                    '${missing > 0 ? ' · $missing not here' : ''}',
                    style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _playerRow(Player p, int gamesToday) {
    final career = context.read<StatsEngine>().career(p.id);
    final t = _teamOf(p.id);
    final cs = Theme.of(context).colorScheme;
    Widget dot(int i) {
      final selected = t == i;
      final team = _teams[i];
      return GestureDetector(
        onTap: () => setState(() {
          if (_locked[i] && !selected) return;
          final cur = _teamOf(p.id);
          if (cur != null && _locked[cur]) return;
          if (cur != null) _teams[cur].playerIds.remove(p.id);
          if (!selected) team.playerIds.add(p.id);
          _store.nameByMostPlayers(_teams);
        }),
        // Each button wears its side's shirt colour (W on white, B on black), faint until picked.
        child: Semantics(
          button: true,
          selected: selected,
          label: '${p.displayName}: ${team.name}',
          excludeSemantics: true,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            width: 40,
            height: 40,
            margin: const EdgeInsets.only(left: 6),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: selected ? team.color : team.color.withValues(alpha: 0.16),
              border: Border.all(
                color: selected ? AppColors.orange : visibleTeamColorIn(context, team.color).withValues(alpha: 0.7),
                width: selected ? 2.5 : 1.5,
              ),
            ),
            alignment: Alignment.center,
            child: Text(
              sideLetter(team),
              style: TextStyle(
                fontWeight: FontWeight.w900,
                color: selected ? team.onColor : visibleTeamColorIn(context, team.color),
              ),
            ),
          ),
        ),
      );
    }

    return InkWell(
      onTap: () => _cycle(p),
      child: Container(
        decoration: BoxDecoration(
          border: Border(
            left: BorderSide(
              width: 5,
              color: t == null ? Colors.transparent : visibleTeamColorIn(context, _teams[t].color),
            ),
          ),
        ),
        padding: const EdgeInsets.fromLTRB(10, 8, 12, 8),
        child: Row(
          children: [
            PlayerAvatar(player: p, size: 40),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(p.displayName, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15.5)),
                  Text.rich(
                    TextSpan(
                      children: [
                        if (p.positionLabel.isNotEmpty)
                          TextSpan(
                            text: '${p.positionLabel}  ',
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        TextSpan(
                          text: [
                            if (career.gp > 0) '${formatAvg(career.per(career.pts))} PPG',
                            if (gamesToday > 0) 'played $gamesToday today',
                          ].join(' · '),
                        ),
                      ],
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12.5),
                  ),
                ],
              ),
            ),
            dot(0),
            dot(1),
          ],
        ),
      ),
    );
  }
}

/// Two ways to add a game that's over: true to type it in, false for the AI.
class _PlayedAlreadySheet extends StatelessWidget {
  const _PlayedAlreadySheet();

  @override
  Widget build(BuildContext context) {
    Widget option(String emoji, String title, String subtitle, bool typeIn) => Card(
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        leading: Text(emoji, style: const TextStyle(fontSize: 28)),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
        subtitle: Text(subtitle),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () => Navigator.pop(context, typeIn),
      ),
    );
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text("Add this game's stats", style: Theme.of(context).textTheme.headlineSmall),
            const SizedBox(height: 12),
            option('✍️', 'Type in the baskets', 'The time, who scored and the assist, or paste a whole list', true),
            const SizedBox(height: 4),
            option('🤖', 'Make stats with AI', 'It watches the YouTube video; you check what it found', false),
          ],
        ),
      ),
    );
  }
}

class _RulesEditor extends StatelessWidget {
  const _RulesEditor({required this.rules, required this.onChanged});
  final GameRules rules;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    Widget label(String s) => Padding(
      padding: const EdgeInsets.only(bottom: 8, top: 14),
      child: Text(
        s,
        style: TextStyle(fontWeight: FontWeight.w700, color: cs.onSurfaceVariant),
      ),
    );
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            label('Scoring'),
            SizedBox(
              width: double.infinity,
              child: SegmentedButton<ScoringMode>(
                segments: const [
                  ButtonSegment(value: ScoringMode.standard, label: Text('2s & 3s')),
                  ButtonSegment(value: ScoringMode.streetball, label: Text('1s & 2s')),
                ],
                selected: {rules.scoring},
                onSelectionChanged: (s) {
                  rules.scoring = s.first;
                  onChanged();
                },
              ),
            ),
            label('Game to'),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final v in <int?>[null, 11, 15, 21, 32])
                  ChoiceChip(
                    label: Text(v == null ? 'No limit' : '$v'),
                    selected: rules.targetScore == v,
                    onSelected: (_) {
                      rules.targetScore = v;
                      onChanged();
                    },
                  ),
                ActionChip(
                  label: Text(
                    rules.targetScore != null && ![11, 15, 21, 32].contains(rules.targetScore)
                        ? '${rules.targetScore} ✎'
                        : 'Custom',
                  ),
                  onPressed: () async {
                    final v = await _askNumber(context, 'Play to how many points?', rules.targetScore ?? 21);
                    if (v != null && v > 0) {
                      rules.targetScore = v;
                      onChanged();
                    }
                  },
                ),
              ],
            ),
            if (rules.targetScore != null)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: rules.winByTwo,
                onChanged: (v) {
                  rules.winByTwo = v;
                  onChanged();
                },
                title: const Text('Win by 2', style: TextStyle(fontWeight: FontWeight.w600)),
              ),
            label('Game clock'),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final v in <int?>[null, 8, 10, 12, 15, 20])
                  ChoiceChip(
                    label: Text(v == null ? 'Off' : '$v min'),
                    selected: rules.minutes == v,
                    onSelected: (_) {
                      rules.minutes = v;
                      onChanged();
                    },
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<int?> _askNumber(BuildContext context, String title, int initial) {
    final c = TextEditingController(text: '$initial');
    return showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(controller: c, autofocus: true, keyboardType: TextInputType.number),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, int.tryParse(c.text)), child: const Text('OK')),
        ],
      ),
    );
  }
}
