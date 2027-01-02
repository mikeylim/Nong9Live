import 'package:flutter/material.dart';

import '../../cloud/ai_jobs.dart';
import '../../data/app_store.dart';
import '../../models/game.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common.dart';
import 'edit_teams.dart';

/// On a game with a video and no plays: "Make stats with AI", then the job's
/// progress until the AI draft arrives (then the review banner takes over).
class AiStatsCard extends StatefulWidget {
  const AiStatsCard({super.key, required this.game, required this.jobs, required this.store, required this.onTypeIn});
  final Game game;
  final AiJobBackend jobs;
  final AppStore store;

  /// Opens the screen for typing the baskets in by hand.
  final VoidCallback onTypeIn;

  /// Whether the card applies to [g] at all.
  static bool fits(Game g, AppStore store) =>
      g.aiDraft == null && g.videos.isNotEmpty && store.eventsFor(g.id).isEmpty && !g.isLive;

  @override
  State<AiStatsCard> createState() => _AiStatsCardState();
}

class _AiStatsCardState extends State<AiStatsCard> {
  late Stream<AiJob?> _job = widget.jobs.watch(widget.game.id);
  bool _asking = false;

  @override
  void didUpdateWidget(AiStatsCard old) {
    super.didUpdateWidget(old);
    if (old.game.id != widget.game.id || old.jobs != widget.jobs) _job = widget.jobs.watch(widget.game.id);
  }

  /// "Team A in white (5) vs Team B in black (5)": the AI goes by the shirts.
  String get _matchup => [
    for (final t in widget.game.teams) '${t.name} in ${shirtName(t.colorValue).toLowerCase()} (${t.playerIds.length})',
  ].join(' vs ');

  Future<void> _start({bool again = false}) async {
    final g = widget.game;
    if (g.teams.any((t) => t.playerIds.isEmpty)) {
      toast(context, 'Pick who played on each team first, so the AI knows who to look for.');
      return;
    }
    if (g.teams[0].colorValue == g.teams[1].colorValue) {
      toast(context, 'Both teams have the same shirt colour. Set each team\'s shirt first.');
      return;
    }
    if (!again) {
      final ok = await confirm(
        context,
        title: 'Make stats with AI?',
        message:
            'The AI watches this game\'s video and drafts every basket, scorer and assist for a scorekeeper '
            'to check. It usually starts within 20 minutes, then takes 10–20 more; you can close the app. The video '
            'has to be public on YouTube.\n\nCheck the shirts against the video: $_matchup.',
        confirmLabel: 'Start',
      );
      if (!ok || !mounted) return;
    }
    setState(() => _asking = true);
    try {
      await widget.jobs.request(g.id, videoId: g.videos.first.id);
    } catch (e) {
      if (mounted) toast(context, 'Could not start: $e');
    } finally {
      if (mounted) setState(() => _asking = false);
    }
  }

  /// By hand after all: the AI's request goes first, so it can't write a draft over what's typed in.
  Future<void> _typeInInstead() async {
    setState(() => _asking = true);
    try {
      await widget.jobs.cancel(widget.game.id).timeout(const Duration(seconds: 5));
    } catch (e) {
      if (mounted) toast(context, 'Could not stop the AI, so try again when you have signal.');
      return;
    } finally {
      if (mounted) setState(() => _asking = false);
    }
    if (mounted) widget.onTypeIn();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final canEdit = widget.store.canEdit;
    final typeInInstead = canEdit
        ? TextButton(onPressed: _asking ? null : _typeInInstead, child: const Text('Type it in instead'))
        : null;
    return StreamBuilder<AiJob?>(
      stream: _job,
      builder: (context, snap) {
        final job = snap.data;
        Widget card({required String title, String? body, Widget? progress, Widget? action, Color? color}) => Card(
          color: color ?? AppColors.orange.withValues(alpha: 0.12),
          margin: const EdgeInsets.only(bottom: 10),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Text('🤖', style: TextStyle(fontSize: 22)),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5)),
                    ),
                  ],
                ),
                if (body != null) ...[
                  const SizedBox(height: 6),
                  Text(body, style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13)),
                ],
                if (progress != null) ...[const SizedBox(height: 10), progress],
                if (action != null) ...[
                  const SizedBox(height: 10),
                  Align(alignment: Alignment.centerRight, child: action),
                ],
              ],
            ),
          ),
        );

        // Nothing asked yet, or a finished draft that was deleted: offer it (again).
        if (job == null || job.state == AiJobState.done) {
          if (!canEdit) return const SizedBox.shrink();
          return card(
            title: 'Add this game\'s stats',
            body:
                'Type in the baskets yourself, or let the AI watch the video and draft them for you to check.\n'
                '$_matchup.',
            action: Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              children: [
                TextButton(
                  onPressed: () => editTeamsAndShirts(context, widget.store, widget.game),
                  child: const Text('Edit teams & shirts'),
                ),
                OutlinedButton.icon(
                  icon: const Icon(Icons.edit_note_rounded),
                  label: const Text('Type it in'),
                  onPressed: widget.onTypeIn,
                ),
                FilledButton.icon(
                  icon: const Icon(Icons.auto_awesome_rounded),
                  label: const Text('Make stats with AI'),
                  onPressed: _asking ? null : _start,
                ),
              ],
            ),
          );
        }
        switch (job.state) {
          case AiJobState.queued:
            return card(
              title: 'Waiting for the AI to start',
              body:
                  'It usually starts within 20 minutes, then takes 10–20 more. You can leave this screen; the draft shows up '
                  'here when it\'s ready.\n$_matchup.',
              progress: ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: const LinearProgressIndicator(minHeight: 6),
              ),
              action: typeInInstead,
            );
          case AiJobState.running:
            return card(
              title: 'AI is on it · step ${job.stepNumber} of ${AiJob.steps.length}',
              body: '${job.stepLabel}… You can leave this screen; the draft shows up here when it\'s ready.',
              progress: ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: const LinearProgressIndicator(minHeight: 6),
              ),
            );
          case AiJobState.waiting:
            final at = job.retryAt;
            return card(
              title: 'AI is waiting · step ${job.stepNumber} of ${AiJob.steps.length}',
              body: [
                job.message ?? 'Gemini is busy. This tries again by itself.',
                if (at != null) 'Next try: ${TimeOfDay.fromDateTime(at).format(context)}.',
              ].join(' '),
              action: typeInInstead,
            );
          case AiJobState.failed:
            return card(
              title: 'The AI couldn\'t finish',
              body: job.message,
              color: AppColors.loss.withValues(alpha: 0.12),
              action: canEdit
                  ? Wrap(
                      spacing: 8,
                      children: [
                        ?typeInInstead,
                        FilledButton.tonal(
                          onPressed: _asking ? null : () => _start(again: true),
                          child: const Text('Try again'),
                        ),
                      ],
                    )
                  : null,
            );
          case AiJobState.done:
            return const SizedBox.shrink(); // handled above
        }
      },
    );
  }
}
