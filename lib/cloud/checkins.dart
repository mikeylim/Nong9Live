import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../logic/photo_prep.dart';

/// Game-day photos of each player (front and back), so the AI can tell
/// players apart in game videos. Admins and scorekeepers only (enforced by
/// the security rules), and deleted after [CheckinService.keepFor].
enum CheckinView {
  front('Front'),
  back('Back');

  const CheckinView(this.label);
  final String label;
}

String checkinId(String gameDayId, String playerId, CheckinView view) => '${gameDayId}_${playerId}_${view.name}';

@immutable
class CheckinPhoto {
  const CheckinPhoto({
    required this.gameDayId,
    required this.playerId,
    required this.view,
    required this.takenAt,
    required this.thumb,
    this.uploading = false,
  });

  final String gameDayId;
  final String playerId;
  final CheckinView view;
  final DateTime takenAt;
  final Uint8List thumb;

  /// Saved on this phone but not in the cloud yet (no signal).
  final bool uploading;

  String get id => checkinId(gameDayId, playerId, view);
}

/// Where check-in photos are kept (Firestore in the app; a fake in tests).
abstract class CheckinBackend {
  Stream<List<CheckinPhoto>> watchDay(String gameDayId);

  /// Saves the photo; doesn't wait for the cloud (works offline).
  void put(CheckinPhoto photo, Uint8List full);
  Future<Uint8List?> full(String id);
  Future<void> delete(String id);
  Future<List<String>> idsTakenBefore(DateTime cutoff);
}

class CheckinService {
  CheckinService(this.backend);
  final CheckinBackend backend;

  static const keepFor = Duration(days: 30);

  /// Photos for a run, by [CheckinPhoto.id].
  Stream<Map<String, CheckinPhoto>> watchDay(String gameDayId) =>
      backend.watchDay(gameDayId).map((list) => {for (final p in list) p.id: p});

  /// Shrinks, strips and saves a camera photo.
  Future<void> add({
    required String gameDayId,
    required String playerId,
    required CheckinView view,
    required Uint8List photo,
    DateTime? now,
  }) async {
    final prepared = await prepareCheckinPhoto(photo);
    backend.put(
      CheckinPhoto(
        gameDayId: gameDayId,
        playerId: playerId,
        view: view,
        takenAt: (now ?? DateTime.now()).toUtc(),
        thumb: prepared.thumb,
      ),
      prepared.full,
    );
  }

  Future<Uint8List?> full(CheckinPhoto p) => backend.full(p.id);

  Future<void> delete(CheckinPhoto p) => backend.delete(p.id);

  /// Deletes photos older than [keepFor]. Returns how many.
  Future<int> cleanUp({DateTime? now}) async {
    final ids = await backend.idsTakenBefore((now ?? DateTime.now()).toUtc().subtract(keepFor));
    for (final id in ids) {
      await backend.delete(id);
    }
    return ids.length;
  }
}

/// `crews/{id}/checkins/{id}`: who, which view, when, and a small thumbnail
/// (so the list stays light); `crews/{id}/checkinPhotos/{id}`: the photo,
/// loaded only when someone opens it or the AI scripts download it.
class FirestoreCheckins implements CheckinBackend {
  FirestoreCheckins(this.db, this.crewId);
  final FirebaseFirestore db;
  final String crewId;

  CollectionReference<Map<String, dynamic>> get _meta => db.collection('crews').doc(crewId).collection('checkins');
  CollectionReference<Map<String, dynamic>> get _photos =>
      db.collection('crews').doc(crewId).collection('checkinPhotos');

  @override
  Stream<List<CheckinPhoto>> watchDay(String gameDayId) => _meta
      .where('gameDayId', isEqualTo: gameDayId)
      .snapshots(includeMetadataChanges: true)
      .map((snap) => [
            for (final d in snap.docs)
              if (CheckinView.values.asNameMap()[d.data()['view']] case final view?)
                CheckinPhoto(
                  gameDayId: gameDayId,
                  playerId: d.data()['playerId'] as String,
                  view: view,
                  takenAt: DateTime.parse(d.data()['takenAt'] as String),
                  thumb: base64Decode(d.data()['thumb'] as String),
                  uploading: d.metadata.hasPendingWrites,
                ),
          ]);

  @override
  void put(CheckinPhoto p, Uint8List full) {
    final batch = db.batch()
      ..set(_meta.doc(p.id), {
        'gameDayId': p.gameDayId,
        'playerId': p.playerId,
        'view': p.view.name,
        'takenAt': p.takenAt.toIso8601String(),
        'thumb': base64Encode(p.thumb),
      })
      ..set(_photos.doc(p.id), {'data': base64Encode(full), 'takenAt': p.takenAt.toIso8601String()});
    unawaited(batch.commit().catchError((Object e) => debugPrint('check-in upload: $e')));
  }

  @override
  Future<Uint8List?> full(String id) async {
    final d = await _photos.doc(id).get();
    final data = d.data()?['data'] as String?;
    return data == null ? null : base64Decode(data);
  }

  @override
  Future<void> delete(String id) async {
    final batch = db.batch()
      ..delete(_meta.doc(id))
      ..delete(_photos.doc(id));
    // Like put: done locally right away, synced when there's signal.
    unawaited(batch.commit().catchError((Object e) => debugPrint('check-in delete: $e')));
  }

  @override
  Future<List<String>> idsTakenBefore(DateTime cutoff) async {
    final snap = await _meta.where('takenAt', isLessThan: cutoff.toUtc().toIso8601String()).get();
    return [for (final d in snap.docs) d.id];
  }
}
