import 'package:flutter/material.dart';

import '../logic/format.dart';
import '../theme/app_theme.dart';
import 'common.dart';

/// One team in a [StandingsTable].
class StandingsRow {
  const StandingsRow({
    required this.name,
    required this.color,
    required this.gp,
    required this.wins,
    required this.losses,
    required this.diff,
    this.winRate,
    this.onTap,
  });
  final String name;
  final Color color;
  final int gp, wins, losses, diff;

  /// Shown when the table has a WIN% column.
  final double? winRate;
  final VoidCallback? onTap;
}

/// Teams in the order given: games played, wins, losses, win rate (if asked for) and point difference.
class StandingsTable extends StatelessWidget {
  const StandingsTable({super.key, required this.rows, this.showWinRate = false});
  final List<StandingsRow> rows;
  final bool showWinRate;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    TextStyle head = TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: cs.onSurfaceVariant);
    Widget cell(String s, {TextStyle? style, double? width}) => SizedBox(
      width: width ?? (showWinRate ? 30 : 36),
      child: Text(s, textAlign: TextAlign.right, style: style),
    );
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
              child: Row(
                children: [
                  Expanded(child: Text('TEAM', style: head)),
                  cell('GP', style: head),
                  cell('W', style: head),
                  cell('L', style: head),
                  if (showWinRate) cell('WIN%', style: head, width: 46),
                  cell('+/-', style: head, width: 38),
                ],
              ),
            ),
            for (final (i, r) in rows.indexed)
              InkWell(
                onTap: r.onTap,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 22,
                        child: Text(
                          '${i + 1}',
                          style: TextStyle(fontWeight: FontWeight.w800, color: cs.onSurfaceVariant),
                        ),
                      ),
                      TeamSwatch(color: r.color, size: 14),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          r.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                      cell('${r.gp}'),
                      cell('${r.wins}', style: const TextStyle(fontWeight: FontWeight.w800)),
                      cell('${r.losses}'),
                      if (showWinRate)
                        cell(formatWinRate(r.winRate), width: 46, style: const TextStyle(fontWeight: FontWeight.w800)),
                      cell(
                        r.diff > 0 ? '+${r.diff}' : '${r.diff}',
                        width: 38,
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: r.diff > 0
                              ? AppColors.win
                              : r.diff < 0
                              ? AppColors.loss
                              : null,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
