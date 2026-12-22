import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:hive_ce/hive.dart';

import '../data/app_store.dart';
import '../data/backup_service.dart';
import 'ai_jobs.dart';
import 'checkins.dart';
import 'cloud_service.dart';
import 'cloud_sync.dart';
import 'firestore_remote.dart';

enum SessionStage {
  /// Not signed in: sign in, or use the app on this phone only.
  welcome,

  /// Signed in: pick, create or join a crew.
  crews,

  /// A store is open (a crew's shared data, or this phone's own data).
  ready,
}

/// Which data the app is showing, and how it's kept in sync.
///
/// - Phone-only mode: the original on-device store, no account needed.
/// - Crew mode: the crew's cloud data, mirrored into an in-memory store.
///   Firestore's own offline cache is the local copy, so scoring keeps
///   working without signal and syncs when the connection comes back.
class Session extends ChangeNotifier with WidgetsBindingObserver {
  Session(this.cloud);

  final CloudService cloud;
  late final Box<String> _prefs;

  SessionStage stage = SessionStage.welcome;
  AppStore? store;
  CloudSync? sync;
  CrewRef? crew;
  CrewRole? role;

  /// Game-day photos for the AI (crew mode only; admins and scorekeepers).
  CheckinService? checkins;

  /// "Make stats with AI" requests for this crew (cloud crews only).
  AiJobBackend? aiJobs;

  /// Invite code from a link like `.../?join=ABC123` (web).
  String? pendingJoinCode;

  /// Set when the user was removed from the crew they were in.
  String? notice;

  /// True while a guest is being signed in and added to a crew, so the
  /// sign-in doesn't flash the crew list in between.
  bool _guestJoining = false;

  StreamSubscription<CrewRole?>? _roleSub;
  StreamSubscription<StoreChange>? _prefsSub;
  AppStore? _localStore;

  bool get isCrew => crew != null;
  bool get isAdmin => role == CrewRole.admin;

  /// The invite code in the page's address, unless it's the one this person already joined with: an iPhone's home
  /// screen icon opens the invite link every time.
  static String? inviteIn(Uri address, {String? joinedWith}) {
    final code = CloudService.cleanCode(address.queryParameters['join'] ?? '');
    return code.isEmpty || code == joinedWith ? null : code;
  }

  Future<void> start() async {
    _prefs = await Hive.openBox<String>('session');
    WidgetsBinding.instance.addObserver(this);
    if (kIsWeb) {
      pendingJoinCode = inviteIn(Uri.base, joinedWith: cloud.user == null ? null : _prefs.get('joinedWith'));
    }
    if (!cloud.available) return useLocal();
    cloud.addListener(_onAuthChanged);
    final mode = _prefs.get('mode');
    if (mode == 'local' && pendingJoinCode == null) return useLocal();
    if (cloud.user == null) {
      stage = SessionStage.welcome;
    } else {
      final id = _prefs.get('crewId');
      if (id != null && pendingJoinCode == null) {
        return openCrew(CrewRef(id, _prefs.get('crewName') ?? 'Crew'));
      }
      stage = SessionStage.crews;
    }
    notifyListeners();
  }

  void _onAuthChanged() {
    if (_guestJoining) return;
    if (cloud.user == null && (stage == SessionStage.crews || isCrew)) {
      unawaited(
        _close().then((_) {
          stage = SessionStage.welcome;
          notifyListeners();
        }),
      );
    } else if (cloud.user != null && stage == SessionStage.welcome) {
      stage = SessionStage.crews;
      unawaited(_prefs.put('mode', 'cloud'));
      notifyListeners();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.inactive) sync?.flush();
  }

  /// This phone's own data (works without an account).
  Future<AppStore> localStore() async => _localStore ??= await AppStore.open();

  Future<void> useLocal() async {
    await _close();
    store = await localStore();
    stage = SessionStage.ready;
    if (cloud.available) await _prefs.put('mode', 'local');
    notifyListeners();
  }

  /// From phone-only mode back to sign-in / crew picking.
  Future<void> goToCloud() async {
    await _close();
    await _prefs.put('mode', 'cloud');
    stage = cloud.user == null ? SessionStage.welcome : SessionStage.crews;
    notifyListeners();
  }

  /// Opens a crew. [seed] (a backup) is uploaded into it first, used when
  /// someone creates a crew from the data already on their phone.
  /// [joinedWith] is the invite code, if they just used one.
  Future<void> openCrew(CrewRef c, {Map<String, dynamic>? seed, String? joinedWith}) async {
    await _close();
    final s = await AppStore.open(inMemory: true, namespace: 'crew_${c.id}');
    s.setCanEdit(false); // until the role arrives
    final devicePrefs = _prefs.get('device');
    if (devicePrefs != null) {
      s.settings.applyDeviceJson((jsonDecode(devicePrefs) as Map).cast<String, dynamic>());
    }
    s.settings.crewName = c.name;
    final sy = CloudSync(store: s, remote: FirestoreRemote(FirebaseFirestore.instance, c.id))..start();

    _prefsSub = s.changes.where((ch) => ch.kind == ChangeKind.settings).listen((_) {
      _prefs.put('device', jsonEncode(s.settings.deviceJson()));
    });
    var sawRole = false;
    var cleanedUp = false;
    final ch = CheckinService(FirestoreCheckins(FirebaseFirestore.instance, c.id));
    _roleSub = cloud.watchMyRole(c.id).listen((r) {
      role = r;
      s.setCanEdit(r?.canEdit ?? false);
      if (r != null) sawRole = true;
      if ((r?.canEdit ?? false) && !cleanedUp) {
        cleanedUp = true; // once per opening: photos past their 30 days
        unawaited(ch.cleanUp().then((n) {
          if (n > 0) debugPrint('Deleted $n old check-in photos');
        }, onError: (Object e) => debugPrint('check-in clean-up: $e')));
      }
      if (r == null && sawRole) {
        // Removed from the crew while using it.
        notice = 'You are no longer a member of ${c.name}.';
        unawaited(cloud.forgetCrew(c.id));
        unawaited(_prefs.delete('joinedWith')); // the invite link may let them back in
        unawaited(switchCrew());
        return;
      }
      notifyListeners();
    }, onError: (Object e) => debugPrint('role: $e'));

    if (seed != null) {
      await BackupService.restore(s, seed);
      s.settings.crewName = c.name;
      s.saveSettings();
    }

    store = s;
    sync = sy;
    checkins = ch;
    aiJobs = FirestoreAiJobs(FirebaseFirestore.instance, c.id);
    crew = c;
    stage = SessionStage.ready;
    pendingJoinCode = null;
    await _prefs.put('mode', 'cloud');
    await _prefs.put('crewId', c.id);
    await _prefs.put('crewName', c.name);
    if (joinedWith != null) await _prefs.put('joinedWith', CloudService.cleanCode(joinedWith));
    notifyListeners();
  }

  /// Joins a crew with just a name (no account), then opens it.
  Future<void> joinAsGuest(String name, String code) async {
    _guestJoining = true;
    try {
      final crew = await cloud.joinAsGuest(name, code);
      _guestJoining = false;
      await openCrew(crew, joinedWith: code);
    } finally {
      _guestJoining = false;
    }
  }

  /// Back to the crew list (stays signed in).
  Future<void> switchCrew() async {
    await _close();
    await _prefs.delete('crewId');
    stage = cloud.user == null ? SessionStage.welcome : SessionStage.crews;
    notifyListeners();
  }

  /// Signs out once everything has reached the cloud. Returns false (and
  /// stays signed in) if it hasn't, e.g. no signal; [force] signs out anyway.
  /// Unsent changes then wait on this device for the same person to sign in
  /// again here.
  Future<bool> signOut({bool force = false}) async {
    if (!force) {
      final synced = await (sync?.settle() ?? Future.value(true)) && await cloud.waitForPendingWrites();
      if (!synced) return false;
    }
    await _close();
    await _prefs.delete('crewId');
    await _prefs.delete('joinedWith');
    await cloud.signOut();
    stage = SessionStage.welcome;
    notifyListeners();
    return true;
  }

  Future<void> _close() async {
    await _roleSub?.cancel();
    _roleSub = null;
    await _prefsSub?.cancel();
    _prefsSub = null;
    final oldSync = sync;
    sync = null;
    checkins = null;
    aiJobs = null;
    crew = null;
    role = null;
    // The old store isn't disposed: widgets may still be detaching from it
    // during this frame, and switching crews is rare.
    store = null;
    await oldSync?.dispose();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    cloud.removeListener(_onAuthChanged);
    super.dispose();
  }
}
