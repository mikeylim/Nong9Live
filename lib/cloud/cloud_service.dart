import 'dart:async';
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:hive_ce/hive.dart';

import '../firebase_options.dart';

/// A crew this user belongs to.
@immutable
class CrewRef {
  const CrewRef(this.id, this.name);
  final String id;
  final String name;
}

enum CrewRole {
  admin('Admin', 'Runs the crew: invites, roles, everything'),
  scorer('Scorekeeper', 'Creates runs and games, keeps score, edits players'),
  member('Member', 'Sees everything, live scores included');

  const CrewRole(this.label, this.description);
  final String label;
  final String description;

  bool get canEdit => this != member;

  static CrewRole? parse(Object? s) => CrewRole.values.where((r) => r.name == s).firstOrNull;
}

class CrewMember {
  CrewMember({required this.uid, required this.name, this.email, required this.role, this.guest = false});
  final String uid;
  final String name;
  final String? email;
  final CrewRole role;

  /// Joined with just a name (no account).
  final bool guest;

  /// Set for username logins (often shared, like `scorer`).
  String? get username => CloudService.usernameOf(email);

  /// How they sign in, for the members list.
  String get loginLabel {
    if (guest) return 'Guest';
    final u = username;
    if (u != null) return 'Username: $u';
    return email ?? '';
  }
}

class CrewException implements Exception {
  const CrewException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Sign-in and crew membership (Firebase Auth + Firestore).
///
/// Data layout:
/// - `users/{uid}`: `{crews: {crewId: crewName}}`, the crews this user is in
/// - `crews/{crewId}`: name, owner, crew-wide settings
/// - `crews/{crewId}/members/{uid}`: name, email, role
/// - `crews/{crewId}/private/invite`: the current invite code (admins only)
/// - `invites/{code}`: `{crewId, crewName}`, looked up when someone joins
class CloudService extends ChangeNotifier {
  CloudService._(this.available);

  /// False when Firebase isn't configured (or can't start): phone-only mode.
  final bool available;
  StreamSubscription<User?>? _authSub;
  Box<String>? _prefs;

  static Future<CloudService> init() async {
    try {
      await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
      // Phones keep an offline copy, so scorekeeping works with no signal in
      // the gym. The website keeps it in memory only: its cache can't be
      // wiped between users (see _prepareCacheFor).
      FirebaseFirestore.instance.settings = const Settings(
        persistenceEnabled: !kIsWeb,
        cacheSizeBytes: Settings.CACHE_SIZE_UNLIMITED,
      );
      final service = CloudService._(true);
      service._prefs = await Hive.openBox<String>('session');
      final current = FirebaseAuth.instance.currentUser;
      if (current != null) await service._prepareCacheFor(current.uid);
      service._authSub = FirebaseAuth.instance.authStateChanges().listen((u) {
        if (u == null) return service.notifyListeners();
        service._prepareCacheFor(u.uid).whenComplete(service.notifyListeners);
      });
      return service;
    } catch (e) {
      debugPrint('Cloud off (phone-only mode): $e');
      return CloudService._(false);
    }
  }

  /// For tests and builds without Firebase.
  factory CloudService.disabled() => CloudService._(false);

  @override
  void dispose() {
    _authSub?.cancel();
    super.dispose();
  }

  FirebaseAuth get _auth => FirebaseAuth.instance;
  FirebaseFirestore get _db => FirebaseFirestore.instance;

  User? get user => available ? _auth.currentUser : null;

  String get displayName {
    final u = user;
    if (u == null) return 'Player';
    final n = u.displayName?.trim();
    if (n != null && n.isNotEmpty) return n;
    return u.email?.split('@').first ?? 'Player';
  }

  /// Joined a crew with just a name; there's no password to get back in.
  bool get isGuest => user?.isAnonymous ?? false;

  /// The web address of the hosted app (for invite links).
  String get webUrl => 'https://${Firebase.app().options.projectId}.web.app';

  // ----------------------------------------------------------- usernames
  //
  // Firebase signs people in with an email address, so a username like
  // `scorer` becomes `scorer@<usernameDomain>` behind the scenes. Nothing is
  // ever sent to these addresses (password reset is blocked for them).

  static const usernameDomain = 'nong9-live.web.app';
  static final _usernamePattern = RegExp(r'^[a-z0-9][a-z0-9._-]{2,19}$');

  /// The sign-in address for what someone typed: an email as is, or a
  /// username mapped to its hidden address. Throws if it's neither.
  static String loginEmail(String input) {
    final s = input.trim();
    if (s.contains('@')) return s;
    final u = s.toLowerCase();
    if (!_usernamePattern.hasMatch(u)) {
      throw const CrewException(
        'Usernames are 3 to 20 letters or numbers (dots, dashes and underscores are fine too). No spaces.',
      );
    }
    return '$u@$usernameDomain';
  }

  /// The username behind a hidden address, or null for real emails.
  static String? usernameOf(String? email) {
    if (email == null || !email.endsWith('@$usernameDomain')) return null;
    return email.substring(0, email.length - usernameDomain.length - 1);
  }

  /// What the signed-in person uses to log in (username or email).
  String? get login {
    final e = user?.email;
    return usernameOf(e) ?? e;
  }

  // -------------------------------------------------------- local cache
  //
  // Firestore's on-device cache remembers queries along with the moment they
  // were last answered, and resumes them from there, even for the next person
  // who signs in. The server then checks the new person against that old
  // moment, before they had joined, and says "permission denied". So when a
  // different person signs in on this device (or someone joins a crew), the
  // cache starts over. Nothing unsent is lost: sign-out waits for it first.

  Future<void> _cacheLock = Future<void>.value();

  Future<void> _prepareCacheFor(String uid) {
    final next = _cacheLock.then((_) async {
      final owner = _prefs?.get('cacheOwner');
      if (owner == uid) return;
      if (owner != null) await _clearLocalCache();
      await _prefs?.put('cacheOwner', uid);
    });
    _cacheLock = next.catchError((Object _) {});
    return next;
  }

  Future<void> _clearLocalCache() async {
    if (kIsWeb) return; // memory-only there
    try {
      await _db.terminate();
      await _db.clearPersistence();
    } catch (e) {
      debugPrint('Could not clear the local cache: $e');
    }
  }

  /// True once everything this person wrote on this device has reached the
  /// cloud; false if it hasn't within [timeout] (e.g. no signal).
  Future<bool> waitForPendingWrites({Duration timeout = const Duration(seconds: 8)}) async {
    try {
      await _db.waitForPendingWrites().timeout(timeout);
      return true;
    } catch (_) {
      return false;
    }
  }

  // ---------------------------------------------------------------- auth

  Future<void> signInWithGoogle() async {
    final provider = GoogleAuthProvider()..setCustomParameters({'prompt': 'select_account'});
    final cred = kIsWeb ? await _auth.signInWithPopup(provider) : await _auth.signInWithProvider(provider);
    await _prepareCacheFor(cred.user!.uid);
  }

  /// [login] is a username or an email.
  Future<void> signIn(String login, String password) async {
    final cred = await _auth.signInWithEmailAndPassword(email: loginEmail(login), password: password);
    await _prepareCacheFor(cred.user!.uid);
  }

  /// [login] is a username or an email.
  Future<void> createAccount(String name, String login, String password) async {
    final cred = await _auth.createUserWithEmailAndPassword(email: loginEmail(login), password: password);
    await _prepareCacheFor(cred.user!.uid);
    await cred.user?.updateDisplayName(name.trim());
    await cred.user?.reload();
    notifyListeners();
  }

  Future<void> sendPasswordReset(String login) async {
    final email = loginEmail(login);
    if (usernameOf(email) != null) {
      throw const CrewException(
        "Usernames don't have an email for a reset link. Ask your crew's admin: "
        'they can change the password under Members.',
      );
    }
    await _auth.sendPasswordResetEmail(email: email);
  }

  /// Joins a crew with just a name: no email, no password. The guest
  /// account lives on this device; if it's lost, the invite link gets them
  /// back in (as a new guest).
  Future<CrewRef> joinAsGuest(String name, String code) async {
    final cred = await _auth.signInAnonymously();
    final u = cred.user!;
    await _prepareCacheFor(u.uid);
    try {
      await u.updateDisplayName(name.trim());
      await u.reload();
      return await joinCrew(code, name: name.trim(), guest: true);
    } catch (_) {
      // Wrong code or no signal: don't leave an empty guest account behind.
      try {
        await _auth.currentUser?.delete();
      } catch (_) {
        await _auth.signOut();
      }
      rethrow;
    }
  }

  Future<void> signOut() => _auth.signOut();

  // --------------------------------------------------------------- crews

  DocumentReference<Map<String, dynamic>> _userDoc(String uid) => _db.collection('users').doc(uid);
  DocumentReference<Map<String, dynamic>> _member(String crewId, String uid) =>
      _db.collection('crews').doc(crewId).collection('members').doc(uid);
  DocumentReference<Map<String, dynamic>> _invite(String crewId) =>
      _db.collection('crews').doc(crewId).collection('private').doc('invite');

  Future<List<CrewRef>> myCrews() async {
    final u = user;
    if (u == null) return const [];
    final snap = await _userDoc(u.uid).get();
    final crews = (snap.data()?['crews'] as Map?)?.cast<String, dynamic>() ?? const {};
    return [for (final e in crews.entries) CrewRef(e.key, '${e.value}')]..sort((a, b) => a.name.compareTo(b.name));
  }

  Future<CrewRef> createCrew(String name) async {
    final u = user!;
    final crew = _db.collection('crews').doc();
    await crew.set({'name': name, 'ownerUid': u.uid, 'createdAt': FieldValue.serverTimestamp(), 'settings': {}});
    await _member(crew.id, u.uid).set({
      'uid': u.uid,
      'name': displayName,
      'email': u.email,
      'role': CrewRole.admin.name,
      'joinedAt': FieldValue.serverTimestamp(),
    });
    await _writeInvite(crew.id, name);
    await _userDoc(u.uid).set({
      'crews': {crew.id: name},
    }, SetOptions(merge: true));
    return CrewRef(crew.id, name);
  }

  static const _codeChars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'; // no 0/O, 1/I
  final _rng = Random.secure();
  String _newCode() => List.generate(6, (_) => _codeChars[_rng.nextInt(_codeChars.length)]).join();

  Future<String> _writeInvite(String crewId, String crewName, {String? replacing}) async {
    final code = _newCode();
    await _invite(crewId).set({'code': code});
    await _db.collection('invites').doc(code).set({'crewId': crewId, 'crewName': crewName});
    if (replacing != null) await _db.collection('invites').doc(replacing).delete();
    return code;
  }

  /// The current invite code (admins only).
  Future<String?> inviteCode(String crewId) async => (await _invite(crewId).get()).data()?['code'] as String?;

  /// Makes a new code; the old one stops working.
  Future<String> resetInvite(String crewId, String crewName) async =>
      _writeInvite(crewId, crewName, replacing: await inviteCode(crewId));

  String inviteLink(String code) => '$webUrl/?join=$code';

  static String cleanCode(String raw) => raw.trim().toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');

  Future<CrewRef> joinCrew(String rawCode, {String? name, bool guest = false}) async {
    final code = cleanCode(rawCode);
    final u = user!;
    final invite = await _db.collection('invites').doc(code).get();
    if (!invite.exists) {
      throw const CrewException("That invite code doesn't work. Ask your crew's admin for the current one.");
    }
    final crewId = invite.data()!['crewId'] as String;
    final crewName = invite.data()!['crewName'] as String? ?? 'Crew';
    var alreadyMember = false;
    try {
      alreadyMember = (await _member(crewId, u.uid).get()).exists;
    } on FirebaseException {
      alreadyMember = false; // can't read it yet = not a member
    }
    if (!alreadyMember) {
      await _member(crewId, u.uid).set({
        'uid': u.uid,
        'name': name ?? displayName,
        'email': u.email,
        'role': CrewRole.member.name,
        'code': code, // checked by the security rules
        if (guest) 'guest': true,
        'joinedAt': FieldValue.serverTimestamp(),
      });
    }
    await _userDoc(u.uid).set({
      'crews': {crewId: crewName},
    }, SetOptions(merge: true));
    // Rejoining: older cached queries for this crew predate the membership.
    if (!alreadyMember && await waitForPendingWrites(timeout: const Duration(seconds: 3))) {
      await _clearLocalCache();
    }
    return CrewRef(crewId, crewName);
  }

  Future<void> leaveCrew(String crewId) async {
    final u = user!;
    await _member(crewId, u.uid).delete();
    await forgetCrew(crewId);
  }

  /// Removes a crew from this user's list (e.g. after being removed from it).
  Future<void> forgetCrew(String crewId) async {
    final u = user;
    if (u == null) return;
    await _userDoc(u.uid).set({
      'crews': {crewId: FieldValue.delete()},
    }, SetOptions(merge: true));
  }

  /// This user's role in a crew; null if they're not (or no longer) in it.
  Stream<CrewRole?> watchMyRole(String crewId) =>
      _member(crewId, user!.uid).snapshots().map((s) => CrewRole.parse(s.data()?['role']));

  Stream<List<CrewMember>> members(String crewId) => _db
      .collection('crews')
      .doc(crewId)
      .collection('members')
      .snapshots()
      .map(
        (snap) =>
            [
              for (final d in snap.docs)
                CrewMember(
                  uid: d.id,
                  name: d.data()['name'] as String? ?? 'Player',
                  email: d.data()['email'] as String?,
                  role: CrewRole.parse(d.data()['role']) ?? CrewRole.member,
                  guest: d.data()['guest'] == true,
                ),
            ]..sort((a, b) {
              final r = a.role.index.compareTo(b.role.index);
              return r != 0 ? r : a.name.toLowerCase().compareTo(b.name.toLowerCase());
            }),
      );

  Future<void> setRole(String crewId, String uid, CrewRole role) => _member(crewId, uid).update({'role': role.name});

  Future<void> removeMember(String crewId, String uid) => _member(crewId, uid).delete();

  // ------------------------------------------------------- shared logins
  //
  // An admin can make a username login (e.g. `scorer`) that several people
  // share. It's created through a second Firebase app instance so the admin
  // stays signed in as themselves.

  static const _helperAppName = 'nong9-shared-login';

  Future<T> _asOtherUser<T>(Future<T> Function(FirebaseAuth auth, FirebaseFirestore db) action) async {
    // One helper app, kept for the whole session. Deleting it afterwards
    // breaks the main app's Firestore on Android ("FirebaseApp was deleted").
    var app = Firebase.apps.where((a) => a.name == _helperAppName).firstOrNull;
    if (app == null) {
      app = await Firebase.initializeApp(name: _helperAppName, options: Firebase.app().options);
      FirebaseFirestore.instanceFor(app: app).settings = const Settings(persistenceEnabled: false);
    }
    final auth = FirebaseAuth.instanceFor(app: app);
    try {
      return await action(auth, FirebaseFirestore.instanceFor(app: app));
    } finally {
      try {
        await auth.signOut();
      } catch (_) {}
    }
  }

  /// Creates a username login and adds it to the crew with [role].
  Future<void> createSharedLogin({
    required CrewRef crew,
    required String name,
    required String username,
    required String password,
    required CrewRole role,
  }) async {
    final email = loginEmail(username);
    if (usernameOf(email) == null) {
      throw const CrewException('Pick a username (no @). People type it to sign in.');
    }
    final code = await inviteCode(crew.id);
    if (code == null) throw const CrewException('This crew has no invite code. Make one under Invite people.');
    final uid = await _asOtherUser((auth, db) async {
      final cred = await auth.createUserWithEmailAndPassword(email: email, password: password);
      final u = cred.user!;
      await u.updateDisplayName(name.trim());
      // The new login joins like anyone else (the rules check the code)...
      await db.collection('crews').doc(crew.id).collection('members').doc(u.uid).set({
        'uid': u.uid,
        'name': name.trim(),
        'email': email,
        'role': CrewRole.member.name,
        'code': code,
        'shared': true,
        'joinedAt': FieldValue.serverTimestamp(),
      });
      await db.collection('users').doc(u.uid).set({
        'crews': {crew.id: crew.name},
      }, SetOptions(merge: true));
      return u.uid;
    });
    // ...then the admin gives it its role.
    if (role != CrewRole.member) await setRole(crew.id, uid, role);
  }

  /// Changes a username login's password. Everyone signed in with the old
  /// one is signed out within the hour.
  Future<void> changeSharedPassword({
    required String username,
    required String currentPassword,
    required String newPassword,
  }) => _asOtherUser((auth, _) async {
    final cred = await auth.signInWithEmailAndPassword(email: loginEmail(username), password: currentPassword);
    await cred.user!.updatePassword(newPassword);
  });
}
