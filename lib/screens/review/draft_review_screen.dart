import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:youtube_player_iframe/youtube_player_iframe.dart';

import '../../data/app_store.dart';
import '../../logic/draft_review.dart';
import '../../logic/scoring.dart';
import '../../logic/youtube.dart';
import '../../models/ai_draft.dart';
import '../../models/game.dart';
import '../../models/game_event.dart';
import '../../models/player.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common.dart';
import '../game/game_summary_screen.dart';
import 'edit_teams.dart';

/// Check an AI draft against the video: every basket the AI logged gets a
/// ▶ to its moment, ✓ to count it, ✕ if it wasn't a basket, or a tap to fix
/// who scored / 2 or 3 / the assist. Only checked baskets count.
class DraftReviewScreen extends StatefulWidget {
  const DraftReviewScreen({super.key, required this.gameId, this.showVideo = true});
  final String gameId;

  /// Off in widget tests (the YouTube player needs a real web view).
  final bool showVideo;

  @override
  State<DraftReviewScreen> createState() => _DraftReviewScreenState();
}

class _DraftReviewScreenState extends State<DraftReviewScreen> {
  YoutubePlayerController? _yt;

  /// Seconds of lead-in before a basket, to see it develop.
  static const _leadIn = 5;

  AppStore get _store => context.read<AppStore>();
  Game? get _game => _store.game(widget.gameId);

  @override
  void initState() {
    super.initState();
    final g = _game;
    final review = g?.aiDraft == null ? null : DraftReview(_store, g!);
    final video = review?.video;
    if (widget.showVideo && video != null) {
      final first = review!.draft.plays.where((p) => p.state == DraftState.pending).firstOrNull;
      _yt = YoutubePlayerController.fromVideoId(
        videoId: video.videoId,
        autoPlay: false,
        startSeconds: first == null ? null : (first.videoSec - _leadIn).clamp(0, 1 << 30).toDouble(),
        params: const YoutubePlayerParams(showFullscreenButton: true, strictRelatedVideos: true),
      );
    }
  }

  @override
  void dispose() {
    _yt?.close();
    super.dispose();
  }

  Future<void> _watch(double sec) async {
    final yt = _yt;
    if (yt == null) return;
    await yt.seekTo(seconds: (sec - _leadIn).clamp(0, 1 << 30).toDouble(), allowSeekAhead: true);
    await yt.playVideo();
  }

  Future<double?> _pausedAt() async {
    final yt = _yt;
    if (yt == null) return null;
    await yt.pauseVideo();
    return yt.currentTime;
  }

  Future<void> _edit(DraftReview review, {DraftPlay? play, DraftGap? gap}) async {
    final paused = await _pausedAt();
    if (!mounted) return;
    final g = review.game;
    final result = await showModalBottomSheet<_Edit>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _PlayEditor(
        game: g,
        store: _store,
        start: play != null
            ? _Edit(play.team, play.type, play.playerId, play.assistId, play.videoSec)
            : _Edit(
                0,
                gap == null || gap.points >= 3 ? EventType.outsideMade : EventType.insideMade,
                null,
                null,
                gap?.toSec ?? paused ?? 0,
              ),
        pausedAt: paused,
        isNew: play == null,
      ),
    );
    if (result == null || !mounted) return;
    if (result.notABasket && play != null) {
      review.reject(play);
      return;
    }
    if (play == null) {
      review.add(
        team: result.team,
        type: result.type,
        videoSec: result.videoSec,
        playerId: result.playerId,
        assistId: result.assistId,
        offCamera: gap != null,
      );
      if (gap != null) review.resolve(gap);
      return;
    }
    play
      ..team = result.team
      ..type = result.type
      ..playerId = result.playerId
      ..assistId = result.assistId
      ..videoSec = result.videoSec;
    review.accept(play);
  }

  Future<void> _finish(DraftReview review) async {
    final s = review.draft.score;
    review.finish();
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Game added to the stats'),
        content: Text(
          [
            'The AI got ${s.right} basket${s.right == 1 ? '' : 's'} right.',
            if (s.fixed > 0) 'You fixed ${s.fixed}.',
            if (s.wrong > 0) 'You removed ${s.wrong} that ${s.wrong == 1 ? "wasn't a basket" : "weren't baskets"}.',
            if (s.missed > 0) 'You added ${s.missed} it missed.',
          ].join(' '),
        ),
        actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Done'))],
      ),
    );
    if (mounted) Navigator.pop(context);
  }

  Future<void> _editTeams(Game g) async {
    final again = await editTeamsAndShirts(context, _store, g);
    if (!again || !mounted) return;
    // The draft is gone; the game's page shows the AI's progress.
    Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => GameSummaryScreen(gameId: g.id)));
  }

  Future<void> _deleteDraft(Game g) async {
    final ok = await confirm(
      context,
      title: 'Delete this AI draft?',
      message: g.isDraft
          ? 'The game and everything checked so far are removed.'
          : 'The draft is removed; plays already counted stay in the game.',
      confirmLabel: 'Delete',
      destructive: true,
    );
    if (!ok || !mounted) return;
    Navigator.pop(context);
    if (g.isDraft) {
      _store.deleteGame(g.id);
    } else {
      g.aiDraft = null;
      _store.saveGame(g);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<AppStore>();
    final g = _game;
    if (g == null || g.aiDraft == null) return const Scaffold(body: SizedBox.shrink());
    final review = DraftReview(store, g);
    final draft = review.draft;
    final cs = Theme.of(context).colorScheme;
    final total = draft.plays.where((p) => !p.addedByHand).length;
    final checked = total - draft.pending;
    final scores = teamScores(store.eventsFor(g.id));
    final gaps = draft.gaps.where((x) => !x.resolved).toList();

    return Scaffold(
      appBar: AppBar(
        title: Text('Review · ${g.title}'),
        actions: [
          PopupMenuButton<String>(
            onSelected: (v) => v == 'teams' ? _editTeams(g) : _deleteDraft(g),
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'teams', child: Text('Edit teams & shirts')),
              PopupMenuItem(value: 'delete', child: Text('Delete this AI draft')),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          if (_yt != null) YoutubePlayer(controller: _yt!, aspectRatio: 16 / 9),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
              children: [
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                '🤖 $checked of $total checked',
                                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                              ),
                            ),
                            TeamSwatch(color: g.teams[0].color, size: 12),
                            const SizedBox(width: 6),
                            Text('${scores[0]}–${scores[1]}', style: scoreStyle(20, weight: FontWeight.w800)),
                            const SizedBox(width: 6),
                            TeamSwatch(color: g.teams[1].color, size: 12),
                          ],
                        ),
                        const SizedBox(height: 8),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: LinearProgressIndicator(value: total == 0 ? 1 : checked / total, minHeight: 6),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Tap ▶ to watch a basket. ✓ if it\'s right, ✕ if it wasn\'t a basket, '
                          'or tap it to fix who scored, 2 or 3, or the assist. Only checked baskets count.',
                          style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
                        ),
                      ],
                    ),
                  ),
                ),
                if (draft.roster.isNotEmpty) _whosWho(review, cs),
                for (final gap in gaps) _gapCard(review, gap, cs),
                for (final p in draft.plays) _playCard(review, p, cs),
              ],
            ),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.add_rounded),
                  label: const Text('Add a basket'),
                  onPressed: () => _edit(review),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: draft.unmatched.isNotEmpty && draft.pending > 0
                    ? const FilledButton(onPressed: null, child: Text('Match the players first'))
                    : draft.pending > 0
                    ? FilledButton.tonal(
                        onPressed: () async {
                          final ok = await confirm(
                            context,
                            title: 'Count the other ${draft.pending}?',
                            message: 'Every basket you haven\'t checked is counted as the AI logged it.',
                            confirmLabel: 'Count them',
                          );
                          if (ok) review.acceptRest();
                        },
                        child: Text('Accept the rest (${draft.pending})'),
                      )
                    : FilledButton(
                        onPressed: gaps.isEmpty ? () => _finish(review) : null,
                        child: Text(gaps.isEmpty ? 'Finish review' : 'Check the warning${gaps.length == 1 ? '' : 's'}'),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Who's who: put a name to each player the AI only knows by a code.
  Widget _whosWho(DraftReview review, ColorScheme cs) {
    final draft = review.draft;
    final g = review.game;
    final store = review.store;
    final left = draft.unmatched.length;
    return Card(
      color: left > 0 ? AppColors.orange.withValues(alpha: 0.10) : null,
      child: ExpansionTile(
        initiallyExpanded: left > 0,
        shape: const Border(),
        title: Text(
          left > 0 ? "Who's who · $left of ${draft.roster.length} to match" : "Who's who · all matched",
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
        subtitle: left > 0
            ? const Text('The AI knows players by their look. Tap who each one is; their baskets fill in.')
            : null,
        childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        children: [
          for (final r in draft.roster) ...[
            const Divider(height: 16),
            Row(
              children: [
                TeamSwatch(color: g.teams[r.team.clamp(0, 1)].color, size: 14),
                const SizedBox(width: 8),
                Text(r.code, style: const TextStyle(fontWeight: FontWeight.w800)),
                const Spacer(),
                if (_yt != null && r.clearSec != null)
                  TextButton.icon(
                    icon: const Icon(Icons.play_arrow_rounded, size: 18),
                    label: Text(formatVideoTime(r.clearSec!.floor())),
                    onPressed: () => _watch(r.clearSec! + _leadIn),
                  ),
              ],
            ),
            if (r.description != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text(r.description!, style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13)),
              ),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final id in g.teams[r.team.clamp(0, 1)].playerIds)
                  if (store.player(id) case final p?)
                    ChoiceChip(
                      avatar: PlayerAvatar(player: p, size: 22),
                      label: Text(p.displayName),
                      selected: r.playerId == p.id,
                      onSelected: (on) => review.match(r.code, on ? p.id : null),
                    ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _gapCard(DraftReview review, DraftGap gap, ColorScheme cs) {
    return Card(
      color: AppColors.orange.withValues(alpha: 0.14),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 8, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '⚠️ ${gap.points} point${gap.points == 1 ? '' : 's'} missing between '
              '${formatVideoTime(gap.fromSec.floor())} and ${formatVideoTime(gap.toSec.floor())}',
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 2),
            Text(
              '${gap.call == null ? 'A score call' : 'The call "${gap.call}"'} is ahead of the baskets. '
              'Usually a basket cut from the video, or one the camera missed.',
              style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
            ),
            Wrap(
              spacing: 4,
              children: [
                if (_yt != null)
                  TextButton.icon(
                    icon: const Icon(Icons.play_arrow_rounded),
                    label: const Text('Watch'),
                    onPressed: () => _watch(gap.fromSec + _leadIn),
                  ),
                TextButton.icon(
                  icon: const Icon(Icons.add_rounded),
                  label: const Text('Add the basket'),
                  onPressed: () => _edit(review, gap: gap),
                ),
                TextButton(onPressed: () => review.resolve(gap), child: const Text('Nothing missing')),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _playCard(DraftReview review, DraftPlay p, ColorScheme cs) {
    final g = review.game;
    final store = review.store;
    final scorer = store.player(p.playerId);
    final assist = store.player(p.assistId);
    final rejected = p.state == DraftState.rejected;
    final pts = g.rules.pointsFor(p.type);
    final side = g.teams[p.team];
    return Card(
      color: rejected ? cs.surfaceContainerHighest.withValues(alpha: 0.4) : null,
      child: InkWell(
        onTap: () => _edit(review, play: p),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(6, 8, 8, 8),
          child: Row(
            children: [
              InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: _yt == null ? null : () => _watch(p.videoSec),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                  child: Column(
                    children: [
                      Icon(
                        Icons.play_circle_fill_rounded,
                        color: AppColors.orange.withValues(alpha: rejected ? 0.4 : 1),
                      ),
                      Text(
                        formatVideoTime(p.videoSec.floor()),
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
                      ),
                    ],
                  ),
                ),
              ),
              Container(
                width: 5,
                height: 40,
                margin: const EdgeInsets.only(right: 10, left: 2),
                decoration: BoxDecoration(
                  color: visibleTeamColorIn(context, side.color),
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${scorer?.displayName ?? p.code ?? 'Not sure who'} · $pts${p.type == EventType.ftMade ? ' FT' : ' pts'}',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 15,
                        decoration: rejected ? TextDecoration.lineThrough : null,
                      ),
                    ),
                    Text(
                      [
                        side.name,
                        if (assist != null)
                          'assist ${assist.displayName}'
                        else if (p.assistCode != null)
                          'assist ${p.assistCode}',
                      ].join(' · '),
                      style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
                    ),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        if (p.state == DraftState.pending && p.needsLook)
                          Pill(p.offCamera ? 'not in video' : 'check this', color: AppColors.orange),
                        if (p.addedByHand) Pill('added', color: cs.primary),
                        if (review.draft.isChanged(p) && p.state == DraftState.accepted)
                          Pill('fixed', color: cs.primary),
                      ],
                    ),
                    if (p.note != null && p.state == DraftState.pending)
                      Text(
                        p.note!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
                      ),
                  ],
                ),
              ),
              if (p.state == DraftState.pending) ...[
                IconButton(
                  tooltip: 'Not a basket',
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () => review.reject(p),
                ),
                IconButton.filled(
                  tooltip: 'Right: count it',
                  icon: const Icon(Icons.check_rounded),
                  onPressed: () => review.accept(p),
                ),
              ] else
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (!rejected) const Icon(Icons.check_circle_rounded, color: AppColors.win),
                    TextButton(onPressed: () => review.undo(p), child: Text(p.addedByHand ? 'Remove' : 'Undo')),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The reviewer's answer for one basket.
class _Edit {
  _Edit(this.team, this.type, this.playerId, this.assistId, this.videoSec, {this.notABasket = false});
  int team;
  EventType type;
  String? playerId;
  String? assistId;
  double videoSec;
  final bool notABasket;
}

class _PlayEditor extends StatefulWidget {
  const _PlayEditor({required this.game, required this.store, required this.start, required this.isNew, this.pausedAt});
  final Game game;
  final AppStore store;
  final _Edit start;
  final bool isNew;
  final double? pausedAt;

  @override
  State<_PlayEditor> createState() => _PlayEditorState();
}

class _PlayEditorState extends State<_PlayEditor> {
  late final _Edit e = _Edit(
    widget.start.team,
    widget.start.type,
    widget.start.playerId,
    widget.start.assistId,
    widget.start.videoSec,
  );

  List<Player> _side(int t) => widget.game.teams[t].playerIds.map(widget.store.player).whereType<Player>().toList();

  @override
  Widget build(BuildContext context) {
    final g = widget.game;
    final cs = Theme.of(context).colorScheme;
    final players = _side(e.team);
    Widget label(String s) => Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 6),
      child: Text(
        s,
        style: TextStyle(fontWeight: FontWeight.w800, color: cs.onSurfaceVariant),
      ),
    );
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '${widget.isNew ? 'Add a basket' : 'Basket'} at ${formatVideoTime(e.videoSec.floor())}',
                      style: Theme.of(context).textTheme.headlineSmall,
                    ),
                  ),
                  if (widget.pausedAt != null && widget.pausedAt!.floor() != e.videoSec.floor())
                    TextButton(
                      onPressed: () => setState(() => e.videoSec = widget.pausedAt!),
                      child: Text('Use ${formatVideoTime(widget.pausedAt!.floor())}'),
                    ),
                ],
              ),
              label('Team'),
              SizedBox(
                width: double.infinity,
                child: SegmentedButton<int>(
                  segments: [
                    for (var t = 0; t < 2; t++)
                      ButtonSegment(
                        value: t,
                        icon: TeamSwatch(color: g.teams[t].color, size: 14),
                        label: Text(g.teams[t].name, overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  selected: {e.team},
                  showSelectedIcon: false,
                  onSelectionChanged: (s) => setState(() {
                    e.team = s.first;
                    e.playerId = null;
                    e.assistId = null;
                  }),
                ),
              ),
              label('Points'),
              SizedBox(
                width: double.infinity,
                child: SegmentedButton<EventType>(
                  segments: [
                    ButtonSegment(value: EventType.insideMade, label: Text('${g.rules.scoring.insidePoints} pts')),
                    ButtonSegment(value: EventType.outsideMade, label: Text('${g.rules.scoring.outsidePoints} pts')),
                    const ButtonSegment(value: EventType.ftMade, label: Text('FT')),
                  ],
                  selected: {e.type},
                  showSelectedIcon: false,
                  onSelectionChanged: (s) => setState(() => e.type = s.first),
                ),
              ),
              label('Who scored'),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final p in players)
                    ChoiceChip(
                      avatar: PlayerAvatar(player: p, size: 22),
                      label: Text(p.displayName),
                      selected: e.playerId == p.id,
                      onSelected: (_) => setState(() {
                        e.playerId = p.id;
                        if (e.assistId == p.id) e.assistId = null;
                      }),
                    ),
                  ChoiceChip(
                    label: const Text('Not sure'),
                    selected: e.playerId == null,
                    onSelected: (_) => setState(() => e.playerId = null),
                  ),
                ],
              ),
              label('Assist'),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final p in players.where((p) => p.id != e.playerId))
                    ChoiceChip(
                      avatar: PlayerAvatar(player: p, size: 22),
                      label: Text(p.displayName),
                      selected: e.assistId == p.id,
                      onSelected: (_) => setState(() => e.assistId = p.id),
                    ),
                  ChoiceChip(
                    label: const Text('No assist'),
                    selected: e.assistId == null,
                    onSelected: (_) => setState(() => e.assistId = null),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              OverflowBar(
                alignment: MainAxisAlignment.spaceBetween,
                overflowAlignment: OverflowBarAlignment.end,
                spacing: 8,
                children: [
                  if (!widget.isNew)
                    TextButton(
                      onPressed: () => Navigator.pop(
                        context,
                        _Edit(e.team, e.type, e.playerId, e.assistId, e.videoSec, notABasket: true),
                      ),
                      child: const Text('Not a basket'),
                    ),
                  FilledButton.icon(
                    icon: const Icon(Icons.check_rounded),
                    label: Text(widget.isNew ? 'Add it' : 'Save and count it'),
                    onPressed: () => Navigator.pop(context, e),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
