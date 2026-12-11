// End-to-end check against the REAL Firebase project (not the emulator).
// It makes throwaway accounts, exercises the crew flows, then deletes them.
//
//   flutter test integration_test/cloud_e2e_test.dart -d <android device>
//
// Leaves one empty, member-less crew document behind (the rules don't let
// anyone delete a crew); it's invisible in the app.
import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce_flutter/hive_flutter.dart';
import 'package:integration_test/integration_test.dart';
import 'package:image/image.dart' as img;
import 'package:nong9live/cloud/checkins.dart';
import 'package:nong9live/cloud/cloud_service.dart';
import 'package:nong9live/cloud/cloud_sync.dart';
import 'package:nong9live/cloud/firestore_remote.dart';
import 'package:nong9live/data/app_store.dart';
import 'package:nong9live/data/photo_store.dart';
import 'package:nong9live/models/game.dart';
import 'package:nong9live/models/game_event.dart';
import 'package:nong9live/models/player.dart';

Future<void> waitUntil(String what, FutureOr<bool> Function() ok, {int seconds = 40}) async {
  final end = DateTime.now().add(Duration(seconds: seconds));
  while (!await ok()) {
    if (DateTime.now().isAfter(end)) throw TimeoutException('Timed out waiting for: $what');
    await Future<void>.delayed(const Duration(milliseconds: 300));
  }
}

void step(String s) => debugPrint('E2E ✔ $s');

/// Like the app: only sign out once the cloud has everything.
Future<void> signOutSafely(CloudService cloud) async {
  expect(await cloud.waitForPendingWrites(), isTrue, reason: 'all writes acknowledged before sign-out');
  await cloud.signOut();
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('real Firebase: admin, shared scorer login, guest', (tester) async {
    await Hive.initFlutter('nong9live_e2e');
    await PhotoStore.init();
    final cloud = await CloudService.init();
    expect(cloud.available, isTrue, reason: 'Firebase should start');
    final auth = FirebaseAuth.instance;
    final db = FirebaseFirestore.instance;
    if (auth.currentUser != null) await auth.signOut();

    Future<Map<String, dynamic>?> server(String path) async =>
        (await db.doc(path).get(const GetOptions(source: Source.server))).data();

    final r = DateTime.now().millisecondsSinceEpoch % 1000000;
    final adminLogin = 'e2eadmin$r';
    final scorerLogin = 'e2escore$r';
    const adminPw = 'admin-pass-1', pw1 = 'first-pass-1', pw2 = 'second-pass-2';

    // 1. Admin: username account, new crew.
    await cloud.createAccount('E2E Admin', adminLogin, adminPw);
    final adminUid = auth.currentUser!.uid;
    expect(cloud.login, adminLogin);
    final crew = await cloud.createCrew('E2E Test $r');
    final code = (await cloud.inviteCode(crew.id))!;
    expect((await server('crews/${crew.id}/members/$adminUid'))?['role'], 'admin');
    expect((await server('invites/$code'))?['crewId'], crew.id);
    step('admin account + crew + invite code');

    // 2. Admin makes a shared scorekeeper login without being signed out.
    await cloud.createSharedLogin(
      crew: crew,
      name: 'Scorekeepers',
      username: scorerLogin,
      password: pw1,
      role: CrewRole.scorer,
    );
    expect(auth.currentUser?.uid, adminUid, reason: 'admin stays signed in');
    final members = await db.collection('crews/${crew.id}/members').get(const GetOptions(source: Source.server));
    expect(members.docs, hasLength(2));
    final scorerUid = members.docs.firstWhere((d) => d.id != adminUid).id;
    expect(members.docs.firstWhere((d) => d.id == scorerUid).data()['role'], 'scorer');
    step('shared login created with the Scorekeeper role; admin still signed in');

    // 3. Admin scores through CloudSync; it lands on the server.
    final adminStore = await AppStore.open(inMemory: true, namespace: 'e2e_admin');
    adminStore.setCanEdit(true);
    final adminSync = CloudSync(store: adminStore, remote: FirestoreRemote(db, crew.id))..start();
    final jay = Player(id: newId(), name: 'Jay');
    adminStore.savePlayer(jay);
    final day = adminStore.createGameDay(date: DateTime.now(), attendeeIds: [jay.id]);
    final game = adminStore.createGame(
      gameDayId: day.id,
      teams: [
        TeamSide(name: 'Black', colorValue: 0xFF000000, playerIds: [jay.id]),
        TeamSide(name: 'White', colorValue: 0xFFFFFFFF),
      ],
      rules: GameRules(),
    );
    GameEvent shot(EventType type) => GameEvent(
          id: newId(),
          gameId: game.id,
          team: 0,
          playerId: jay.id,
          type: type,
          points: game.rules.pointsFor(type),
          at: DateTime.now(),
        );
    adminStore.addEvent(shot(EventType.outsideMade));
    expect(await adminSync.settle(), isTrue, reason: 'cloud acknowledged the admin game');
    expect(((await server('crews/${crew.id}/games/${game.id}'))?['events'] as List).length, 1);
    expect((await server('crews/${crew.id}/players/${jay.id}'))?['name'], 'Jay');
    await waitUntil('admin sync live', () => adminSync.status.value == SyncStatus.live);
    await adminSync.dispose();
    step('admin game synced to the cloud (sync status: live)');

    // 3b. Check-in photo: shrunk, stripped, saved as a list entry + the photo.
    final checkins = CheckinService(FirestoreCheckins(db, crew.id));
    final photo = img.Image(width: 900, height: 1600);
    img.fill(photo, color: img.ColorRgb8(20, 20, 20));
    await checkins.add(
      gameDayId: day.id,
      playerId: jay.id,
      view: CheckinView.front,
      photo: img.encodeJpg(photo),
    );
    expect(await cloud.waitForPendingWrites(), isTrue);
    final checkinPath = 'crews/${crew.id}/checkinPhotos/${checkinId(day.id, jay.id, CheckinView.front)}';
    final stored = await server(checkinPath);
    final storedImg = img.decodeJpg(base64Decode(stored!['data'] as String))!;
    expect(storedImg.height, 1280);
    expect((await server('crews/${crew.id}/checkins/${checkinId(day.id, jay.id, CheckinView.front)}'))?['view'], 'front');
    step('check-in photo uploaded (shrunk to ${storedImg.width}x${storedImg.height})');

    // 4. Admin changes the shared password.
    await cloud.changeSharedPassword(username: scorerLogin, currentPassword: pw1, newPassword: pw2);
    expect(auth.currentUser?.uid, adminUid);
    step('shared password changed; admin still signed in');

    // 5. Scorekeeper: old password fails, new one works, sees the crew and scores.
    await signOutSafely(cloud);
    await expectLater(cloud.signIn(scorerLogin, pw1), throwsA(isA<FirebaseAuthException>()));
    await cloud.signIn(scorerLogin.toUpperCase(), pw2); // usernames ignore case
    expect(auth.currentUser?.uid, scorerUid);
    expect((await cloud.myCrews()).map((c) => c.id), contains(crew.id));
    expect(await cloud.watchMyRole(crew.id).first, CrewRole.scorer);
    final scorerStore = await AppStore.open(inMemory: true, namespace: 'e2e_scorer');
    scorerStore.setCanEdit(true);
    final scorerSync = CloudSync(store: scorerStore, remote: FirestoreRemote(db, crew.id))..start();
    await waitUntil('scorer sees the game', () => scorerStore.eventsFor(game.id).length == 1);
    expect(scorerStore.player(jay.id)?.name, 'Jay');
    scorerStore.addEvent(shot(EventType.ftMade));
    expect(await scorerSync.settle(), isTrue, reason: 'cloud acknowledged the scorer play');
    expect(((await server('crews/${crew.id}/games/${game.id}'))?['events'] as List).length, 2);
    await scorerSync.dispose();
    expect(await server(checkinPath), isNotNull, reason: 'scorekeepers can open check-in photos');
    step('scorekeeper: old password rejected, new one works, game synced down and a play synced up, sees check-ins');

    // 6. Guest: name + code only, sees everything, can't edit or start a crew.
    await signOutSafely(cloud);
    final joined = await cloud.joinAsGuest('Guest Kev', code);
    final guestUid = auth.currentUser!.uid;
    expect(cloud.isGuest, isTrue);
    expect(joined.id, crew.id);
    expect(await cloud.watchMyRole(crew.id).first, CrewRole.member);
    final guestMember = await server('crews/${crew.id}/members/$guestUid');
    expect(guestMember?['name'], 'Guest Kev');
    expect(guestMember?['guest'], true);
    // Admin and scorer already loaded this game on this device; the cache
    // reset on sign-in means the guest isn't refused because of that.
    final seen = await server('crews/${crew.id}/games/${game.id}');
    expect((seen?['events'] as List).length, 2);
    await expectLater(
      db.doc('crews/${crew.id}/players/${newId()}').set({'name': 'Sneaky'}),
      throwsA(isA<FirebaseException>()),
    );
    await expectLater(
      db.collection('crews').doc().set({'name': 'Guest crew', 'ownerUid': guestUid, 'settings': {}}),
      throwsA(isA<FirebaseException>()),
    );
    await expectLater(server(checkinPath), throwsA(isA<FirebaseException>()));
    await cloud.leaveCrew(crew.id);
    await auth.currentUser!.delete();
    step("guest joined with just a name, sees the game, can't edit, start a crew or see check-in photos");

    // 7. A wrong code doesn't leave a stray guest account signed in.
    await expectLater(cloud.joinAsGuest('Nobody', 'ZZZZZZ'), throwsA(isA<CrewException>()));
    expect(auth.currentUser, isNull);
    step('wrong invite code: clear error, no leftover guest account');

    // Clean up: scorekeeper, then admin (crew data, invite, membership, account).
    await cloud.signIn(scorerLogin, pw2);
    await cloud.leaveCrew(crew.id);
    await auth.currentUser!.delete();
    await cloud.signIn(adminLogin, adminPw);
    final base = 'crews/${crew.id}';
    expect(await checkins.cleanUp(now: DateTime.now().add(const Duration(days: 31))), 1);
    expect(await cloud.waitForPendingWrites(), isTrue);
    expect(await server(checkinPath), isNull, reason: '30-day clean-up removed the photo');
    await db.doc('$base/games/${game.id}').delete();
    await db.doc('$base/gameDays/${day.id}').delete();
    await db.doc('$base/players/${jay.id}').delete();
    await db.doc('invites/$code').delete();
    await db.doc('$base/private/invite').delete();
    await db.doc('$base/members/$adminUid').delete();
    await db.doc('users/$adminUid').delete();
    await auth.currentUser!.delete();
    step('cleaned up test accounts and data');
  });
}
