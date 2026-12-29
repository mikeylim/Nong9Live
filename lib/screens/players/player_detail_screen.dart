import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../data/app_store.dart';
import '../../data/photo_store.dart';
import '../../logic/format.dart';
import '../../logic/play_style.dart';
import '../../logic/stats.dart';
import '../../models/player.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common.dart';
import '../game/game_summary_screen.dart';
import '../teams/team_screen.dart';
import 'player_edit_screen.dart';
import 'player_sections.dart';

class PlayerDetailScreen extends StatefulWidget {
  const PlayerDetailScreen({super.key, required this.playerId});
  final String playerId;

  @override
  State<PlayerDetailScreen> createState() => _PlayerDetailScreenState();
}

class _PlayerDetailScreenState extends State<PlayerDetailScreen> {
  StatsRange _range = StatsRange.allTime;
  bool _allGames = false;

  @override
  Widget build(BuildContext context) {
    final store = context.watch<AppStore>();
    final stats = context.read<StatsEngine>();
    final p = store.player(widget.playerId);
    if (p == null) {
      return const Scaffold(
        body: EmptyState(emoji: '🤷', title: 'Player not found'),
      );
    }
    final line = stats.career(p.id, range: _range);
    final log = stats.gameLog(p.id, range: _range);
    final metric = store.settings.metric;
    final streak = stats.streak(p.id);
    final mates = stats.teammates(p.id);
    final links = stats.connections(p.id, range: _range);
    final versus = stats.versus(p.id, range: _range);
    final cs = Theme.of(context).colorScheme;
    // Always from every game, whatever period the stats above show.
    final styles = CrewStyles(stats);
    final style = styles.of(p.id);
    final careerGames = stats.career(p.id).gp;

    int high(int Function(StatLine) f) => log.fold<int>(0, (m, l) => f(l.line) > m ? f(l.line) : m);

    return Scaffold(
      body: CustomScrollView(
        slivers: [
          SliverAppBar(
            pinned: true,
            expandedHeight: 300,
            backgroundColor: Color.lerp(p.color, Colors.black, 0.35),
            foregroundColor: Colors.white,
            actions: [
              if (store.canEdit) ...[
                IconButton(
                  tooltip: 'Edit',
                  icon: const Icon(Icons.edit_rounded),
                  onPressed: () =>
                      Navigator.push(context, MaterialPageRoute(builder: (_) => PlayerEditScreen(existing: p))),
                ),
                PopupMenuButton<String>(
                  onSelected: (v) async {
                    if (v == 'archive') {
                      p.archived = !p.archived;
                      store.savePlayer(p);
                    } else if (v == 'delete') {
                      final hasGames = store.playerHasGames(p.id);
                      final ok = await confirm(
                        context,
                        title: hasGames ? 'Archive ${p.name}?' : 'Delete ${p.name}?',
                        message: hasGames
                            ? 'They have played games, so they will be archived (hidden from the roster) '
                                  'and their stats stay in old box scores.'
                            : 'This player will be removed.',
                        confirmLabel: hasGames ? 'Archive' : 'Delete',
                        destructive: !hasGames,
                      );
                      if (!ok || !context.mounted) return;
                      if (!hasGames) {
                        Navigator.pop(context);
                        await PhotoStore.delete(p.photoPath);
                      }
                      store.deletePlayer(p.id);
                    }
                  },
                  itemBuilder: (_) => [
                    PopupMenuItem(value: 'archive', child: Text(p.archived ? 'Unarchive' : 'Archive (left the group)')),
                    const PopupMenuItem(value: 'delete', child: Text('Delete')),
                  ],
                ),
              ],
            ],
            flexibleSpace: FlexibleSpaceBar(
              collapseMode: CollapseMode.pin,
              background: _Hero(player: p, metric: metric, streak: streak),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 48),
            sliver: SliverList.list(
              children: [
                if (store.teamOf(p.id) case final team?) ...[
                  Card(
                    child: ListTile(
                      leading: TeamSwatch(color: team.color, size: 22),
                      title: Text(team.name, style: const TextStyle(fontWeight: FontWeight.w800)),
                      subtitle: Text('Team · ${stats.teamRecord(team).label}'),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () =>
                          Navigator.push(context, MaterialPageRoute(builder: (_) => TeamScreen(teamId: team.id))),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                SegmentedButton<StatsRange>(
                  segments: [for (final r in StatsRange.values) ButtonSegment(value: r, label: Text(r.label))],
                  selected: {_range},
                  showSelectedIcon: false,
                  onSelectionChanged: (s) => setState(() => _range = s.first),
                ),
                const SizedBox(height: 12),
                if (line.gp == 0)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Text(
                        _range == StatsRange.allTime
                            ? 'No games yet. Stats show up after their first game.'
                            : 'No games in this period.',
                        style: TextStyle(color: cs.onSurfaceVariant),
                      ),
                    ),
                  )
                else ...[
                  _statGrid(stats, line, extras: store.settings.trackExtras),
                  const SizedBox(height: 10),
                  _badges(context, line, streak, high),
                ],
                if (careerGames > FormCard.games) ...[
                  const SectionHeader('Last ${FormCard.games} games', padding: EdgeInsets.fromLTRB(4, 24, 0, 10)),
                  FormCard(log: stats.gameLog(p.id), usual: stats.career(p.id)),
                ],
                if (log.length >= 2) ...[
                  const SectionHeader('Points per game', padding: EdgeInsets.fromLTRB(4, 24, 0, 10)),
                  _PointsChart(log: log.take(20).toList().reversed.toList()),
                ],
                const SectionHeader('Play style', padding: EdgeInsets.fromLTRB(4, 24, 0, 10)),
                _PlayStyleCard(styles: styles, style: style, games: careerGames),
                if ((style?.tags.isNotEmpty ?? false) || p.strengths.isNotEmpty || p.weaknesses.isNotEmpty) ...[
                  const SectionHeader('Scouting report', padding: EdgeInsets.fromLTRB(4, 24, 0, 10)),
                  _ScoutingCard(player: p, tags: style?.tags ?? const []),
                ],
                if (p.bio?.isNotEmpty == true) ...[
                  const SectionHeader('About', padding: EdgeInsets.fromLTRB(4, 24, 0, 10)),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(p.bio!, style: const TextStyle(fontSize: 15)),
                    ),
                  ),
                ],
                if (links.to.isNotEmpty || links.from.isNotEmpty) ...[
                  const SectionHeader('Connections', padding: EdgeInsets.fromLTRB(4, 24, 0, 10)),
                  ConnectionsCard(to: links.to, from: links.from),
                ],
                if (versus.isNotEmpty) ...[
                  const SectionHeader('Against each team', padding: EdgeInsets.fromLTRB(4, 24, 0, 10)),
                  VersusCard(rows: versus),
                ],
                if (mates.isNotEmpty) ...[
                  const SectionHeader('Best teammates', padding: EdgeInsets.fromLTRB(4, 24, 0, 10)),
                  Card(
                    child: Column(
                      children: [
                        for (final m in mates.take(4))
                          ListTile(
                            leading: PlayerAvatar(player: m.player, size: 36),
                            title: Text(m.player.displayName, style: const TextStyle(fontWeight: FontWeight.w700)),
                            subtitle: Text('${m.wins}-${m.games - m.wins} together'),
                            trailing: Text(formatPct(m.winPct), style: scoreStyle(20, weight: FontWeight.w800)),
                            onTap: () => Navigator.push(
                              context,
                              MaterialPageRoute(builder: (_) => PlayerDetailScreen(playerId: m.player.id)),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
                if (log.isNotEmpty) ...[
                  const SectionHeader('Game log', padding: EdgeInsets.fromLTRB(4, 24, 0, 10)),
                  Card(
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      children: [
                        for (final l in (_allGames ? log : log.take(8))) _GameLogRow(line: l),
                        if (log.length > 8)
                          TextButton(
                            onPressed: () => setState(() => _allGames = !_allGames),
                            child: Text(_allGames ? 'Show less' : 'Show all ${log.length} games'),
                          ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Rows of three: totals and record, averages, then the baskets.
  Widget _statGrid(StatsEngine stats, StatLine l, {required bool extras}) {
    String place(double Function(StatLine) value, {bool tagged = false}) =>
        switch (stats.rank(widget.playerId, value, range: _range, tagged: tagged)) {
          (final n, final of) => '${ordinal(n)} of $of',
          null => 'not ranked yet',
        };
    StatBox total(String label, int Function(StatLine) of, {bool highlight = false}) =>
        StatBox(label: label, value: '${of(l)}', sub: place((x) => of(x).toDouble()), highlight: highlight);
    StatBox average(String label, int Function(StatLine) of) =>
        StatBox(label: label, value: formatAvg(l.per(of(l))), sub: place((x) => x.per(of(x))));
    // Rebounds, steals and blocks: over the games tagged for them.
    StatBox tagged(String label, int Function(StatLine) of) => l.hasExtras
        ? StatBox(
            label: label,
            value: formatAvg(l.perTagged(of(l))),
            sub: place((x) => x.perTagged(of(x)), tagged: true),
          )
        : StatBox(label: label, value: '–', sub: 'not tagged yet');
    // Percentages mean nothing until misses are logged too: with only makes they'd all read 100%.
    final misses = l.fga > l.fgm || l.fta > l.ftm;
    final boxes = [
      total('PTS', (x) => x.pts, highlight: true),
      total('AST', (x) => x.ast),
      StatBox(
        label: 'Record',
        value: '${l.wins}-${l.losses}',
        sub: '${formatWinRate(l.winPct)} of ${l.gp} game${l.gp == 1 ? '' : 's'}',
      ),
      average('PPG', (x) => x.pts),
      average('APG', (x) => x.ast),
      average('Created', (x) => x.created),
      if (extras) ...[
        tagged('RPG', (x) => x.reb),
        tagged('SPG', (x) => x.stl),
        tagged('BPG', (x) => x.blk),
      ],
      StatBox(label: '2PM', value: '${l.inM}', sub: 'twos made'),
      StatBox(label: '3PM', value: '${l.outM}', sub: 'threes made'),
      StatBox(label: 'Game winners', value: '${l.winners}', sub: 'winning baskets'),
      if (misses) ...[
        StatBox(label: 'FG%', value: formatPct(l.fgPct), sub: '${l.fgm}/${l.fga}'),
        StatBox(label: '3P%', value: formatPct(l.outPct), sub: '${l.outM}/${l.outA}'),
        StatBox(label: 'FT%', value: formatPct(l.ftPct), sub: '${l.ftm}/${l.fta}'),
      ],
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, c) {
            const gap = 8.0;
            final w = (c.maxWidth - gap * 2) / 3;
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [for (final b in boxes) SizedBox(width: w, child: b)],
            );
          },
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
          child: Text(
            'Created: own points plus points scored off their passes, per game.'
            '${extras && l.hasExtras && l.gpTagged < l.gp ? ' Rebounds, steals and blocks: from the ${l.gpTagged} of ${l.gp} games tagged for them.' : ''}',
            style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant),
          ),
        ),
      ],
    );
  }

  Widget _badges(BuildContext context, StatLine l, String? streak, int Function(int Function(StatLine)) high) {
    final chips = <(String, String)>[
      if (streak != null && streak.startsWith('W') && streak != 'W1') ('🔥', '$streak streak'),
      if (streak != null && streak.startsWith('L') && streak != 'L1') ('🥶', '$streak skid'),
      if (high((x) => x.pts) > 0) ('🏀', 'High ${high((x) => x.pts)} pts'),
      if (high((x) => x.ast) > 0) ('🎯', 'High ${high((x) => x.ast)} ast'),
      if (high((x) => x.reb) > 0) ('🧲', 'High ${high((x) => x.reb)} reb'),
      if (l.airballs > 0) ('💨', '${l.airballs} airball${l.airballs == 1 ? '' : 's'}'),
    ];
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final (e, t) in chips) Chip(avatar: Text(e), label: Text(t), visualDensity: VisualDensity.compact),
      ],
    );
  }
}

class _Hero extends StatelessWidget {
  const _Hero({required this.player, required this.metric, required this.streak});
  final Player player;
  final bool metric;
  final String? streak;

  @override
  Widget build(BuildContext context) {
    final p = player;
    final facts = <String>[
      if (p.heightCm != null) formatHeight(p.heightCm, metric: metric),
      if (p.weightKg != null) formatWeight(p.weightKg, metric: metric),
      if (p.hand != null) p.hand == 'L' ? 'Lefty' : 'Righty',
    ];
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [p.color, Color.lerp(p.color, Colors.black, 0.6)!],
        ),
      ),
      child: Stack(
        children: [
          if (p.jerseyNumber != null)
            Positioned(
              right: 12,
              bottom: 8,
              child: Text('${p.jerseyNumber}', style: scoreStyle(150, color: Colors.white.withValues(alpha: 0.12))),
            ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 56, 20, 20),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  PlayerAvatar(player: p, size: 104, ring: Colors.white),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        Text(
                          p.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontFamily: displayFont,
                            fontWeight: FontWeight.w900,
                            fontSize: 32,
                            height: 1,
                            color: Colors.white,
                          ),
                        ),
                        if (p.nickname?.isNotEmpty == true)
                          Text(
                            '"${p.nickname}"',
                            style: const TextStyle(color: Colors.white70, fontWeight: FontWeight.w600, fontSize: 15),
                          ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          children: [
                            if (p.jerseyNumber != null) _heroChip('#${p.jerseyNumber}'),
                            for (final pos in (p.positions.toList()..sort((a, b) => a.index.compareTo(b.index))))
                              _heroChip(pos.label),
                            for (final f in facts) _heroChip(f),
                            if (p.archived) _heroChip('Archived'),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _heroChip(String t) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.25), borderRadius: BorderRadius.circular(8)),
    child: Text(
      t,
      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 12.5),
    ),
  );
}

class _PointsChart extends StatelessWidget {
  const _PointsChart({required this.log});

  /// Oldest first.
  final List<PlayerGameLine> log;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final series = chartSeriesColor(Theme.of(context).brightness);
    final maxPts = log.map((l) => l.line.pts).fold<int>(0, (a, b) => a > b ? a : b);
    final top = ((maxPts / 5).ceil() * 5).clamp(5, 200).toDouble();
    // Several games a night: each night gets one date, centered under its games.
    final nights = <(int, int)>[];
    for (var i = 0; i < log.length; i++) {
      if (i > 0 && DateUtils.isSameDay(log[i].date, log[i - 1].date)) {
        nights.last = (nights.last.$1, i);
      } else {
        nights.add((i, i));
      }
    }
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 20, 20, 12),
        child: SizedBox(
          height: 204,
          child: LayoutBuilder(
            builder: (context, box) {
              // Where the dates go (in games from the left), newest first so the latest always shows; a date that would
              // run into the next one is left out.
              final step = (box.maxWidth - 30) / (log.length - 1);
              final dates = <double, String>{};
              for (final (first, last) in nights.reversed) {
                final x = (first + last) / 2;
                if (dates.isEmpty || (dates.keys.last - x) * step >= 46) dates[x] = formatDayShort(log[first].date);
              }
              return LineChart(
                LineChartData(
                  minY: 0,
                  maxY: top,
                  minX: 0,
                  maxX: (log.length - 1).toDouble(),
                  gridData: FlGridData(
                    drawVerticalLine: false,
                    horizontalInterval: top <= 10 ? 2 : 5,
                    getDrawingHorizontalLine: (_) => FlLine(color: cs.outlineVariant, strokeWidth: 1),
                  ),
                  borderData: FlBorderData(show: false),
                  extraLinesData: ExtraLinesData(
                    verticalLines: [
                      for (final (first, _) in nights.skip(1))
                        VerticalLine(x: first - 0.5, color: cs.outline, strokeWidth: 1, dashArray: [4, 4]),
                    ],
                  ),
                  titlesData: FlTitlesData(
                    topTitles: const AxisTitles(),
                    rightTitles: const AxisTitles(),
                    bottomTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 24,
                        interval: 0.5,
                        getTitlesWidget: (v, meta) => dates[v] == null
                            ? const SizedBox.shrink()
                            : SideTitleWidget(
                                meta: meta,
                                fitInside: SideTitleFitInsideData.fromTitleMeta(meta, distanceFromEdge: 0),
                                child: Text(
                                  dates[v]!,
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: cs.onSurfaceVariant,
                                  ),
                                ),
                              ),
                      ),
                    ),
                    leftTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 30,
                        interval: top <= 10 ? 2 : 5,
                        getTitlesWidget: (v, meta) => SideTitleWidget(
                          meta: meta,
                          child: Text('${v.toInt()}', style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
                        ),
                      ),
                    ),
                  ),
                  lineTouchData: LineTouchData(
                    touchTooltipData: LineTouchTooltipData(
                      getTooltipColor: (_) => cs.inverseSurface,
                      getTooltipItems: (spots) => [
                        for (final s in spots)
                          LineTooltipItem(
                            '${log[s.x.toInt()].line.pts} pts\n'
                            '${formatDayShort(log[s.x.toInt()].date)} · ${log[s.x.toInt()].game.title}',
                            TextStyle(color: cs.onInverseSurface, fontWeight: FontWeight.w700, fontSize: 12),
                          ),
                      ],
                    ),
                  ),
                  lineBarsData: [
                    LineChartBarData(
                      spots: [for (var i = 0; i < log.length; i++) FlSpot(i.toDouble(), log[i].line.pts.toDouble())],
                      isCurved: true,
                      preventCurveOverShooting: true,
                      color: series,
                      barWidth: 2,
                      dotData: FlDotData(
                        getDotPainter: (s, _, _, _) => FlDotCirclePainter(
                          radius: 4,
                          color: series,
                          strokeWidth: 2,
                          strokeColor: cs.surfaceContainer,
                        ),
                      ),
                      belowBarData: BarAreaData(
                        show: true,
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [series.withValues(alpha: 0.22), series.withValues(alpha: 0)],
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

/// Where the player stands in the crew, from recorded games only.
class _PlayStyleCard extends StatelessWidget {
  const _PlayStyleCard({required this.styles, required this.style, required this.games});
  final CrewStyles styles;
  final PlayStyle? style;
  final int games;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final series = chartSeriesColor(Theme.of(context).brightness);
    final s = style;
    if (s == null) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            'Works itself out from the stats after ${styles.minGames} games ($games so far).',
            style: TextStyle(color: cs.onSurfaceVariant),
          ),
        ),
      );
    }
    final axes = [
      for (final a in styles.axes)
        if (s.levels.containsKey(a)) a,
    ];
    RadarDataSet bound(double v) => RadarDataSet(
      dataEntries: [for (final _ in axes) RadarEntry(value: v)],
      fillColor: Colors.transparent,
      borderColor: Colors.transparent,
      entryRadius: 0,
    );
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 16, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  flex: 5,
                  child: AspectRatio(
                    aspectRatio: 1,
                    child: RadarChart(
                      RadarChartData(
                        radarShape: RadarShape.polygon,
                        dataSets: [
                          RadarDataSet(
                            dataEntries: [for (final a in axes) RadarEntry(value: s.levels[a]!)],
                            fillColor: series.withValues(alpha: 0.25),
                            borderColor: series,
                            borderWidth: 2,
                            entryRadius: 4,
                          ),
                          // Invisible bounds so the scale is always 0..10.
                          bound(10),
                          bound(0),
                        ],
                        radarBackgroundColor: Colors.transparent,
                        radarBorderData: BorderSide(color: cs.outline, width: 1),
                        gridBorderData: BorderSide(color: cs.outlineVariant, width: 1),
                        tickBorderData: BorderSide(color: cs.outlineVariant, width: 1),
                        tickCount: 4,
                        ticksTextStyle: const TextStyle(color: Colors.transparent, fontSize: 1),
                        titleTextStyle: TextStyle(
                          color: cs.onSurfaceVariant,
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                        ),
                        titlePositionPercentageOffset: 0.12,
                        getTitle: (i, _) => RadarChartTitle(text: axes[i].short),
                        radarTouchData: RadarTouchData(enabled: false),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 5,
                  child: Column(
                    children: [
                      for (final a in axes)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  s.leads.contains(a) ? '${a.label} 👑' : a.label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Text(formatAvg(a.valueOf(s.line)), style: scoreStyle(18, weight: FontWeight.w800)),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              'Per game, from $games games. The outer edge is the best in the crew (👑). '
              'Solo baskets are the ones without an assist. '
              "${axes.contains(StyleAxis.defense) ? 'Hustle' : 'Defense, hustle'} and missed shots aren't recorded, "
              "so they don't show here.",
              style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }
}

class _ScoutingCard extends StatelessWidget {
  const _ScoutingCard({required this.player, required this.tags});
  final Player player;

  /// What the numbers say; the player's own strengths and weaknesses are typed in by the crew.
  final List<StyleTag> tags;

  @override
  Widget build(BuildContext context) {
    Widget group(String title, IconData icon, Color color, List<String> items) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, color: color, size: 18),
            const SizedBox(width: 6),
            Text(
              title,
              style: TextStyle(fontWeight: FontWeight.w800, color: color),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final s in items)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(s, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
              ),
          ],
        ),
      ],
    );
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (tags.isNotEmpty) ...[
              const Row(
                children: [
                  Icon(Icons.insights_rounded, color: AppColors.orange, size: 18),
                  SizedBox(width: 6),
                  Text(
                    'What the numbers say',
                    style: TextStyle(fontWeight: FontWeight.w800, color: AppColors.orange),
                  ),
                ],
              ),
              for (final t in tags)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(t.label, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                      Text(
                        t.why,
                        style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 13),
                      ),
                    ],
                  ),
                ),
              if (player.strengths.isNotEmpty || player.weaknesses.isNotEmpty) const SizedBox(height: 16),
            ],
            if (player.strengths.isNotEmpty)
              group('Strengths', Icons.trending_up_rounded, AppColors.win, player.strengths),
            if (player.strengths.isNotEmpty && player.weaknesses.isNotEmpty) const SizedBox(height: 16),
            if (player.weaknesses.isNotEmpty)
              group('Work on', Icons.construction_rounded, AppColors.foul, player.weaknesses),
          ],
        ),
      ),
    );
  }
}

class _GameLogRow extends StatelessWidget {
  const _GameLogRow({required this.line});
  final PlayerGameLine line;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final l = line.line;
    final team = line.game.teams[line.team];
    final (label, color) = switch (line.result) {
      GameResult.win => ('W', AppColors.win),
      GameResult.loss => ('L', AppColors.loss),
      _ => ('T', cs.onSurfaceVariant),
    };
    final mine = line.score[line.team], theirs = line.score[1 - line.team];
    return InkWell(
      onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => GameSummaryScreen(gameId: line.game.id))),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          children: [
            Container(
              width: 30,
              height: 30,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: color.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(8)),
              child: Text(
                label,
                style: TextStyle(color: color, fontWeight: FontWeight.w900),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${formatDayShort(line.date)} · ${line.game.title}',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  Row(
                    children: [
                      TeamSwatch(color: team.color, size: 10),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          '${team.name} $mine-$theirs',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12.5),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: '${l.pts}',
                    style: scoreStyle(20, color: AppColors.orange),
                  ),
                  TextSpan(
                    text: ' pts  ',
                    style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                  ),
                  TextSpan(
                    text: '${l.ast}',
                    style: scoreStyle(17, weight: FontWeight.w800),
                  ),
                  TextSpan(
                    text: l.hasExtras ? ' ast  ' : ' ast',
                    style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                  ),
                  if (l.hasExtras) ...[
                    TextSpan(
                      text: '${l.reb}',
                      style: scoreStyle(17, weight: FontWeight.w800),
                    ),
                    TextSpan(
                      text: ' reb',
                      style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
