import 'package:flutter/material.dart';

import '../../logic/format.dart';
import '../../logic/stats.dart';
import '../../models/player.dart';
import '../../models/team.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common.dart';
import '../game/game_summary_screen.dart';
import 'player_detail_screen.dart';

/// The latest games next to the player's usual numbers, whatever period the page shows.
class FormCard extends StatelessWidget {
  const FormCard({super.key, required this.log, required this.usual});

  /// Every game, newest first.
  final List<PlayerGameLine> log;
  final StatLine usual;

  static const games = 5;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final last = log.take(games).toList();
    final line = StatLine();
    for (final l in last) {
      line.merge(l.line);
    }
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          children: [
            Row(
              children: [
                // Oldest to newest, like the chart below.
                for (final l in last.reversed) Expanded(child: _game(context, l)),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(child: _average('PPG', line.per(line.pts), usual.per(usual.pts), cs)),
                Expanded(child: _average('APG', line.per(line.ast), usual.per(usual.ast), cs)),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _game(BuildContext context, PlayerGameLine l) {
    final cs = Theme.of(context).colorScheme;
    final (label, color) = switch (l.result) {
      GameResult.win => ('W', AppColors.win),
      GameResult.loss => ('L', AppColors.loss),
      _ => ('T', cs.onSurfaceVariant),
    };
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => GameSummaryScreen(gameId: l.game.id))),
      child: Column(
        children: [
          Container(
            width: 34,
            height: 34,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: color.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(9)),
            child: Text(label, style: TextStyle(color: color, fontWeight: FontWeight.w900)),
          ),
          const SizedBox(height: 4),
          Text(
            '${l.line.pts} pts',
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: cs.onSurfaceVariant),
          ),
        ],
      ),
    );
  }

  Widget _average(String label, double now, double before, ColorScheme cs) {
    final change = double.parse(formatAvg(now)) - double.parse(formatAvg(before));
    // A few tenths over five games is nothing.
    final (icon, color) = change >= 0.5
        ? (Icons.trending_up_rounded, AppColors.win)
        : change <= -0.5
        ? (Icons.trending_down_rounded, AppColors.loss)
        : (Icons.trending_flat_rounded, cs.onSurfaceVariant);
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(icon, color: color),
        const SizedBox(width: 8),
        Flexible(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${formatAvg(now)} $label', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
              Text('usually ${formatAvg(before)}', style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
            ],
          ),
        ),
      ],
    );
  }
}

/// Who this player sets up, and who sets them up.
class ConnectionsCard extends StatelessWidget {
  const ConnectionsCard({super.key, required this.to, required this.from});
  final List<(Player, int)> to;
  final List<(Player, int)> from;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        children: [
          if (to.isNotEmpty) ..._group(context, 'Sets up most', to),
          if (from.isNotEmpty) ..._group(context, 'Gets set up by', from),
        ],
      ),
    ),
  );

  List<Widget> _group(BuildContext context, String title, List<(Player, int)> rows) {
    final cs = Theme.of(context).colorScheme;
    return [
      Align(
        alignment: Alignment.centerLeft,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 2),
          child: Text(title, style: TextStyle(fontWeight: FontWeight.w700, color: cs.onSurfaceVariant)),
        ),
      ),
      for (final (p, n) in rows.take(3))
        ListTile(
          dense: true,
          leading: PlayerAvatar(player: p, size: 34),
          title: Text(p.displayName, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
          trailing: Text('$n ${n == 1 ? 'basket' : 'baskets'}', style: const TextStyle(fontWeight: FontWeight.w700)),
          onTap: () =>
              Navigator.push(context, MaterialPageRoute(builder: (_) => PlayerDetailScreen(playerId: p.id))),
        ),
    ];
  }
}

/// How the player does against each team.
class VersusCard extends StatelessWidget {
  const VersusCard({super.key, required this.rows});
  final List<(Team, StatLine)> rows;

  @override
  Widget build(BuildContext context) => Card(
    child: Column(
      children: [
        for (final (t, l) in rows)
          ListTile(
            leading: TeamSwatch(color: t.color, size: 22),
            title: Text(t.name, style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text('${formatAvg(l.per(l.pts))} PPG · ${formatAvg(l.per(l.ast))} APG'),
            trailing: Text('${l.wins}-${l.losses}', style: scoreStyle(20, weight: FontWeight.w800)),
          ),
      ],
    ),
  );
}
