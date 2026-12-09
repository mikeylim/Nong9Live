import 'dart:async';
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';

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
  CrewMember({required this.uid, required this.name, this.email, required this.role});
  final String uid;
  final String name;
  final String? email;
  final CrewRole role;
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

  static Future<CloudService> init() async {
    try {
      await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
      // Offline cache everywhere, so scorekeeping works with no signal in the gym.
      FirebaseFirestore.instance.settings =
          const Settings(persistenceEnabled: true, cacheSizeBytes: Settings.CACHE_SIZE_UNLIMITED);
      final service = CloudService._(true);
      service._authSub = FirebaseAuth.instance.authStateChanges().listen((_) => service.notifyListeners());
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

  /// The web address of the hosted app (for invite links).
  String get webUrl => 'https://${Firebase.app().options.projectId}.web.app';

  // ---------------------------------------------------------------- auth

  Future<void> signInWithGoogle() async {
    final provider = GoogleAuthProvider()..setCustomParameters({'prompt': 'select_account'});
    if (kIsWeb) {
      await _auth.signInWithPopup(provider);
    } else {
      await _auth.signInWithProvider(provider);
    }
  }

  Future<void> signInWithEmail(String email, String password) =>
      _auth.signInWithEmailAndPassword(email: email.trim(), password: password);

  Future<void> createAccount(String name, String email, String password) async {
    final cred = await _auth.createUserWithEmailAndPassword(email: email.trim(), password: password);
    await cred.user?.updateDisplayName(name.trim());
    await cred.user?.reload();
    notifyListeners();
  }

  Future<void> sendPasswordReset(String email) => _auth.sendPasswordResetEmail(email: email.trim());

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

  Future<CrewRef> joinCrew(String rawCode) async {
    final code = rawCode.trim().toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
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
        'name': displayName,
        'email': u.email,
        'role': CrewRole.member.name,
        'code': code, // checked by the security rules
        'joinedAt': FieldValue.serverTimestamp(),
      });
    }
    await _userDoc(u.uid).set({
      'crews': {crewId: crewName},
    }, SetOptions(merge: true));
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
      .map((snap) => [
            for (final d in snap.docs)
              CrewMember(
                uid: d.id,
                name: d.data()['name'] as String? ?? 'Player',
                email: d.data()['email'] as String?,
                role: CrewRole.parse(d.data()['role']) ?? CrewRole.member,
              ),
          ]..sort((a, b) {
              final r = a.role.index.compareTo(b.role.index);
              return r != 0 ? r : a.name.toLowerCase().compareTo(b.name.toLowerCase());
            }));

  Future<void> setRole(String crewId, String uid, CrewRole role) =>
      _member(crewId, uid).update({'role': role.name});

  Future<void> removeMember(String crewId, String uid) => _member(crewId, uid).delete();
}
