import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../cloud/ai_jobs.dart';
import '../../data/app_store.dart';
import '../../logic/format.dart';
import '../../logic/tag_log.dart';
import '../../models/game.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common.dart';
import 'tag_screen.dart';

/// How many of the games that can be tagged from their video have their rebounds, steals and blocks done.
({int done, int all}) taggedGames(AppStore store) {
  final games = store.allGames.where(TagLog.canTag);
  return (done: games.where((g) => g.extrasTagged).length, all: games.length);
}

/// The games whose rebounds, steals and blocks still have to be gone through, and how much there is to do in each: the
/// shortest first. A tap opens the game's tagging screen, and Done there comes back here.
class ToCheckScreen extends StatefulWidget {
  const ToCheckScreen({super.key, this.openGame});

  /// Opens a game. Its tagging screen by default (tests can't show the video in it).
  final Widget Function(String gameId)? openGame;

  @override
  State<ToCheckScreen> createState() => _ToCheckScreenState();
}

/// A game to go through: [left] of the [all] plays the AI saw.
typedef _Todo = ({Game game, DateTime date, int left, int all});

class _ToCheckScreenState extends State<ToCheckScreen> {
  /// What the AI saw in each game. Nothing when there's no cloud crew.
  late final Stream<Map<String, AiJob>> _jobs = aiJobsOf(context)?.watchAll() ?? Stream.value(const {});

  @override
  Widget build(BuildContext context) {
    final store = context.watch<AppStore>();
    return Scaffold(
      appBar: AppBar(title: const Text('Left to check')),
      body: StreamBuilder<Map<String, AiJob>>(
        stream: _jobs,
        builder: (context, snap) => _list(store, snap.data, failed: snap.hasError),
      ),
    );
  }

  Widget _list(AppStore store, Map<String, AiJob>? jobs, {required bool failed}) {
    final ready = <_Todo>[], coming = <_Todo>[], byHand = <_Todo>[];
    for (final g in store.allGames) {
      if (!TagLog.canTag(g) || g.extrasTagged) continue;
      final job = jobs?[g.id], log = TagLog(store, g);
      final ai = job == null ? const <AiTag>[] : log.fromAi(job.plays, videoId: job.videoId);
      final todo = (
        game: g,
        date: store.gameDay(g.gameDayId)?.date ?? g.createdAt,
        left: log.toCheck(ai).length,
        all: ai.length,
      );
      (ai.isNotEmpty
              ? ready
              : job?.working ?? false
              ? coming
              : byHand)
          .add(todo);
    }
    int byDate(_Todo a, _Todo b) =>
        a.date == b.date ? a.game.number.compareTo(b.game.number) : a.date.compareTo(b.date);
    ready.sort((a, b) => a.left == b.left ? byDate(a, b) : a.left.compareTo(b.left));
    coming.sort(byDate);
    byHand.sort(byDate);

    final (:done, :all) = taggedGames(store);
    final loading = jobs == null && !failed;
    if (all > 0 && done == all) {
      return const EmptyState(
        emoji: '✅',
        title: 'All checked',
        message: 'Every game with a video has its rebounds, steals and blocks.',
      );
    }
    final plays = ready.fold(0, (sum, t) => sum + t.left);
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
      children: [
        _Progress(
          done: done,
          all: all,
          note: loading
              ? 'Getting what the AI saw…'
              : failed
              ? "Couldn't get what the AI saw. Check your connection and open this again."
              : ready.isEmpty
              ? null
              : '${_count(plays, 'play')} left to check in ${_count(ready.length, 'game')}',
        ),
        if (!loading) ...[
          ..._section('Ready to check', 'Shortest first. The AI found the plays; you say who it was.', ready),
          ..._section('On its way', 'The AI still has to watch these. They move up by themselves.', coming),
          ..._section('By hand', 'The AI has no plays for these. Tag them while the video plays.', byHand),
        ],
      ],
    );
  }

  List<Widget> _section(String title, String hint, List<_Todo> games) => [
    if (games.isNotEmpty) ...[
      SectionHeader(title, padding: const EdgeInsets.fromLTRB(4, 22, 0, 2)),
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
        child: Text(hint, style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 12.5)),
      ),
      for (final t in games) Padding(padding: const EdgeInsets.only(bottom: 8), child: _row(t)),
    ],
  ];

  Widget _row(_Todo t) {
    final g = t.game, cs = Theme.of(context).colorScheme;
    return Card(
      key: ValueKey('check-${g.id}'),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => widget.openGame?.call(g.id) ?? TagScreen(gameId: g.id)),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${formatDayShort(t.date)} · ${g.title}',
                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        TeamSwatch(color: g.teams[0].color, size: 12),
                        const SizedBox(width: 5),
                        TeamSwatch(color: g.teams[1].color, size: 12),
                        const SizedBox(width: 7),
                        Expanded(
                          child: Text(
                            '${sideShortName(g.teams[0])} vs ${sideShortName(g.teams[1])}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (t.all > 0) ...[
                const SizedBox(width: 8),
                Text(
                  // Every play has an answer, but the game only counts after Done.
                  t.left == 0
                      ? 'Just tap Done'
                      : t.left == t.all
                      ? _count(t.all, 'play')
                      : '${t.left} of ${t.all} left',
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    color: t.left < t.all ? AppColors.orange : cs.onSurface,
                  ),
                ),
              ],
              Icon(Icons.chevron_right_rounded, color: cs.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }

  static String _count(int n, String what) => '$n $what${n == 1 ? '' : 's'}';
}

/// On the Runs page while there are games left: how far along the crew is, and the way to the list.
class ToCheckCard extends StatelessWidget {
  const ToCheckCard({super.key});

  /// Scorekeepers only, and only for a crew that keeps rebounds, steals and blocks.
  static bool fits(AppStore store) {
    if (!store.canEdit || !store.settings.trackExtras) return false;
    final (:done, :all) = taggedGames(store);
    return done < all;
  }

  @override
  Widget build(BuildContext context) {
    final (:done, :all) = taggedGames(context.watch<AppStore>());
    return _Progress(
      done: done,
      all: all,
      title: 'Rebounds, steals & blocks',
      onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ToCheckScreen())),
    );
  }
}

class _Progress extends StatelessWidget {
  const _Progress({required this.done, required this.all, this.title, this.note, this.onTap});
  final int done;
  final int all;
  final String? title;
  final String? note;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final quiet = TextStyle(color: cs.onSurfaceVariant, fontWeight: FontWeight.w600, fontSize: 13);
    final count = '$done of $all games done';
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(title ?? count, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                  ),
                  if (onTap != null) Icon(Icons.chevron_right_rounded, color: cs.onSurfaceVariant),
                ],
              ),
              if (title != null) ...[const SizedBox(height: 2), Text('$count · see what\'s left', style: quiet)],
              const SizedBox(height: 10),
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: LinearProgressIndicator(value: all == 0 ? 0 : done / all, minHeight: 6),
              ),
              if (note case final note?) ...[const SizedBox(height: 10), Text(note, style: quiet)],
            ],
          ),
        ),
      ),
    );
  }
}
