import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/app_store.dart';
import '../models/game.dart';
import '../models/player.dart';
import '../theme/app_theme.dart';
import 'common.dart';

/// Change who played on each side of a game and which shirts they wore.
/// Every change is saved right away.
Future<void> showTeamsSheet(BuildContext context, String gameId) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  builder: (_) => _TeamsSheet(gameId: gameId),
);

class _TeamsSheet extends StatefulWidget {
  const _TeamsSheet({required this.gameId});
  final String gameId;

  @override
  State<_TeamsSheet> createState() => _TeamsSheetState();
}

class _TeamsSheetState extends State<_TeamsSheet> {
  bool _everyone = false;

  Future<void> _pickShirt(AppStore store, Game g, int i) async {
    final picked = await pickTeamColor(context, current: g.teams[i].color);
    if (picked == null) return;
    setShirt(g.teams[i], picked.$2.toARGB32());
    store.saveGame(g);
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<AppStore>();
    final g = store.game(widget.gameId);
    if (g == null) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;
    final ids = {
      ...?store.gameDay(g.gameDayId)?.attendeeIds,
      ...g.allPlayerIds,
      if (_everyone) ...store.players.map((p) => p.id),
    };
    final groups = store.byTeam(ids.map(store.player).whereType<Player>());
    final sameShirt = g.teams[0].colorValue == g.teams[1].colorValue;
    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.8,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: [
          const Text(
            'Teams & shirts',
            style: TextStyle(fontFamily: displayFont, fontWeight: FontWeight.w800, fontSize: 24),
          ),
          const SizedBox(height: 4),
          Text(
            'Stats already recorded stay with each player.'
            '${g.teams.any((t) => t.teamId != null) ? ' A side plays as the team most of its players are on.' : ''}',
            style: TextStyle(color: cs.onSurfaceVariant),
          ),
          for (var i = 0; i < 2; i++)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: TeamSwatch(color: g.teams[i].color, size: 26),
              title: Text(g.teams[i].name, style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text(
                'In ${shirtName(g.teams[i].colorValue).toLowerCase()} · ${g.teams[i].playerIds.length} players',
              ),
              trailing: TextButton(onPressed: () => _pickShirt(store, g, i), child: const Text('Change shirt')),
            ),
          if (sameShirt)
            const Padding(
              padding: EdgeInsets.only(bottom: 6),
              child: Text(
                'Both teams are in the same shirt.',
                style: TextStyle(color: AppColors.loss, fontWeight: FontWeight.w700),
              ),
            ),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              icon: const Icon(Icons.swap_horiz_rounded),
              label: const Text('Swap shirts'),
              onPressed: () {
                swapShirts(g.teams[0], g.teams[1]);
                store.saveGame(g);
              },
            ),
          ),
          const Divider(height: 28),
          // Name on its own line, the choice underneath: long team names next
          // to a name left the name no room at all.
          for (final (team, players) in groups) ...[
            if (store.teams.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: TeamGroupHeader(team: team, count: players.length),
                ),
              ),
            for (final p in players)
              Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        PlayerAvatar(player: p, size: 30),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            p.displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15.5),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    SegmentedButton<int>(
                      showSelectedIcon: false,
                      segments: [
                        const ButtonSegment(value: -1, label: Text('Bench')),
                        for (var t = 0; t < 2; t++)
                          ButtonSegment(
                            value: t,
                            icon: TeamSwatch(color: g.teams[t].color, size: 14),
                            label: Text(sideShortName(g.teams[t]), maxLines: 1, overflow: TextOverflow.ellipsis),
                          ),
                      ],
                      selected: {g.teamIndexOf(p.id) ?? -1},
                      onSelectionChanged: (s) {
                        for (final t in g.teams) {
                          t.playerIds.remove(p.id);
                        }
                        if (s.first >= 0) g.teams[s.first].playerIds.add(p.id);
                        store.nameByMostPlayers(g.teams);
                        store.saveGame(g);
                      },
                    ),
                  ],
                ),
              ),
          ],
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _everyone,
            onChanged: (v) => setState(() => _everyone = v),
            title: const Text('Show whole roster', style: TextStyle(fontWeight: FontWeight.w600)),
            subtitle: const Text('Include players not checked in that day'),
          ),
        ],
      ),
    );
  }
}
