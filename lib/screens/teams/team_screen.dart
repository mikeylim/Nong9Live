import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../data/app_store.dart';
import '../../logic/format.dart';
import '../../logic/stats.dart';
import '../../models/player.dart';
import '../../models/team.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common.dart';
import '../../widgets/game_widgets.dart';
import '../game/game_summary_screen.dart';
import '../players/player_detail_screen.dart';
import 'team_edit_screen.dart';

/// A set team: its record, its players' numbers in team games, its games.
class TeamScreen extends StatelessWidget {
  const TeamScreen({super.key, required this.teamId});
  final String teamId;

  @override
  Widget build(BuildContext context) {
    final store = context.watch<AppStore>();
    final t = store.team(teamId);
    if (t == null) return const Scaffold(body: SizedBox.shrink());
    final record = context.read<StatsEngine>().teamRecord(t);
    final cs = Theme.of(context).colorScheme;
    // Only the roster. Games with subs count for the team's record, and the subs' numbers are on their own pages.
    final players = t.playerIds.map(store.player).whereType<Player>().toList();
    final hadSubs = record.players.keys.any((id) => !t.playerIds.contains(id));
    final extras = store.settings.trackExtras;
    // Newest night first, each with its date.
    final nights = <String, List<BoxScore>>{};
    for (final box in record.games) {
      (nights[box.game.gameDayId] ??= []).add(box);
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(t.name),
        actions: [
          if (store.canEdit && !t.archived)
            IconButton(
              tooltip: 'Edit team',
              icon: const Icon(Icons.edit_rounded),
              onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => TeamEditScreen(existing: t))),
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 48),
        children: [
          Card(
            clipBehavior: Clip.antiAlias,
            child: Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [t.color, Color.lerp(t.color, Colors.black, 0.35)!],
                ),
              ),
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          t.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: displayFont,
                            fontWeight: FontWeight.w900,
                            fontSize: 30,
                            color: t.onColor,
                          ),
                        ),
                        Text(
                          [
                            '${t.playerIds.length} players',
                            if (record.gp > 0) '${record.pointsFor} for · ${record.pointsAgainst} against',
                            if (t.archived) 'past team',
                          ].join(' · '),
                          style: TextStyle(color: t.onColor.withValues(alpha: 0.8), fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                  ),
                  Column(
                    children: [
                      Text(record.label, style: scoreStyle(40, color: t.onColor)),
                      Text(
                        'W–L',
                        style: TextStyle(color: t.onColor.withValues(alpha: 0.7), fontWeight: FontWeight.w800),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SectionHeader('Players', padding: EdgeInsets.fromLTRB(4, 20, 0, 6)),
          if (players.isEmpty)
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text('No players yet.', style: TextStyle(color: cs.onSurfaceVariant)),
            )
          else
            Card(
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  for (final p in players)
                    Builder(
                      builder: (context) {
                        final line = record.players[p.id];
                        return ListTile(
                          onTap: () => Navigator.push(
                            context,
                            MaterialPageRoute(builder: (_) => PlayerDetailScreen(playerId: p.id)),
                          ),
                          leading: PlayerAvatar(player: p, size: 38),
                          title: Text(p.displayName, style: const TextStyle(fontWeight: FontWeight.w700)),
                          subtitle: Text(
                            line == null || line.gp == 0
                                ? 'No team games yet'
                                : '${line.gp} GP · ${formatAvg(line.per(line.pts))} PPG · '
                                      '${extras ? '${formatAvg(line.per(line.reb))} RPG · ' : ''}'
                                      '${formatAvg(line.per(line.ast))} APG',
                          ),
                        );
                      },
                    ),
                ],
              ),
            ),
          if (hadSubs)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
              child: Text(
                "Numbers from this team's games. Subs aren't listed; their points count on their own pages.",
                style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
              ),
            ),
          SectionHeader(
            'Games${record.gp == 0 ? '' : ' · ${record.gp}'}',
            padding: const EdgeInsets.fromLTRB(4, 20, 0, 6),
          ),
          if (record.games.isEmpty)
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text(
                'Pick ${t.name} when you set up a game and its results show up here.',
                style: TextStyle(color: cs.onSurfaceVariant),
              ),
            )
          else
            for (final night in nights.values) ...[
              _nightHeader(context, store, t, night),
              for (final box in night)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: GameScoreCard(
                    box: box,
                    store: store,
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => GameSummaryScreen(gameId: box.game.id)),
                    ),
                  ),
                ),
            ],
        ],
      ),
    );
  }

  /// "Tue, Dec 15 … 4–2": the date of [night]'s games and how the team did.
  Widget _nightHeader(BuildContext context, AppStore store, Team t, List<BoxScore> night) {
    final g = night.first.game;
    final results = [for (final b in night) b.resultFor(b.game.teams.indexWhere((s) => s.teamId == t.id))];
    final won = results.where((r) => r == GameResult.win).length;
    final lost = results.where((r) => r == GameResult.loss).length;
    final style = TextStyle(fontWeight: FontWeight.w800, color: Theme.of(context).colorScheme.onSurfaceVariant);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
      child: Row(
        children: [
          Expanded(child: Text(formatDayYear(store.gameDay(g.gameDayId)?.date ?? playedAt(g, null)), style: style)),
          Text('$won–$lost', style: style),
        ],
      ),
    );
  }
}
