/// One document in a crew's cloud data. [data] is null when it was deleted.
class RemoteDoc {
  const RemoteDoc(this.id, this.data, {this.pendingWrite = false});
  final String id;
  final Map<String, dynamic>? data;

  /// The change came from this device and hasn't reached the server yet.
  final bool pendingWrite;
}

/// A batch of changes to one collection.
class RemoteBatch {
  const RemoteBatch(this.docs, {this.fromCache = false});
  final List<RemoteDoc> docs;

  /// Served from the device's offline cache (no connection right now).
  final bool fromCache;
}

/// The cloud side of one crew. Firestore implements it in the app; tests use
/// an in-memory fake.
abstract class CrewRemote {
  /// Collections: players, gameDays, games, photos.
  Stream<RemoteBatch> watch(String collection);

  /// The crew document (name and crew-wide settings).
  Stream<Map<String, dynamic>?> watchCrew();

  Future<void> set(String collection, String id, Map<String, dynamic> data);
  Future<void> delete(String collection, String id);
  Future<void> updateCrew(Map<String, dynamic> data);
}
