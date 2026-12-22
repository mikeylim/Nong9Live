import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../data/app_store.dart';
import '../../logic/format.dart';
import '../../logic/stats.dart';
import '../../models/player.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common.dart';
import '../teams/teams_view.dart';
import 'player_detail_screen.dart';
import 'player_edit_screen.dart';

/// How the Players screen is ordered: by name, grouped by team, or by a stat (best first).
enum PlayerSort {
  team('Team'),
  name('A–Z'),
  points('PPG', StatCategory.points),
  assists('APG', StatCategory.assists),
  winPct('WIN%', StatCategory.winPct),
  wins('W', StatCategory.wins),
  threes('3PM', StatCategory.threes),
  rebounds('RPG', StatCategory.rebounds),
  steals('SPG', StatCategory.steals),
  blocks('BPG', StatCategory.blocks);

  const PlayerSort(this.label, [this.stat]);
  final String label;
  final StatCategory? stat;
}

class PlayersScreen extends StatefulWidget {
  const PlayersScreen({super.key});

  @override
  State<PlayersScreen> createState() => _PlayersScreenState();
}

class _PlayersScreenState extends State<PlayersScreen> {
  String _query = '';
  bool _showArchived = false;
  bool _teams = false;
  PlayerSort _sort = PlayerSort.team;

  /// [players] (already by name) in the chosen order, in groups: one per team when sorting by team, else just one
  /// without a title.
  List<(String?, List<Player>)> _groups(AppStore store, StatsEngine stats, List<Player> players) {
    if (_sort == PlayerSort.team && store.teams.isNotEmpty) {
      return [
        for (final t in store.teams) (t.name, players.where((p) => store.teamOf(p.id)?.id == t.id).toList()),
        ('No team', players.where((p) => store.teamOf(p.id) == null).toList()),
      ].where((g) => g.$2.isNotEmpty).toList();
    }
    final stat = _sort.stat;
    if (stat == null) return [(null, players)];
    final minGames = stat.isTotal ? 1 : store.settings.minGamesForLeaders;
    // Like the leaderboards: too few games to qualify goes after everyone who does, no games goes last.
    int tier(StatLine l) => l.gp == 0 ? 2 : (l.gp < minGames ? 1 : 0);
    final lines = {for (final p in players) p.id: stats.career(p.id)};
    final sorted = [...players]
      ..sort((a, b) {
        final x = lines[a.id]!, y = lines[b.id]!;
        final t = tier(x).compareTo(tier(y));
        if (t != 0) return t;
        final v = (stat.valueOf(y) ?? -1).compareTo(stat.valueOf(x) ?? -1);
        if (v != 0) return v;
        final g = y.gp.compareTo(x.gp);
        return g != 0 ? g : a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
    return [(null, sorted)];
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<AppStore>();
    final stats = context.read<StatsEngine>();
    final all = _showArchived ? store.allPlayers : store.players;
    final q = _query.toLowerCase();
    final players = all
        .where(
          (p) =>
              q.isEmpty ||
              p.name.toLowerCase().contains(q) ||
              (p.nickname?.toLowerCase().contains(q) ?? false) ||
              '${p.jerseyNumber ?? ''}' == q,
        )
        .toList();
    final hasArchived = store.allPlayers.any((p) => p.archived);
    final minGames = store.settings.minGamesForLeaders;
    final sorts = [
      for (final s in PlayerSort.values)
        if (store.settings.trackExtras || !(s.stat?.isExtra ?? false)) s,
    ];
    if (!sorts.contains(_sort)) _sort = PlayerSort.name;
    final stat = _sort.stat;
    final someUnder = stat != null && !stat.isTotal && players.any((p) => stats.career(p.id).gp < minGames);

    return Scaffold(
      appBar: AppBar(
        title: Text(_teams ? 'Teams · ${store.teams.length}' : 'Players · ${store.players.length}'),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(52),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: SizedBox(
              width: double.infinity,
              child: SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: false, icon: Icon(Icons.person_rounded), label: Text('Players')),
                  ButtonSegment(value: true, icon: Icon(Icons.groups_rounded), label: Text('Teams')),
                ],
                selected: {_teams},
                showSelectedIcon: false,
                onSelectionChanged: (s) => setState(() => _teams = s.first),
              ),
            ),
          ),
        ),
        actions: [
          if (hasArchived && !_teams)
            IconButton(
              tooltip: _showArchived ? 'Hide archived' : 'Show archived',
              icon: Icon(_showArchived ? Icons.inventory_2_rounded : Icons.inventory_2_outlined),
              onPressed: () => setState(() => _showArchived = !_showArchived),
            ),
        ],
      ),
      floatingActionButton: store.canEdit && _teams && (store.teams.isNotEmpty || store.pastTeams.isNotEmpty)
          ? FloatingActionButton.extended(
              heroTag: 'newTeam',
              onPressed: () => newTeam(context),
              icon: const Icon(Icons.group_add_rounded),
              label: const Text('New team'),
            )
          : store.canEdit && !_teams
          ? FloatingActionButton.extended(
              onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const PlayerEditScreen())),
              icon: const Icon(Icons.person_add_alt_1_rounded),
              label: const Text('Add player'),
            )
          : null,
      body: _teams
          ? const TeamsView()
          : all.isEmpty
          ? EmptyState(
              emoji: '👟',
              title: 'Build your roster',
              message:
                  'Add everyone in your run. Each player gets a card with position, size, '
                  'strengths & weaknesses, and stats that build up every week.',
              action: store.canEdit
                  ? FilledButton.icon(
                      icon: const Icon(Icons.person_add_alt_1_rounded),
                      label: const Text('Add first player'),
                      onPressed: () =>
                          Navigator.push(context, MaterialPageRoute(builder: (_) => const PlayerEditScreen())),
                    )
                  : null,
            )
          : CustomScrollView(
              slivers: [
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                    child: TextField(
                      decoration: const InputDecoration(
                        prefixIcon: Icon(Icons.search_rounded),
                        hintText: 'Search name, nickname or #',
                      ),
                      onChanged: (v) => setState(() => _query = v.trim()),
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: SizedBox(
                    height: 44,
                    child: ListView.separated(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      scrollDirection: Axis.horizontal,
                      itemCount: sorts.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 8),
                      itemBuilder: (_, i) {
                        final s = sorts[i];
                        return ChoiceChip(
                          label: Text(s.label),
                          selected: s == _sort,
                          onSelected: (_) => setState(() => _sort = s),
                        );
                      },
                    ),
                  ),
                ),
                if (someUnder)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 6, 20, 0),
                      child: Text(
                        'Players with fewer than $minGames games come last.',
                        style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 12),
                      ),
                    ),
                  ),
                for (final (title, group) in _groups(store, stats, players)) ...[
                  if (title != null) SliverToBoxAdapter(child: SectionHeader('$title · ${group.length}')),
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(16, title == null ? 12 : 0, 16, 0),
                    sliver: SliverGrid.builder(
                      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                        maxCrossAxisExtent: 220,
                        mainAxisSpacing: 12,
                        crossAxisSpacing: 12,
                        mainAxisExtent: 236,
                      ),
                      itemCount: group.length,
                      itemBuilder: (context, i) =>
                          _PlayerCard(player: group[i], line: stats.career(group[i].id), sortedBy: stat),
                    ),
                  ),
                ],
                const SliverToBoxAdapter(child: SizedBox(height: 100)),
              ],
            ),
    );
  }
}

/// Trading-card style tile.
class _PlayerCard extends StatelessWidget {
  const _PlayerCard({required this.player, required this.line, this.sortedBy});
  final Player player;
  final StatLine line;

  /// The stat the screen is sorted by: always on the card, highlighted.
  final StatCategory? sortedBy;

  List<StatCategory> get _shown => [
    StatCategory.points,
    StatCategory.assists,
    if (sortedBy == null || sortedBy == StatCategory.points || sortedBy == StatCategory.assists)
      StatCategory.winPct
    else
      sortedBy!,
  ];

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final p = player;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => PlayerDetailScreen(playerId: p.id))),
        child: Opacity(
          opacity: p.archived ? 0.55 : 1,
          child: Column(
            children: [
              SizedBox(
                height: 104,
                child: Stack(
                  children: [
                    Positioned.fill(
                      bottom: 34,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [p.color, Color.lerp(p.color, Colors.black, 0.45)!],
                          ),
                        ),
                      ),
                    ),
                    if (p.jerseyNumber != null)
                      Positioned(
                        right: 10,
                        top: 4,
                        child: Text(
                          '${p.jerseyNumber}',
                          style: scoreStyle(40, color: Colors.white.withValues(alpha: 0.35)),
                        ),
                      ),
                    Align(
                      alignment: Alignment.bottomCenter,
                      child: PlayerAvatar(player: p, size: 64, ring: cs.surfaceContainer),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 6, 10, 0),
                child: Column(
                  children: [
                    Text(
                      p.displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    Text(
                      [
                        if (context.read<AppStore>().teamOf(p.id) case final t?) t.name,
                        if (p.nickname?.isNotEmpty == true) p.name,
                        if (p.positionLabel.isNotEmpty) p.positionLabel,
                      ].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12.5, fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
              ),
              const Spacer(),
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
                child: line.gp == 0
                    ? Text('No games yet', style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12.5))
                    : Row(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: [for (final c in _shown) _mini(c, cs)],
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _value(StatCategory c) {
    final v = c.valueOf(line);
    if (v == null) return '–';
    return c == StatCategory.winPct ? '${(v * 100).round()}%' : c.isTotal ? c.format(v) : formatAvg(v);
  }

  Widget _mini(StatCategory c, ColorScheme cs) => Expanded(
    child: FittedBox(
      fit: BoxFit.scaleDown,
      child: Column(
        children: [
          Text(
            _value(c),
            style: scoreStyle(20, weight: FontWeight.w800, color: c == sortedBy ? AppColors.orange : null),
          ),
          Text(
            c.short,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w800,
              color: c == sortedBy ? AppColors.orange : cs.onSurfaceVariant,
            ),
          ),
        ],
      ),
    ),
  );
}
