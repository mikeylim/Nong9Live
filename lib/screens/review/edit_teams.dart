import 'dart:convert';

import 'package:flutter/material.dart';

import '../../cloud/ai_jobs.dart';
import '../../data/app_store.dart';
import '../../logic/draft_review.dart';
import '../../models/game.dart';
import '../../widgets/common.dart';
import '../../widgets/teams_sheet.dart';

/// "Edit teams & shirts" for a game that isn't being scored live.
///
/// The AI tells the teams apart by their shirts and counts who to look for, so
/// the teams can't change while it's working, and an unreviewed draft made
/// with other teams can be made again. True if the AI was asked again.
Future<bool> editTeamsAndShirts(BuildContext context, AppStore store, Game g) async {
  final jobs = aiJobsOf(context);
  if (jobs != null && g.videos.isNotEmpty) {
    AiJob? job;
    try {
      job = await jobs.watch(g.id).first.timeout(const Duration(seconds: 3));
    } catch (_) {
      // No signal: nothing known to be running.
    }
    if (!context.mounted) return false;
    if (job != null && job.usingTeams) {
      toast(context, 'The AI is working with these teams. You can change them when it\'s done, then run it again.');
      return false;
    }
  }

  String teams() => jsonEncode([for (final t in g.teams) t.toJson()]);
  final before = teams();
  await showTeamsSheet(context, g.id);
  final draft = g.aiDraft;
  if (!context.mounted || teams() == before || draft == null || draft.reviewedAt != null || jobs == null) return false;

  final again = await confirm(
    context,
    title: 'Run the AI again?',
    message:
        'This draft was made with the old teams. If a shirt or a player was wrong, run it again: the new draft '
        'replaces this one, and baskets you\'ve already checked are cleared.',
    confirmLabel: 'Run again',
    cancelLabel: 'Keep this draft',
  );
  if (!again || !context.mounted) return false;
  final videoId = draft.videoId;
  DraftReview(store, g).discard();
  try {
    await jobs.request(g.id, videoId: videoId);
  } catch (e) {
    if (context.mounted) toast(context, 'Could not start the AI: $e');
  }
  return true;
}
