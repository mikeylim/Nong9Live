import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

import '../app.dart';

/// "Make stats with AI": the app asks for a job, a Cloud Function
/// (functions/main.py) watches the game's video in steps and writes an AI
/// draft into the game for a scorekeeper to review.
enum AiJobState { queued, running, waiting, done, failed }

@immutable
class AiJob {
  const AiJob({
    required this.gameId,
    required this.state,
    required this.step,
    this.message,
    this.retryAt,
    this.videoId,
    this.plays = const [],
  });

  final String gameId;
  final AiJobState state;

  /// roster, plays, recheck, draft (then done).
  final String step;

  /// From the server: why it's waiting or what went wrong.
  final String? message;

  /// When a waiting job tries again.
  final DateTime? retryAt;

  /// The game's video it watched.
  final String? videoId;

  /// Everything it saw in the video, not only the baskets: when ("mm:ss"), type, player code and a few words.
  final List<Map<String, dynamic>> plays;

  static const steps = ['roster', 'plays', 'recheck', 'draft'];

  bool get working => state == AiJobState.queued || state == AiJobState.running || state == AiJobState.waiting;

  /// Past the point where the game's teams and shirts can still change: the
  /// AI has started (a job only waiting to start can still be changed).
  bool get usingTeams => working && (state == AiJobState.running || step != 'roster');
  int get stepNumber => (steps.indexOf(step) + 1).clamp(1, steps.length);

  String get stepLabel => switch (step) {
    'roster' => 'Getting to know the players',
    'plays' => 'Watching the game',
    'recheck' => 'Checking each basket up close',
    'draft' => 'Writing the draft',
    _ => 'Finishing',
  };

  factory AiJob.fromJson(String gameId, Map<String, dynamic> j) => AiJob(
    gameId: gameId,
    state: AiJobState.values.where((s) => s.name == j['state']).firstOrNull ?? AiJobState.queued,
    step: j['step'] as String? ?? 'roster',
    message: j['message'] as String?,
    retryAt: DateTime.tryParse(j['retryAt'] as String? ?? '')?.toLocal(),
    videoId: j['videoId'] as String?,
    plays: [
      for (final e in switch (j['plays']) {
        {'events': final List<dynamic> events} => events,
        final List<dynamic> events => events,
        _ => const [],
      })
        if (e is Map) e.cast<String, dynamic>(),
    ],
  );
}

/// Where AI jobs live (Firestore in the app; a fake in tests).
abstract class AiJobBackend {
  Stream<AiJob?> watch(String gameId);

  /// Every game's job, by game id.
  Stream<Map<String, AiJob>> watchAll();

  /// Asks for stats from the game's video (again, if a job failed).
  Future<void> request(String gameId, {required String videoId});

  /// Takes back a request the AI isn't working on right now.
  Future<void> cancel(String gameId);
}

class FirestoreAiJobs implements AiJobBackend {
  FirestoreAiJobs(this.db, this.crewId);
  final FirebaseFirestore db;
  final String crewId;

  CollectionReference<Map<String, dynamic>> get _all => db.collection('crews').doc(crewId).collection('aiJobs');
  DocumentReference<Map<String, dynamic>> _doc(String gameId) => _all.doc(gameId);

  @override
  Stream<AiJob?> watch(String gameId) =>
      _doc(gameId).snapshots().map((s) => s.exists ? AiJob.fromJson(gameId, s.data()!) : null);

  @override
  Stream<Map<String, AiJob>> watchAll() =>
      _all.snapshots().map((s) => {for (final d in s.docs) d.id: AiJob.fromJson(d.id, d.data())});

  @override
  Future<void> request(String gameId, {required String videoId}) => _doc(gameId).set({
    'gameId': gameId,
    'videoId': videoId,
    'state': 'queued',
    'step': 'roster',
    'requestedAt': FieldValue.serverTimestamp(),
  });

  @override
  Future<void> cancel(String gameId) => _doc(gameId).delete();
}

/// The crew's AI jobs, or null when there's no cloud crew (the AI runs on
/// the server). Tests can provide an [AiJobBackend] directly.
AiJobBackend? aiJobsOf(BuildContext context) {
  try {
    return Provider.of<AiJobBackend>(context, listen: false);
  } on ProviderNotFoundException {
    return maybeSession(context, listen: false)?.aiJobs;
  }
}
