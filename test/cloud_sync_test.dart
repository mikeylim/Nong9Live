import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nong9live/cloud/cloud_sync.dart';
import 'package:nong9live/cloud/remote.dart';
import 'package:nong9live/data/app_store.dart';
import 'package:nong9live/data/photo_store.dart';
import 'package:nong9live/models/game.dart';
import 'package:nong9live/models/game_event.dart';
import 'package:nong9live/models/player.dart';
import 'package:nong9live/models/team.dart';

import 'helpers.dart';

/// In-memory stand-in for Firestore.
class FakeRemote implements CrewRemote {
  final docs = <String, Map<String, Map<String, dynamic>>>{};
  final writes = <String>[];
  final crewUpdates = <Map<String, dynamic>>[];
  final _streams = <String, StreamController<RemoteBatch>>{};
  final crewStream = StreamController<Map<String, dynamic>?>.broadcast();

  /// While set, writes don't complete (as if offline / not yet acknowledged).
  Completer<void>? holdAcks;

  StreamController<RemoteBatch> _ctrl(String c) => _streams[c] ??= StreamController<RemoteBatch>.broadcast();

  void push(String collection, List<RemoteDoc> docs, {bool fromCache = false}) =>
      _ctrl(collection).add(RemoteBatch(docs, fromCache: fromCache));

  void pushEmptyEverywhere({bool fromCache = false}) {
    for (final c in CloudSync.collections) {
      push(c, const [], fromCache: fromCache);
    }
  }

  @override
  Stream<RemoteBatch> watch(String collection) => _ctrl(collection).stream;

  @override
  Stream<Map<String, dynamic>?> watchCrew() => crewStream.stream;

  @override
  Future<void> set(String collection, String id, Map<String, dynamic> data) async {
    writes.add('set $collection/$id');
    (docs[collection] ??= {})[id] = jsonDecode(jsonEncode(data)) as Map<String, dynamic>;
    if (holdAcks != null) await holdAcks!.future;
  }

  @override
  Future<void> delete(String collection, String id) async {
    writes.add('delete $collection/$id');
    docs[collection]?.remove(id);
  }

  @override
  Future<void> updateCrew(Map<String, dynamic> data) async => crewUpdates.add(data);
}

Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 30));

void main() {
  late AppStore store;
  late FakeRemote remote;
  late CloudSync sync;

  setUp(() async {
    store = await freshStore();
    remote = FakeRemote();
    sync = CloudSync(store: store, remote: remote, debounce: const Duration(milliseconds: 5))..start();
  });

  tearDown(() => sync.dispose());

  Game newGame(List<Player> a, List<Player> b) {
    final day = store.createGameDay(date: DateTime(2026, 12, 9), attendeeIds: [...a, ...b].map((p) => p.id).toList());
    return store.createGame(
      gameDayId: day.id,
      teams: [
        TeamSide(name: 'Black', colorValue: 0xFF000000, playerIds: a.map((p) => p.id).toList()),
        TeamSide(name: 'White', colorValue: 0xFFFFFFFF, playerIds: b.map((p) => p.id).toList()),
      ],
      rules: GameRules(),
    );
  }

  test('local edits go up once, after the debounce, with plays inside the game', () async {
    final jay = addPlayer(store, 'Jay');
    final danny = addPlayer(store, 'Danny');
    final g = newGame([jay, danny], []);
    await settle();
    remote.writes.clear();

    final s = Scorer(store, g);
    final shot = s.log(jay, EventType.outsideMade);
    s.log(danny, EventType.assist, linkedId: shot.id);
    await settle();

    expect(remote.writes, ['set games/${g.id}']); // shot + assist in one write
    final events = remote.docs['games']![g.id]!['events'] as List;
    expect(events, hasLength(2));
    expect(remote.docs['games']![g.id]!['status'], 'live');
  });

  test('teams sync both ways, and moving a player saves both teams', () async {
    final jay = addPlayer(store, 'Jay');
    final black = Team(id: 't-black', name: 'Black', colorValue: 0xFF000000, playerIds: [jay.id]);
    store.saveTeam(black);
    await settle();
    expect(remote.docs['teams']!['t-black']!['playerIds'], [jay.id]);

    final red = Team(id: 't-red', name: 'Red', colorValue: 0xFFE53935, playerIds: [jay.id]);
    remote.writes.clear();
    store.saveTeam(red); // Jay moves to Red
    await settle();
    expect(remote.writes.toSet(), {'set teams/t-black', 'set teams/t-red'});
    expect(remote.docs['teams']!['t-black']!['playerIds'], isEmpty);

    remote.writes.clear();
    final white = Team(id: 't-white', name: 'White', colorValue: 0xFFFFFFFF);
    remote.push('teams', [RemoteDoc(white.id, white.toJson())]);
    await settle();
    expect(store.team('t-white')?.name, 'White');
    expect(remote.writes, isEmpty);
    remote.push('teams', [RemoteDoc('t-white', null)]);
    await settle();
    expect(store.team('t-white'), isNull);
  });

  test('remote changes land in the store without being echoed back', () async {
    final p = Player(id: 'remote-1', name: 'From Cloud');
    remote.push('players', [RemoteDoc(p.id, p.toJson())]);
    await settle();

    expect(store.player('remote-1')?.name, 'From Cloud');
    expect(remote.writes, isEmpty);
  });

  test("a stale cloud copy can't undo a newer local tap", () async {
    final jay = addPlayer(store, 'Jay');
    final g = newGame([jay], []);
    await settle();
    final before = remote.docs['games']![g.id]!; // the cloud's copy: no plays

    remote.holdAcks = Completer<void>(); // the write is "in flight"
    Scorer(store, g).log(jay, EventType.insideMade);
    await settle();

    // An older copy of the game arrives from the server.
    remote.push('games', [RemoteDoc(g.id, before)]);
    await settle();
    expect(store.eventsFor(g.id), hasLength(1), reason: 'local tap must survive');

    // Once our write is confirmed, cloud copies are trusted again.
    remote.holdAcks!.complete();
    await settle();
    remote.push('games', [RemoteDoc(g.id, before)]);
    await settle();
    expect(store.eventsFor(g.id), isEmpty);
  });

  test('a remote game replaces the whole play-by-play', () async {
    final jay = addPlayer(store, 'Jay');
    final g = newGame([jay], []);
    final s = Scorer(store, g);
    s.log(jay, EventType.insideMade);
    s.log(jay, EventType.outsideMade);
    await settle();

    final doc = Map<String, dynamic>.of(remote.docs['games']![g.id]!);
    doc['events'] = [(doc['events'] as List).last]; // someone undid the first play elsewhere
    doc['status'] = 'finished';
    remote.push('games', [RemoteDoc(g.id, doc)]);
    await settle();

    expect(store.eventsFor(g.id).single.type, EventType.outsideMade);
    expect(store.game(g.id)!.isFinished, isTrue);
  });

  test('deletes flow both ways', () async {
    final jay = addPlayer(store, 'Jay');
    final g = newGame([jay], []);
    await settle();

    store.deleteGame(g.id);
    await settle();
    expect(remote.writes, contains('delete games/${g.id}'));

    remote.push('players', [RemoteDoc(jay.id, null)]);
    await settle();
    expect(store.player(jay.id), isNull);
  });

  test('crew settings sync; phone-only settings stay local', () async {
    remote.crewStream.add({
      'name': 'Tuesday Hoops',
      'settings': {'minGamesForLeaders': 5},
    });
    await settle();
    expect(store.settings.crewName, 'Tuesday Hoops');
    expect(store.settings.minGamesForLeaders, 5);
    expect(remote.crewUpdates, isEmpty, reason: 'no echo');

    store.settings.sfx = false; // a phone-only preference
    store.saveSettings();
    await settle();
    expect(remote.crewUpdates, isEmpty);

    store.settings.defaultRules.targetScore = 15;
    store.saveSettings();
    await settle();
    expect(remote.crewUpdates, hasLength(1));
    expect((remote.crewUpdates.single['settings'] as Map)['defaultRules']['targetScore'], 15);
    expect(remote.crewUpdates.single['name'], 'Tuesday Hoops');
  });

  test('photos are uploaded once and downloaded when missing', () async {
    await PhotoStore.write('p1_1.jpg', [1, 2, 3]);
    final p = Player(id: 'p1', name: 'Jay')..photoPath = 'p1_1.jpg';
    store.savePlayer(p);
    store.savePlayer(p..nickname = 'J'); // second save: no second upload
    await settle();
    expect(remote.writes.where((w) => w == 'set photos/p1'), hasLength(1));

    remote.push('photos', [
      RemoteDoc('p2', {'name': 'p2_9.jpg', 'data': base64Encode([9, 9])}),
    ]);
    await settle();
    expect(await PhotoStore.read('p2_9.jpg'), [9, 9]);
  });

  test('status reports live, or offline when served from cache', () async {
    expect(sync.status.value, SyncStatus.connecting);
    remote.pushEmptyEverywhere(fromCache: true);
    await settle();
    expect(sync.status.value, SyncStatus.offline);
    remote.pushEmptyEverywhere();
    await settle();
    expect(sync.status.value, SyncStatus.live);
  });

  test('settle waits for the cloud to acknowledge, and gives up without signal', () async {
    final jay = addPlayer(store, 'Jay');
    remote.holdAcks = Completer<void>(); // offline: writes don't complete
    newGame([jay], []);
    expect(await sync.settle(timeout: const Duration(milliseconds: 100)), isFalse);
    remote.holdAcks!.complete();
    expect(await sync.settle(), isTrue);
  });
}
