import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../app.dart' show maybeSession;
import '../../data/app_store.dart';
import '../../logic/format.dart';
import '../../logic/stats.dart';
import '../../models/game.dart';
import '../../models/game_day.dart';
import '../../models/player.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common.dart';
import '../../widgets/game_widgets.dart';
import '../game/game_summary_screen.dart';
import '../game/live_game_screen.dart';
import '../review/draft_review_screen.dart';
import '../game/team_builder_screen.dart';
import '../players/player_detail_screen.dart';
import '../video/video_screen.dart';
import '../video/video_widgets.dart';
import 'checkin_screen.dart';
import 'game_day_form.dart';

/// Opens the team builder for the next game of [day].
void openNewGame(BuildContext context, GameDay day, {List<TeamSide>? teams}) {
  Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) => TeamBuilderScreen(dayId: day.id, initialTeams: teams),
    ),
  );
}

/// Scorekeepers open a live game in the scorer and an AI draft in its
/// review; everyone else gets the summary, which updates live.
void openGame(BuildContext context, Game g) {
  final canEdit = context.read<AppStore>().canEdit;
  Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) => g.isDraft && canEdit && g.aiDraft != null
          ? DraftReviewScreen(gameId: g.id)
          : g.isLive && canEdit
          ? LiveGameScreen(gameId: g.id)
          : GameSummaryScreen(gameId: g.id),
    ),
  );
}

class GameDayScreen extends StatelessWidget {
  const GameDayScreen({super.key, required this.dayId});
  final String dayId;

  @override
  Widget build(BuildContext context) {
    final store = context.watch<AppStore>();
    final stats = context.read<StatsEngine>();
    final day = store.gameDay(dayId);
    if (day == null) {
      return const Scaffold(body: EmptyState(emoji: '🤷', title: 'Run not found'));
    }
    final games = store.gamesFor(day.id);
    final attendees = day.attendeeIds.map(store.player).whereType<Player>().toList();
    final cs = Theme.of(context).colorScheme;
    final hasFinished = games.any((g) => g.isFinished);
    final checkins = maybeSession(context)?.checkins;

    return Scaffold(
      appBar: AppBar(
        title: Text(relativeDay(day.date)),
        actions: [
          IconButton(
            tooltip: 'Share',
            icon: const Icon(Icons.ios_share_rounded),
            onPressed: games.isEmpty ? null : () => _share(context, store, stats, day),
          ),
          if (store.canEdit)
            PopupMenuButton<String>(
              onSelected: (v) async {
                if (v == 'edit') {
                  Navigator.push(context, MaterialPageRoute(builder: (_) => GameDayFormScreen(existing: day)));
                } else if (v == 'notes') {
                  _editNotes(context, store, day);
                } else if (v == 'delete') {
                  final ok = await confirm(
                    context,
                    title: 'Delete this run?',
                    message: 'All ${games.length} games and their stats will be removed. This cannot be undone.',
                    confirmLabel: 'Delete',
                    destructive: true,
                  );
                  if (ok && context.mounted) {
                    Navigator.pop(context);
                    store.deleteGameDay(day.id);
                  }
                }
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'edit', child: Text('Edit date, place & players')),
                PopupMenuItem(value: 'notes', child: Text('Notes')),
                PopupMenuItem(value: 'delete', child: Text('Delete run')),
              ],
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 40),
        children: [
          Text(formatDayLong(day.date), style: Theme.of(context).textTheme.headlineMedium),
          if (day.location != null)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Row(
                children: [
                  Icon(Icons.place_rounded, size: 16, color: cs.onSurfaceVariant),
                  const SizedBox(width: 4),
                  Text(
                    day.location!,
                    style: TextStyle(color: cs.onSurfaceVariant, fontWeight: FontWeight.w600),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 12),
          InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: store.canEdit
                ? () => Navigator.push(context, MaterialPageRoute(builder: (_) => GameDayFormScreen(existing: day)))
                : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  Expanded(child: AvatarStack(players: attendees, size: 30, max: 9)),
                  Text('${attendees.length} players', style: const TextStyle(fontWeight: FontWeight.w700)),
                  const Icon(Icons.chevron_right_rounded),
                ],
              ),
            ),
          ),
          if (day.notes?.isNotEmpty == true) ...[
            const SizedBox(height: 10),
            Card(
              child: ListTile(
                leading: const Icon(Icons.sticky_note_2_outlined),
                title: Text(day.notes!),
                onTap: store.canEdit ? () => _editNotes(context, store, day) : null,
              ),
            ),
          ],
          if (store.canEdit && checkins != null) ...[
            const SizedBox(height: 10),
            CheckinTile(dayId: day.id, attendees: attendees.length, service: checkins),
          ],
          SectionHeader('Games', padding: const EdgeInsets.fromLTRB(4, 24, 0, 10)),
          for (final g in games) ...[
            GameScoreCard(box: stats.boxScore(g), store: store, onTap: () => openGame(context, g)),
            const SizedBox(height: 10),
          ],
          if (store.canEdit)
            FilledButton.icon(
              icon: const Icon(Icons.add_rounded),
              label: Text(games.isEmpty ? 'Start game 1' : 'New game'),
              onPressed: () => openNewGame(context, day),
            )
          else if (games.isEmpty)
            Text(
              'No games yet. They show up here as soon as the scorekeeper starts one.',
              style: TextStyle(color: cs.onSurfaceVariant),
            ),
          // Videos now belong to games; older runs may still have run-level ones.
          if (day.videos.isNotEmpty) ...[
            SectionHeader('Videos not linked to a game', padding: const EdgeInsets.fromLTRB(4, 28, 0, 6)),
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
              child: Text(
                store.canEdit
                    ? 'Videos now live inside each game. Use ⋮ → Move to a game, and its sync comes along.'
                    : 'Videos now live inside each game.',
                style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
              ),
            ),
            for (final v in day.videos)
              VideoCard(
                video: v,
                fallbackTitle: 'Run video',
                canEdit: store.canEdit,
                onWatch: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => VideoScreen(dayId: day.id, videoLinkId: v.id)),
                ),
                onRename: (t) {
                  v.title = t;
                  store.saveGameDay(day);
                },
                onRemove: () {
                  day.videos.removeWhere((x) => x.id == v.id);
                  store.saveGameDay(day);
                },
                extraActions: [
                  if (games.isNotEmpty) ('Move to a game', () => _moveVideoToGame(context, store, day, v)),
                ],
              ),
          ],
          if (hasFinished) ..._dayLeaders(context, store, stats, day),
        ],
      ),
    );
  }

  List<Widget> _dayLeaders(BuildContext context, AppStore store, StatsEngine stats, GameDay day) {
    final totals = stats.dayTotals(day.id);
    final mvp = store.player(stats.dayMvp(day.id));
    final rows = totals.entries.where((e) => store.player(e.key) != null).toList()
      ..sort((a, b) {
        final w = b.value.wins.compareTo(a.value.wins);
        return w != 0 ? w : b.value.pts.compareTo(a.value.pts);
      });
    final cs = Theme.of(context).colorScheme;
    void open(Player p) =>
        Navigator.push(context, MaterialPageRoute(builder: (_) => PlayerDetailScreen(playerId: p.id)));

    Widget leader(String label, String emoji, int Function(StatLine) get) {
      final best = totals.entries.where((e) => get(e.value) > 0).toList()
        ..sort((a, b) => get(b.value).compareTo(get(a.value)));
      final p = best.isEmpty ? null : store.player(best.first.key);
      return Expanded(
        child: Card(
          child: InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: p == null ? null : () => open(p),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                children: [
                  Text(
                    '$emoji $label',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: cs.onSurfaceVariant),
                  ),
                  const SizedBox(height: 8),
                  PlayerAvatar(player: p, size: 36),
                  const SizedBox(height: 4),
                  Text(
                    p?.displayName ?? '—',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  Text(best.isEmpty ? '' : '${get(best.first.value)}', style: scoreStyle(24, color: AppColors.orange)),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return [
      SectionHeader('Day leaders', padding: const EdgeInsets.fromLTRB(4, 28, 0, 10)),
      if (mvp != null)
        Card(
          clipBehavior: Clip.antiAlias,
          child: Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(colors: [AppColors.gold.withValues(alpha: 0.28), Colors.transparent]),
            ),
            child: ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              leading: PlayerAvatar(player: mvp, size: 48, ring: AppColors.gold),
              title: Text('Day MVP · ${mvp.displayName}', style: const TextStyle(fontWeight: FontWeight.w800)),
              subtitle: Builder(
                builder: (_) {
                  final l = totals[mvp.id]!;
                  return Text('${l.wins}-${l.losses} · ${l.pts} PTS · ${l.reb} REB · ${l.ast} AST');
                },
              ),
              trailing: const Text('👑', style: TextStyle(fontSize: 26)),
              onTap: () => open(mvp),
            ),
          ),
        ),
      const SizedBox(height: 10),
      Row(
        children: [
          leader('PTS', '🏀', (l) => l.pts),
          const SizedBox(width: 8),
          leader('REB', '🧲', (l) => l.reb),
          const SizedBox(width: 8),
          leader('AST', '🎯', (l) => l.ast),
        ],
      ),
      const SizedBox(height: 10),
      Card(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Row(
                children: [
                  Expanded(child: Text('PLAYER', style: _head(cs))),
                  SizedBox(
                    width: 48,
                    child: Text('W-L', style: _head(cs), textAlign: TextAlign.center),
                  ),
                  SizedBox(
                    width: 40,
                    child: Text('PTS', style: _head(cs), textAlign: TextAlign.center),
                  ),
                  SizedBox(
                    width: 40,
                    child: Text('REB', style: _head(cs), textAlign: TextAlign.center),
                  ),
                  SizedBox(
                    width: 40,
                    child: Text('AST', style: _head(cs), textAlign: TextAlign.center),
                  ),
                ],
              ),
            ),
            for (final e in rows)
              InkWell(
                onTap: () => open(store.player(e.key)!),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
                  child: Row(
                    children: [
                      PlayerAvatar(player: store.player(e.key), size: 28),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          store.player(e.key)!.displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                      SizedBox(
                        width: 48,
                        child: Text(
                          '${e.value.wins}-${e.value.losses}',
                          textAlign: TextAlign.center,
                          style: scoreStyle(17, weight: FontWeight.w800),
                        ),
                      ),
                      for (final v in [e.value.pts, e.value.reb, e.value.ast])
                        SizedBox(
                          width: 40,
                          child: Text(
                            '$v',
                            textAlign: TextAlign.center,
                            style: scoreStyle(17, weight: FontWeight.w600),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    ];
  }

  TextStyle _head(ColorScheme cs) =>
      TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, letterSpacing: 0.6, color: cs.onSurfaceVariant);

  Future<void> _editNotes(BuildContext context, AppStore store, GameDay day) async {
    final c = TextEditingController(text: day.notes ?? '');
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Notes'),
        content: TextField(
          controller: c,
          maxLines: 5,
          minLines: 3,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Trash talk, injuries, who brought snacks...'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: const Text('Save')),
        ],
      ),
    );
    if (result == null) return;
    day.notes = result.trim().isEmpty ? null : result.trim();
    store.saveGameDay(day);
  }

  void _share(BuildContext context, AppStore store, StatsEngine stats, GameDay day) {
    final b = StringBuffer('🏀 ${store.settings.crewName} · ${formatDay(day.date)}');
    if (day.location != null) b.write(' @ ${day.location}');
    b.writeln();
    for (final g in store.gamesFor(day.id)) {
      final box = stats.boxScore(g);
      final w = box.winner;
      b.writeln(
        '${g.title}: ${g.teams[0].name} ${box.scores[0]} – ${box.scores[1]} ${g.teams[1].name}'
        '${w == null ? '' : '  (${g.teams[w].name} win)'}${g.isLive && !g.isFixing ? ' [live]' : ''}',
      );
    }
    final mvp = store.player(stats.dayMvp(day.id));
    if (mvp != null) {
      final l = stats.dayTotals(day.id)[mvp.id]!;
      b.writeln('👑 Day MVP: ${mvp.displayName} (${l.pts} pts, ${l.reb} reb, ${l.ast} ast, ${l.wins}-${l.losses})');
    }
    for (final g in store.gamesFor(day.id)) {
      for (final v in g.videos) {
        b.writeln('🎥 ${g.title}${v.title == null ? '' : ' (${v.title})'}: ${v.url}');
      }
    }
    for (final v in day.videos) {
      b.writeln('🎥 ${v.title ?? 'Video'}: ${v.url}');
    }
    SharePlus.instance.share(ShareParams(text: b.toString().trim()));
  }
}

/// Moves an older run-level video into one of the run's games (keeping its
/// sync: it's based on clock time, so it still lines up).
Future<void> _moveVideoToGame(BuildContext context, AppStore store, GameDay day, VideoLink v) async {
  final games = store.gamesFor(day.id);
  final target = await showModalBottomSheet<Game>(
    context: context,
    builder: (ctx) => SafeArea(
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        children: [
          Text('Which game is this video?', style: Theme.of(ctx).textTheme.titleLarge),
          const SizedBox(height: 8),
          for (final g in games)
            ListTile(
              leading: const Icon(Icons.sports_basketball_rounded),
              title: Text(g.title, style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text('${g.teams[0].name} vs ${g.teams[1].name}'),
              onTap: () => Navigator.pop(ctx, g),
            ),
        ],
      ),
    ),
  );
  if (target == null) return;
  store.batch(() {
    day.videos.removeWhere((x) => x.id == v.id);
    target.videos.add(v);
    store.saveGame(target);
    store.saveGameDay(day);
  });
  if (context.mounted) toast(context, 'Moved to ${target.title}');
}
