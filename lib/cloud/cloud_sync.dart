import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../data/app_store.dart';
import '../data/photo_store.dart';
import '../models/app_settings.dart';
import '../models/game.dart';
import '../models/game_day.dart';
import '../models/game_event.dart';
import '../models/player.dart';
import '../models/team.dart';
import 'remote.dart';

enum SyncStatus { connecting, live, offline, error }

/// Keeps an [AppStore] and a crew's cloud data in step.
///
/// - Local edits are pushed (debounced per document, so a shot and its
///   assist go up as one write).
/// - Cloud changes are applied to the store, except for documents this
///   device has edited but not yet seen confirmed: those keep the local
///   version, so a late-arriving older copy can't undo a newer tap.
/// - A game is one document with its whole play-by-play inside, which keeps
///   reads cheap (members load one document per game, not per play).
class CloudSync {
  CloudSync({required this.store, required this.remote, this.debounce = const Duration(milliseconds: 150)});

  final AppStore store;
  final CrewRemote remote;
  final Duration debounce;

  static const collections = ['players', 'gameDays', 'games', 'photos', 'teams'];

  /// Firestore documents max out at 1 MB; photos are stored as base64.
  static const maxPhotoBytes = 700 * 1024;

  final status = ValueNotifier<SyncStatus>(SyncStatus.connecting);
  String? lastError;

  final _subs = <StreamSubscription<dynamic>>[];
  final _timers = <String, Timer>{};
  final _pending = <String, StoreChange>{};
  final _localVersion = <String, int>{};
  final _ackedVersion = <String, int>{};
  final _fromCache = <String, bool>{};
  final _remotePhotoNames = <String, String>{};
  Timer? _crewTimer;
  String? _lastCrewJson;
  bool _disposed = false;

  void start() {
    _subs.add(store.changes.listen(_onLocal));
    for (final c in collections) {
      _subs.add(remote.watch(c).listen((b) => _onRemote(c, b), onError: _fail));
    }
    _subs.add(remote.watchCrew().listen(_onCrew, onError: _fail));
  }

  /// Sends anything still waiting in the debounce window (e.g. when the app
  /// goes to the background).
  void flush() {
    for (final key in _timers.keys.toList()) {
      _flush(key);
    }
    if (_crewTimer?.isActive ?? false) {
      _crewTimer!.cancel();
      _pushCrew();
    }
  }

  /// Sends anything waiting and waits until the cloud has acknowledged it.
  /// False if that doesn't happen within [timeout] (e.g. no signal).
  Future<bool> settle({Duration timeout = const Duration(seconds: 8)}) async {
    flush();
    final end = DateTime.now().add(timeout);
    while (_localVersion.keys.any(_isDirty)) {
      if (DateTime.now().isAfter(end)) return false;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    return true;
  }

  Future<void> dispose() async {
    flush();
    _disposed = true;
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
    status.dispose();
  }

  // ------------------------------------------------------------- outgoing

  void _onLocal(StoreChange c) {
    if (c.kind == ChangeKind.settings) {
      _crewTimer?.cancel();
      _crewTimer = Timer(debounce, _pushCrew);
      return;
    }
    final key = c.key;
    _localVersion[key] = (_localVersion[key] ?? 0) + 1;
    _pending[key] = c;
    _timers[key]?.cancel();
    _timers[key] = Timer(debounce, () => _flush(key));
  }

  bool _isDirty(String key) => (_localVersion[key] ?? 0) > (_ackedVersion[key] ?? 0);

  Future<void> _flush(String key) async {
    _timers.remove(key)?.cancel();
    final c = _pending.remove(key);
    if (c == null) return;
    final version = _localVersion[key] ?? 0;
    try {
      await _write(c);
    } catch (e) {
      _fail(e);
    } finally {
      _ackedVersion[key] = max(_ackedVersion[key] ?? 0, version);
    }
  }

  Future<void> _write(StoreChange c) async {
    switch (c.kind) {
      case ChangeKind.player:
        final p = store.player(c.id);
        if (p == null) {
          await remote.delete('players', c.id);
        } else {
          await remote.set('players', c.id, p.toJson());
        }
        await _syncPhoto(c.id, p);
      case ChangeKind.gameDay:
        final d = store.gameDay(c.id);
        if (d == null) {
          await remote.delete('gameDays', c.id);
        } else {
          await remote.set('gameDays', c.id, d.toJson());
        }
      case ChangeKind.game:
        final g = store.game(c.id);
        if (g == null) {
          await remote.delete('games', c.id);
        } else {
          await remote.set('games', c.id, {
            ...g.toJson(),
            'events': [for (final e in store.eventsFor(c.id)) e.toJson()],
          });
        }
      case ChangeKind.team:
        final t = store.team(c.id);
        if (t == null) {
          await remote.delete('teams', c.id);
        } else {
          await remote.set('teams', c.id, t.toJson());
        }
      case ChangeKind.settings:
        break;
    }
  }

  Future<void> _syncPhoto(String playerId, Player? p) async {
    final name = p?.photoPath;
    if (name == null) {
      if (_remotePhotoNames.remove(playerId) != null) await remote.delete('photos', playerId);
      return;
    }
    if (_remotePhotoNames[playerId] == name) return;
    final bytes = await PhotoStore.read(name);
    if (bytes == null) return;
    if (bytes.length > maxPhotoBytes) {
      debugPrint('photo $name too large to sync (${bytes.length} bytes)');
      return;
    }
    _remotePhotoNames[playerId] = name;
    await remote.set('photos', playerId, {'name': name, 'data': base64Encode(bytes)});
  }

  void _pushCrew() {
    final json = store.settings.crewJson();
    final encoded = jsonEncode(json);
    if (encoded == _lastCrewJson) return; // e.g. only a device setting changed
    _lastCrewJson = encoded;
    final settings = Map<String, dynamic>.of(json)..remove('crewName');
    remote.updateCrew({'name': json['crewName'], 'settings': settings}).catchError(_fail);
  }

  // ------------------------------------------------------------- incoming

  void _onRemote(String collection, RemoteBatch batch) {
    if (_disposed) return;
    _fromCache[collection] = batch.fromCache;
    if (_fromCache.length == collections.length && status.value != SyncStatus.error) {
      status.value = _fromCache.values.any((c) => c) ? SyncStatus.offline : SyncStatus.live;
    }
    if (collection == 'photos') {
      _applyPhotos(batch.docs);
      return;
    }
    final kind = switch (collection) {
      'players' => ChangeKind.player,
      'gameDays' => ChangeKind.gameDay,
      'teams' => ChangeKind.team,
      _ => ChangeKind.game,
    };
    store.batch(() {
      for (final d in batch.docs) {
        // Our own unconfirmed write, or a doc we've changed since: keep ours.
        if (d.pendingWrite || _isDirty(StoreChange(kind, d.id).key)) continue;
        try {
          _apply(kind, d);
        } catch (e) {
          debugPrint('skipping unreadable $collection/${d.id}: $e');
        }
      }
    });
  }

  void _apply(ChangeKind kind, RemoteDoc d) {
    final data = d.data;
    switch (kind) {
      case ChangeKind.player:
        data == null ? store.remoteDeletePlayer(d.id) : store.remotePutPlayer(Player.fromJson(data));
      case ChangeKind.gameDay:
        data == null ? store.remoteDeleteGameDay(d.id) : store.remotePutGameDay(GameDay.fromJson(data));
      case ChangeKind.game:
        if (data == null) {
          store.remoteDeleteGame(d.id);
        } else {
          final events = [
            for (final e in (data['events'] as List?) ?? const []) GameEvent.fromJson((e as Map).cast<String, dynamic>()),
          ];
          store.remotePutGame(Game.fromJson(data), events);
        }
      case ChangeKind.team:
        data == null ? store.remoteDeleteTeam(d.id) : store.remotePutTeam(Team.fromJson(data));
      case ChangeKind.settings:
        break;
    }
  }

  void _applyPhotos(List<RemoteDoc> docs) {
    for (final d in docs) {
      final data = d.data;
      if (data == null) {
        _remotePhotoNames.remove(d.id);
        continue;
      }
      final name = data['name'] as String?;
      final encoded = data['data'] as String?;
      if (name == null || encoded == null) continue;
      _remotePhotoNames[d.id] = name;
      if (!PhotoStore.has(name)) unawaited(PhotoStore.write(name, base64Decode(encoded)));
    }
  }

  void _onCrew(Map<String, dynamic>? data) {
    if (_disposed || data == null) return;
    if (_crewTimer?.isActive ?? false) return; // our own change is about to go up
    final incoming = <String, dynamic>{
      ...((data['settings'] as Map?)?.cast<String, dynamic>() ?? const {}),
      if (data['name'] is String) 'crewName': data['name'],
    };
    // Normalize through AppSettings so key order can't fake a difference.
    final normalized = jsonEncode((AppSettings()..applyCrewJson(incoming)).crewJson());
    _lastCrewJson = normalized;
    if (normalized != jsonEncode(store.settings.crewJson())) store.remoteCrewSettings(incoming);
  }

  void _fail(Object e) {
    debugPrint('cloud sync: $e');
    lastError = '$e';
    if (!_disposed) status.value = SyncStatus.error;
  }
}
