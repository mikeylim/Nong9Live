import 'package:cloud_firestore/cloud_firestore.dart';

import 'remote.dart';

/// Crew data in Firestore: `crews/{crewId}/{players|gameDays|games|photos}/{id}`.
class FirestoreRemote implements CrewRemote {
  FirestoreRemote(this.db, this.crewId);
  final FirebaseFirestore db;
  final String crewId;

  DocumentReference<Map<String, dynamic>> get _crew => db.collection('crews').doc(crewId);
  CollectionReference<Map<String, dynamic>> _col(String name) => _crew.collection(name);

  @override
  Stream<RemoteBatch> watch(String collection) {
    return _col(collection).snapshots(includeMetadataChanges: true).map(
          (snap) => RemoteBatch(
            [
              for (final c in snap.docChanges)
                RemoteDoc(
                  c.doc.id,
                  c.type == DocumentChangeType.removed ? null : c.doc.data(),
                  pendingWrite: c.doc.metadata.hasPendingWrites,
                ),
            ],
            fromCache: snap.metadata.isFromCache,
          ),
        );
  }

  @override
  Stream<Map<String, dynamic>?> watchCrew() => _crew.snapshots().map((s) => s.data());

  @override
  Future<void> set(String collection, String id, Map<String, dynamic> data) =>
      _col(collection).doc(id).set({...data, 'updatedAt': FieldValue.serverTimestamp()});

  @override
  Future<void> delete(String collection, String id) => _col(collection).doc(id).delete();

  @override
  Future<void> updateCrew(Map<String, dynamic> data) =>
      _crew.update({...data, 'updatedAt': FieldValue.serverTimestamp()});
}
