import 'dart:math';

import 'package:confetti/confetti.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../data/app_store.dart';
import '../../logic/format.dart';
import '../../logic/play_text.dart';
import '../../logic/stats.dart';
import '../../logic/tag_log.dart';
import '../../logic/youtube.dart';
import '../../models/game.dart';
import '../../models/game_event.dart';
import '../../models/player.dart';
import '../../models/video_link.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common.dart';
import '../../widgets/game_widgets.dart';
import '../players/player_detail_screen.dart';
import '../../cloud/ai_jobs.dart';
import '../review/ai_stats_card.dart';
import '../review/draft_review_screen.dart';
import '../review/edit_teams.dart';
import '../video/video_screen.dart';
import '../video/video_widgets.dart';
import 'baskets_screen.dart';
import 'live_game_screen.dart';
import 'tag_screen.dart';
import 'team_builder_screen.dart';

class GameSummaryScreen extends StatefulWidget {
  const GameSummaryScreen({super.key, required this.gameId, this.celebrate = false});
  final String gameId;
  final bool celebrate;

  @override
  State<GameSummaryScreen> createState() => _GameSummaryScreenState();
}

class _GameSummaryScreenState extends State<GameSummaryScreen> {
  final _confetti = ConfettiController(duration: const Duration(seconds: 2));
  bool _allPlays = false;

  @override
  void initState() {
    super.initState();
    if (widget.celebrate) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _confetti.play());
    }
  }

  @override
  void dispose() {
    _confetti.dispose();
    super.dispose();
  }

  void _openPlayer(Player p) =>
      Navigator.push(context, MaterialPageRoute(builder: (_) => PlayerDetailScreen(playerId: p.id)));

  void _share(AppStore store, BoxScore box) {
    final g = box.game;
    final day = store.gameDay(g.gameDayId);
    final b = StringBuffer('🏀 ${store.settings.crewName} · ${g.title}');
    if (day != null) b.write(' · ${formatDay(day.date)}');
    b.writeln();
    for (var t = 0; t < 2; t++) {
      b.writeln('${box.winner == t ? '🏆 ' : ''}${g.teams[t].name}: ${box.scores[t]}');
    }
    final mvp = store.player(box.mvpId);
    final extras = box.extras;
    if (mvp != null) {
      final l = box.lineFor(mvp.id)!;
      b.writeln('⭐ MVP ${mvp.displayName}: ${l.pts} pts, ${l.ast} ast${extras ? ', ${l.reb} reb' : ''}');
    }
    for (var t = 0; t < 2; t++) {
      final lines = box.players[t].entries.toList()..sort((a, c) => c.value.pts.compareTo(a.value.pts));
      b.writeln('\n${g.teams[t].name}');
      for (final e in lines) {
        final p = store.player(e.key);
        b.writeln('  ${p?.displayName ?? '?'} ${e.value.pts}p ${e.value.ast}a${extras ? ' ${e.value.reb}r' : ''}');
      }
    }
    if (g.videos.isNotEmpty) b.writeln();
    for (final v in g.videos) {
      b.writeln('🎥 ${v.title ?? 'Video'}: ${v.url}');
    }
    SharePlus.instance.share(ShareParams(text: b.toString().trim()));
  }

  void _nextGame(BoxScore box) {
    final g = box.game;
    final store = context.read<AppStore>();
    // Set teams rotate: winner stays in its shirt, the team that's waited
    // longest comes on in the loser's.
    // The game after this one, unless it's in the app already.
    final next = store.gameNumbered(g.gameDayId, g.number + 1) == null ? g.number + 1 : null;
    final up = g.teams.any((s) => s.teamId != null)
        ? context.read<StatsEngine>().nextSides(g.gameDayId, number: next)
        : null;
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) {
        void go(List<TeamSide>? teams, {bool lock = false}) {
          Navigator.pop(ctx);
          Navigator.pushReplacement(
            context,
            MaterialPageRoute(
              builder: (_) =>
                  TeamBuilderScreen(dayId: g.gameDayId, initialTeams: teams, lockFirstTeam: lock, number: next),
            ),
          );
        }

        final w = box.winner;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Next game', style: Theme.of(ctx).textTheme.headlineSmall),
                const SizedBox(height: 12),
                if (up != null)
                  _OptionTile(
                    emoji: '👥',
                    title: 'Next up: ${up[0].name} vs ${up[1].name}',
                    subtitle:
                        '${shirtName(up[0].colorValue)} vs ${shirtName(up[1].colorValue)} shirts · '
                        '${store.teams.length > 2 ? 'winner stays, the waiting team comes on' : 'your two teams again'}',
                    onTap: () => go(up),
                  ),
                if (w != null)
                  _OptionTile(
                    emoji: '👑',
                    title: 'Winner stays',
                    subtitle: '${g.teams[w].name} stays on, challengers come off the bench',
                    onTap: () => go([
                      g.teams[w].copy(),
                      TeamSide(name: g.teams[1 - w].name, colorValue: g.teams[1 - w].colorValue),
                    ], lock: true),
                  ),
                _OptionTile(
                  emoji: '🔁',
                  title: 'Run it back',
                  subtitle: 'Same teams, rematch',
                  onTap: () => go(g.teams.map((t) => t.copy()).toList()),
                ),
                _OptionTile(
                  emoji: '🎲',
                  title: 'New teams',
                  subtitle: 'Pick or shuffle fresh teams',
                  onTap: () => go(null),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// An AI draft: waiting for review, or how the AI did once reviewed.
  Widget _aiDraftCard(AppStore store, Game g) {
    final d = g.aiDraft!;
    final cs = Theme.of(context).colorScheme;
    if (d.reviewedAt != null) {
      final s = d.score;
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(
          '🤖 Made from the video by AI, checked by a scorekeeper: ${s.right} right'
          '${s.fixed > 0 ? ', ${s.fixed} fixed' : ''}${s.wrong > 0 ? ', ${s.wrong} removed' : ''}'
          '${s.missed > 0 ? ', ${s.missed} added' : ''}.',
          style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12.5),
        ),
      );
    }
    final left = d.pending + d.openGaps;
    return Card(
      color: AppColors.orange.withValues(alpha: 0.14),
      margin: const EdgeInsets.only(bottom: 10),
      child: ListTile(
        leading: const Text('🤖', style: TextStyle(fontSize: 26)),
        title: Text(
          store.canEdit ? 'AI draft: $left to check' : 'AI draft',
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
        subtitle: Text(
          store.canEdit
              ? 'Only checked baskets count. It joins the stats when you finish.'
              : 'Made from the video by AI. It counts once a scorekeeper checks it.',
        ),
        trailing: store.canEdit
            ? FilledButton(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => DraftReviewScreen(gameId: g.id)),
                ),
                child: const Text('Review'),
              )
            : null,
      ),
    );
  }

  void _openBaskets(Game g) =>
      Navigator.push(context, MaterialPageRoute(builder: (_) => BasketsScreen(gameId: g.id)));

  /// A played game being typed in by hand.
  Widget _typeInCard(AppStore store, Game g, int baskets) => Card(
    color: AppColors.orange.withValues(alpha: 0.14),
    margin: const EdgeInsets.only(bottom: 10),
    child: ListTile(
      leading: const Text('✍️', style: TextStyle(fontSize: 26)),
      title: Text(
        baskets == 0 ? 'No baskets yet' : '$baskets basket${baskets == 1 ? '' : 's'} so far',
        style: const TextStyle(fontWeight: FontWeight.w800),
      ),
      subtitle: Text(
        store.canEdit
            ? 'It joins the stats when you finish it.'
            : 'A scorekeeper is adding this game. It counts once they finish.',
      ),
      trailing: store.canEdit
          ? FilledButton(onPressed: () => _openBaskets(g), child: Text(baskets == 0 ? 'Type it in' : 'Continue'))
          : null,
    ),
  );

  void _watch(Game g, VideoLink v, {bool runLevel = false}) => Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => VideoScreen(
            dayId: g.gameDayId,
            videoLinkId: v.id,
            gameId: runLevel ? null : g.id,
            startAt: g.startedAt,
            focusGameId: g.id,
          ),
        ),
      );

  Future<void> _addVideo(AppStore store, Game g) async {
    final v = await promptVideoLink(
      context,
      titleHint: g.videos.isEmpty ? 'Title (optional)' : 'Title (optional), e.g. "Part ${g.videos.length + 1}"',
    );
    if (v == null) return;
    g.videos.add(v);
    store.saveGame(g);
  }

  /// This game's YouTube video(s): watch, and for scorekeepers add / rename /
  /// remove. Falls back to an older run-level video that covers the game.
  List<Widget> _videoSection(AppStore store, Game g, VideoLink? runVideo) {
    if (g.videos.isEmpty && runVideo == null && !store.canEdit) return const [];
    return [
      SectionHeader(
        'Video',
        padding: const EdgeInsets.fromLTRB(4, 20, 0, 8),
        trailing: store.canEdit && g.videos.isNotEmpty
            ? TextButton.icon(
                icon: const Icon(Icons.add_rounded),
                label: const Text('Add part'),
                onPressed: () => _addVideo(store, g),
              )
            : null,
      ),
      for (final v in g.videos)
        VideoCard(
          video: v,
          fallbackTitle: g.videos.length > 1 ? 'Part ${g.videos.indexOf(v) + 1}' : g.title,
          canEdit: store.canEdit,
          onWatch: () => _watch(g, v),
          onRename: (t) {
            v.title = t;
            store.saveGame(g);
          },
          onRemove: () {
            g.videos.removeWhere((x) => x.id == v.id);
            store.saveGame(g);
          },
        ),
      if (g.videos.isEmpty && runVideo != null)
        FilledButton.tonalIcon(
          icon: const Icon(Icons.smart_display_rounded, color: Color(0xFFFF0033)),
          label: Text(
            runVideo.isSynced && g.startedAt != null && runVideo.secondsAt(g.startedAt!) != null
                ? 'Watch this game (${formatVideoTime(runVideo.secondsAt(g.startedAt!)!)})'
                : "Watch the run's video",
          ),
          onPressed: () => _watch(g, runVideo, runLevel: true),
        )
      else if (g.videos.isEmpty)
        AddVideoPlaceholder(
          title: "Add this game's video",
          subtitle: 'Paste the YouTube link once it is uploaded. Sync it and every play becomes tap-to-watch.',
          onTap: () => _addVideo(store, g),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<AppStore>();
    final g = store.game(widget.gameId);
    if (g == null) return const Scaffold(body: SizedBox.shrink());
    final stats = context.read<StatsEngine>();
    final box = stats.boxScore(g);
    final day = store.gameDay(g.gameDayId);
    final mvp = store.player(box.mvpId);
    final events = store.eventsFor(g.id);
    // Older runs kept videos on the run instead of the game.
    final runVideo = g.videos.isNotEmpty || day == null || day.videos.isEmpty
        ? null
        : (g.startedAt == null ? null : day.videoFor(g.startedAt!)) ?? day.videos.first;

    return Stack(
      children: [
        Scaffold(
          appBar: AppBar(
            title: Text(g.title),
            actions: [
              IconButton(
                tooltip: 'Share',
                icon: const Icon(Icons.ios_share_rounded),
                onPressed: () => _share(store, box),
              ),
              if (store.canEdit)
                PopupMenuButton<String>(
                  onSelected: (v) async {
                    if (v == 'reopen') {
                      store.reopenGame(g);
                      Navigator.pushReplacement(
                        context,
                        MaterialPageRoute(builder: (_) => LiveGameScreen(gameId: g.id)),
                      );
                    } else if (v == 'mvp') {
                      _pickMvp(store, g);
                    } else if (v == 'teams') {
                      await editTeamsAndShirts(context, store, g);
                    } else if (v == 'baskets') {
                      _openBaskets(g);
                    } else if (v == 'tag') {
                      await Navigator.push(context, MaterialPageRoute(builder: (_) => TagScreen(gameId: g.id)));
                    } else if (v == 'number') {
                      await changeGameNumber(context, store, g);
                    } else if (v == 'delete') {
                      final ok = await confirm(
                        context,
                        title: 'Delete this game?',
                        message: 'The score and every stat recorded in it will be removed.',
                        confirmLabel: 'Delete',
                        destructive: true,
                      );
                      if (ok && context.mounted) {
                        Navigator.pop(context);
                        store.deleteGame(g.id);
                      }
                    }
                  },
                  itemBuilder: (_) => [
                    if (!g.isDraft)
                    PopupMenuItem(
                      value: 'reopen',
                      child: Text(
                        g.isFixing
                            ? 'Back to fixing stats'
                            : g.isLive
                                ? 'Back to scoring'
                                : 'Reopen & fix stats',
                      ),
                    ),
                    if (g.isFinished) const PopupMenuItem(value: 'baskets', child: Text('Edit baskets & times')),
                    if (TagLog.canTag(g))
                      const PopupMenuItem(value: 'tag', child: Text('Tag rebounds, steals & blocks')),
                    const PopupMenuItem(value: 'mvp', child: Text('Choose MVP')),
                    if (!g.isLive) const PopupMenuItem(value: 'teams', child: Text('Edit teams & shirts')),
                    const PopupMenuItem(value: 'number', child: Text('Change game number')),
                    const PopupMenuItem(value: 'delete', child: Text('Delete game')),
                  ],
                ),
            ],
          ),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 120),
            children: [
              if (aiJobsOf(context) case final jobs? when AiStatsCard.fits(g, store))
                AiStatsCard(game: g, jobs: jobs, store: store, onTypeIn: () => _openBaskets(g))
              else if (g.isDraft && g.aiDraft == null)
                _typeInCard(store, g, events.where((e) => e.type.isMade).length),
              if (g.aiDraft != null) _aiDraftCard(store, g),
              _FinalBoard(box: box, dayLabel: day == null ? null : formatDay(day.date)),
              if (mvp != null) ...[
                const SizedBox(height: 12),
                _MvpCard(player: mvp, line: box.lineFor(mvp.id)!, onTap: () => _openPlayer(mvp)),
              ],
              ..._videoSection(store, g, runVideo),
              const SectionHeader('Box score', padding: EdgeInsets.fromLTRB(4, 24, 0, 10)),
              for (var t = 0; t < 2; t++) ...[
                BoxScoreTable(box: box, team: t, store: store, onPlayerTap: _openPlayer),
                const SizedBox(height: 12),
              ],
              if (store.settings.trackExtras && g.isFinished && !box.extras)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Text(
                    "Rebounds, steals and blocks haven't been added for this game yet.",
                    style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 12.5),
                  ),
                ),
              SectionHeader(
                'Play-by-play',
                padding: const EdgeInsets.fromLTRB(4, 16, 0, 6),
                trailing: TextButton(
                  onPressed: () => setState(() => _allPlays = !_allPlays),
                  child: Text(_allPlays ? 'Scoring only' : 'All plays'),
                ),
              ),
              _PlayList(game: g, events: events, all: _allPlays, extras: box.extras),
            ],
          ),
          bottomNavigationBar: g.isFinished && store.canEdit
              ? SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                    child: FilledButton.icon(
                      icon: const Icon(Icons.sports_basketball_rounded),
                      label: const Text('Next game'),
                      onPressed: () => _nextGame(box),
                    ),
                  ),
                )
              : null,
        ),
        Align(
          alignment: Alignment.topCenter,
          child: ConfettiWidget(
            confettiController: _confetti,
            blastDirectionality: BlastDirectionality.explosive,
            blastDirection: pi / 2,
            numberOfParticles: 30,
            emissionFrequency: 0.06,
            gravity: 0.25,
            colors: [
              AppColors.orange,
              AppColors.gold,
              Colors.white,
              if (box.winner != null) g.teams[box.winner!].color,
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _pickMvp(AppStore store, Game g) async {
    final ids = g.allPlayerIds.toList();
    final picked = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(
              title: Text('Choose MVP', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
            ),
            ListTile(
              leading: const Icon(Icons.auto_awesome_rounded),
              title: const Text('Automatic (best game score on the winning team)'),
              onTap: () => Navigator.pop(ctx, ''),
            ),
            for (final id in ids)
              if (store.player(id) != null)
                ListTile(
                  leading: PlayerAvatar(player: store.player(id), size: 34),
                  title: Text(store.player(id)!.displayName),
                  onTap: () => Navigator.pop(ctx, id),
                ),
          ],
        ),
      ),
    );
    if (picked == null) return;
    g.mvpOverrideId = picked.isEmpty ? null : picked;
    store.saveGame(g);
  }
}

class _OptionTile extends StatelessWidget {
  const _OptionTile({required this.emoji, required this.title, required this.subtitle, required this.onTap});
  final String emoji;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Card(
        child: ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          leading: Text(emoji, style: const TextStyle(fontSize: 28)),
          title: Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
          subtitle: Text(subtitle),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: onTap,
        ),
      ),
    );
  }
}

class _FinalBoard extends StatelessWidget {
  const _FinalBoard({required this.box, this.dayLabel});
  final BoxScore box;
  final String? dayLabel;

  @override
  Widget build(BuildContext context) {
    final g = box.game;
    Widget side(int t) {
      final team = g.teams[t];
      final won = box.winner == t;
      return Expanded(
        child: Column(
          children: [
            SizedBox(height: 26, child: won ? const Text('👑', style: TextStyle(fontSize: 22)) : null),
            Container(
              height: 6,
              margin: const EdgeInsets.symmetric(horizontal: 24),
              decoration: BoxDecoration(
                color: visibleTeamColor(team.color, onDark: true),
                borderRadius: BorderRadius.circular(3),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              team.name.toUpperCase(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontFamily: displayFont,
                fontWeight: FontWeight.w800,
                fontSize: 18,
                letterSpacing: 1.2,
                color: Colors.white70,
              ),
            ),
            Text(
              '${box.scores[t]}',
              style: scoreStyle(72, color: box.winner == null || won ? Colors.white : Colors.white38),
            ),
          ],
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF262B3D), Color(0xFF161925)],
        ),
      ),
      child: Column(
        children: [
          Row(
            children: [
              side(0),
              Column(
                children: [
                  const SizedBox(height: 40),
                  if (g.isLive && !g.isFixing)
                    const LivePill()
                  else if (g.isDraft)
                    Pill(g.draftLabel, color: AppColors.orange)
                  else
                    const Pill('FINAL', color: Colors.white70),
                ],
              ),
              side(1),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            [
              ?dayLabel,
              if (g.duration != null) formatDuration(g.duration!),
              g.rules.summary,
            ].join(' · '),
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white54, fontSize: 12.5, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }
}

class _MvpCard extends StatelessWidget {
  const _MvpCard({required this.player, required this.line, required this.onTap});
  final Player player;
  final StatLine line;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [AppColors.gold.withValues(alpha: 0.3), AppColors.gold.withValues(alpha: 0.02)],
            ),
          ),
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              PlayerAvatar(player: player, size: 56, ring: AppColors.gold),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'GAME MVP',
                      style: TextStyle(
                        fontWeight: FontWeight.w900,
                        fontSize: 12,
                        letterSpacing: 1.2,
                        color: AppColors.gold,
                      ),
                    ),
                    Text(player.displayName, style: Theme.of(context).textTheme.headlineSmall),
                    Text(
                      '${line.pts} PTS · ${line.ast} AST'
                      '${line.hasExtras ? ' · ${line.reb} REB' : ''}'
                      '${line.stl > 0 ? ' · ${line.stl} STL' : ''}${line.blk > 0 ? ' · ${line.blk} BLK' : ''}',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
              ),
              const Text('⭐', style: TextStyle(fontSize: 30)),
            ],
          ),
        ),
      ),
    );
  }
}

class _PlayList extends StatelessWidget {
  const _PlayList({required this.game, required this.events, required this.all, required this.extras});
  final Game game;
  final List<GameEvent> events;
  final bool all;

  /// Whether rebounds, steals and blocks are listed.
  final bool extras;

  @override
  Widget build(BuildContext context) {
    final store = context.read<AppStore>();
    final day = store.gameDay(game.gameDayId);
    final running = runningScores(events);
    final cs = Theme.of(context).colorScheme;
    final rows = <Widget>[];
    // First basket on top, like the video's list: the score and the video times both count up. Members following a
    // live game get the latest on top instead.
    final live = game.isLive && !game.isFixing;
    for (var n = 0; n < events.length; n++) {
      final i = live ? events.length - 1 - n : n;
      final e = events[i];
      final isHighlight = e.points > 0 || e.airball || e.type == EventType.block || e.type == EventType.steal;
      if (e.linkedId != null && e.type == EventType.assist) continue; // shown with the shot
      if (e.type.isExtra && !extras) continue;
      if (!all && !isHighlight) continue;
      final assist = events.where((x) => x.linkedId == e.id && x.type == EventType.assist).firstOrNull;
      // The game's own video first; older runs kept videos on the run.
      final own = e.untimed ? null : videoCovering(game.videos, e.at);
      final video = own ?? (e.untimed ? null : day?.videoFor(e.at));
      final sec = video?.secondsFor(e);
      rows.add(
        InkWell(
          onTap: video == null
              ? null
              : () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => VideoScreen(
                      dayId: game.gameDayId,
                      videoLinkId: video.id,
                      gameId: own == null ? null : game.id,
                      startAt: e.at,
                      focusGameId: game.id,
                    ),
                  ),
                ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
            child: Row(
              children: [
                Container(
                  width: 5,
                  height: 30,
                  decoration: BoxDecoration(
                    color: visibleTeamColorIn(context, game.teams[e.team].color),
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        playText(e, game, store.player(e.playerId), assist: store.player(assist?.playerId)),
                        style: TextStyle(fontWeight: e.points > 0 ? FontWeight.w700 : FontWeight.w500, fontSize: 14.5),
                      ),
                      if (e.clockMs != null)
                        Text(
                          '${formatClock(e.clockMs!)} left',
                          style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                        ),
                    ],
                  ),
                ),
                if (sec != null) ...[
                  Icon(Icons.play_circle_outline_rounded, size: 20, color: AppColors.orange.withValues(alpha: 0.9)),
                  const SizedBox(width: 4),
                  Text(
                    formatVideoTime(sec),
                    style: const TextStyle(fontSize: 12, color: AppColors.orange, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(width: 10),
                ],
                Text('${running[i][0]}-${running[i][1]}', style: scoreStyle(18, weight: FontWeight.w700)),
              ],
            ),
          ),
        ),
      );
    }
    if (rows.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: Text('No plays recorded.', style: TextStyle(color: cs.onSurfaceVariant)),
      );
    }
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(children: rows),
    );
  }
}
