import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../data/app_store.dart';
import '../../logic/format.dart';
import '../../logic/stats.dart';
import '../../models/game.dart';
import '../../models/player.dart';
import '../../models/team.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common.dart';
import '../../widgets/standings_table.dart';
import 'team_edit_screen.dart';
import 'team_screen.dart';

void openTeam(BuildContext context, Team t) =>
    Navigator.push(context, MaterialPageRoute(builder: (_) => TeamScreen(teamId: t.id)));

void newTeam(BuildContext context) =>
    Navigator.push(context, MaterialPageRoute(builder: (_) => const TeamEditScreen()));

/// The crew's set teams: standings, rosters, who has no team, past teams.
class TeamsView extends StatelessWidget {
  const TeamsView({super.key});

  @override
  Widget build(BuildContext context) {
    final store = context.watch<AppStore>();
    final stats = context.read<StatsEngine>();
    final cs = Theme.of(context).colorScheme;
    final teams = store.teams;
    final past = store.pastTeams;
    if (teams.isEmpty && past.isEmpty) {
      return EmptyState(
        emoji: '👕',
        title: 'Set up your teams',
        message:
            'Playing with the same teams for a while? Make them here: a name, a jersey color and players. '
            'Then pick them with one tap when you set up a game, and each team gets a record.',
        action: store.canEdit
            ? FilledButton.icon(
                icon: const Icon(Icons.group_add_rounded),
                label: const Text('Make a team'),
                onPressed: () => newTeam(context),
              )
            : null,
      );
    }
    final standings = stats.standings();
    final free = store.players.where((p) => store.teamOf(p.id) == null).toList();

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 100),
      children: [
        if (standings.any((r) => r.gp > 0)) ...[
          const SectionHeader('Standings', padding: EdgeInsets.fromLTRB(4, 8, 0, 6)),
          StandingsTable(
            showWinRate: true,
            rows: [
              for (final r in standings)
                StandingsRow(
                  name: teamShortName(r.team.name), // the column says TEAM already
                  color: r.team.color,
                  gp: r.gp,
                  wins: r.wins,
                  losses: r.losses,
                  diff: r.diff,
                  winRate: r.winRate,
                  onTap: () => openTeam(context, r.team),
                ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
            child: Text(
              'Counts every finished game. GP = games played, +/- = points for minus against. '
              'Ranked by win rate, since teams can play different numbers of games.',
              style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
            ),
          ),
        ],
        if (teams.isNotEmpty) SectionHeader('Teams · ${teams.length}', padding: const EdgeInsets.fromLTRB(4, 16, 0, 6)),
        for (final r in standings) _TeamCard(record: r),
        if (teams.isNotEmpty && free.isNotEmpty) ...[
          SectionHeader('No team · ${free.length}', padding: const EdgeInsets.fromLTRB(4, 16, 0, 6)),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final p in free)
                    ActionChip(
                      avatar: PlayerAvatar(player: p, size: 24),
                      label: Text(p.displayName),
                      onPressed: store.canEdit ? () => _assign(context, store, p) : null,
                    ),
                ],
              ),
            ),
          ),
          if (store.canEdit)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 0),
              child: Text('Tap a player to put them on a team.', style: TextStyle(color: cs.onSurfaceVariant)),
            ),
        ],
        if (store.canEdit && teams.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 20),
            child: OutlinedButton.icon(
              icon: const Icon(Icons.autorenew_rounded),
              label: const Text('New season: retire these teams'),
              onPressed: () => _newSeason(context, store),
            ),
          ),
        if (past.isNotEmpty)
          Card(
            margin: const EdgeInsets.only(top: 16),
            clipBehavior: Clip.antiAlias,
            child: ExpansionTile(
              leading: const Icon(Icons.history_rounded),
              title: Text('Past teams · ${past.length}', style: const TextStyle(fontWeight: FontWeight.w700)),
              children: [
                for (final t in past)
                  ListTile(
                    leading: TeamSwatch(color: t.color, size: 22),
                    title: Text(t.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Text('Since ${formatMonthYear(t.createdAt)}'),
                    trailing: Text(stats.teamRecord(t).label, style: scoreStyle(20, weight: FontWeight.w800)),
                    onTap: () => openTeam(context, t),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  Future<void> _assign(BuildContext context, AppStore store, Player p) async {
    final t = await showModalBottomSheet<Team>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              title: Text(
                'Put ${p.displayName} on…',
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18),
              ),
            ),
            for (final t in store.teams)
              ListTile(
                leading: TeamSwatch(color: t.color, size: 22),
                title: Text(t.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text('${t.playerIds.length} players'),
                onTap: () => Navigator.pop(ctx, t),
              ),
          ],
        ),
      ),
    );
    if (t == null) return;
    t.playerIds.add(p.id);
    store.saveTeam(t);
  }

  Future<void> _newSeason(BuildContext context, AppStore store) async {
    final ok = await confirm(
      context,
      title: 'Start a new season?',
      message:
          'The current teams move to Past teams with their records, and everyone is free to be picked again. '
          'Then make the new teams.',
      confirmLabel: 'Retire teams',
    );
    if (ok) store.retireTeams();
  }
}

String formatMonthYear(DateTime d) {
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return '${months[d.month - 1]} ${d.year}';
}

class _TeamCard extends StatelessWidget {
  const _TeamCard({required this.record});
  final TeamRecord record;

  @override
  Widget build(BuildContext context) {
    final store = context.read<AppStore>();
    final cs = Theme.of(context).colorScheme;
    final team = record.team;
    final players = team.playerIds.map(store.player).whereType<Player>().toList();
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => openTeam(context, team),
        child: Container(
          decoration: BoxDecoration(
            border: Border(left: BorderSide(width: 8, color: visibleTeamColorIn(context, team.color))),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    TeamSwatch(color: team.color, size: 16),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        team.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                    if (record.gp > 0) ...[
                      const SizedBox(width: 8),
                      Text(record.label, style: scoreStyle(22, weight: FontWeight.w800)),
                    ],
                    if (record.winRate case final rate?) ...[
                      const SizedBox(width: 6),
                      Text(
                        '(${formatWinRate(rate)})',
                        style: scoreStyle(18, color: cs.onSurfaceVariant, weight: FontWeight.w700),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 8),
                if (players.isEmpty)
                  Text('No players yet', style: TextStyle(color: cs.onSurfaceVariant))
                else
                  Wrap(
                    spacing: 10,
                    runSpacing: 6,
                    children: [
                      for (final p in players)
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            PlayerAvatar(player: p, size: 22),
                            const SizedBox(width: 4),
                            Text(p.displayName, style: const TextStyle(fontWeight: FontWeight.w600)),
                          ],
                        ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
