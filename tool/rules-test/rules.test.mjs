// Security rules tests, run against the local Firestore emulator:
//   cd tool/rules-test && npm install && npm test
import { readFileSync } from 'node:fs';
import { after, before, beforeEach, describe, test } from 'node:test';

import { assertFails, assertSucceeds, initializeTestEnvironment } from '@firebase/rules-unit-testing';
import { deleteDoc, doc, getDoc, getDocs, collection, setDoc, updateDoc } from 'firebase/firestore';

let env;
const CREW = 'crew1';
const CODE = 'ABC234';

before(async () => {
  env = await initializeTestEnvironment({
    projectId: 'demo-nong9live',
    firestore: { rules: readFileSync(new URL('../../firestore.rules', import.meta.url), 'utf8') },
  });
});

after(() => env.cleanup());

/** A crew owned by "owner", with "scorer" and "member" already in it. */
beforeEach(async () => {
  await env.clearFirestore();
  await env.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await setDoc(doc(db, 'crews', CREW), { name: 'Tuesday Hoops', ownerUid: 'owner', settings: {} });
    await setDoc(doc(db, `crews/${CREW}/members/owner`), { uid: 'owner', role: 'admin' });
    await setDoc(doc(db, `crews/${CREW}/members/scorer`), { uid: 'scorer', role: 'scorer' });
    await setDoc(doc(db, `crews/${CREW}/members/member`), { uid: 'member', role: 'member' });
    await setDoc(doc(db, `crews/${CREW}/private/invite`), { code: CODE });
    await setDoc(doc(db, 'invites', CODE), { crewId: CREW, crewName: 'Tuesday Hoops' });
    await setDoc(doc(db, `crews/${CREW}/players/p1`), { id: 'p1', name: 'Jay' });
  });
});

const as = (uid) => env.authenticatedContext(uid).firestore();
const anon = () => env.unauthenticatedContext().firestore();
/** Signed in with just a name (Firebase anonymous auth). */
const guest = (uid) => env.authenticatedContext(uid, { firebase: { sign_in_provider: 'anonymous', identities: {} } }).firestore();

describe('reading crew data', () => {
  test('members can read players, games and the crew', async () => {
    await assertSucceeds(getDoc(doc(as('member'), `crews/${CREW}/players/p1`)));
    await assertSucceeds(getDocs(collection(as('member'), `crews/${CREW}/games`)));
    await assertSucceeds(getDoc(doc(as('member'), 'crews', CREW)));
  });

  test('strangers and signed-out visitors cannot', async () => {
    await assertFails(getDoc(doc(as('stranger'), `crews/${CREW}/players/p1`)));
    await assertFails(getDocs(collection(as('stranger'), `crews/${CREW}/players`)));
    await assertFails(getDoc(doc(anon(), `crews/${CREW}/players/p1`)));
  });
});

describe('writing crew data', () => {
  test('scorekeepers and admins can write; members cannot', async () => {
    await assertSucceeds(setDoc(doc(as('scorer'), `crews/${CREW}/games/g1`), { status: 'live', events: [] }));
    await assertSucceeds(setDoc(doc(as('owner'), `crews/${CREW}/players/p2`), { name: 'Danny' }));
    await assertFails(setDoc(doc(as('member'), `crews/${CREW}/players/p3`), { name: 'Sneaky' }));
    await assertFails(deleteDoc(doc(as('member'), `crews/${CREW}/players/p1`)));
  });

  test('scorekeepers can change crew settings but not the owner', async () => {
    await assertSucceeds(updateDoc(doc(as('scorer'), 'crews', CREW), { settings: { minGamesForLeaders: 5 } }));
    await assertFails(updateDoc(doc(as('scorer'), 'crews', CREW), { ownerUid: 'scorer' }));
    await assertFails(updateDoc(doc(as('member'), 'crews', CREW), { name: 'Hacked' }));
  });
});

describe('set teams', () => {
  test('everyone in the crew sees teams; only scorekeepers and admins change them', async () => {
    await assertSucceeds(setDoc(doc(as('scorer'), `crews/${CREW}/teams/t1`), { id: 't1', name: 'Black', playerIds: ['p1'] }));
    await assertSucceeds(getDocs(collection(as('member'), `crews/${CREW}/teams`)));
    await assertFails(setDoc(doc(as('member'), `crews/${CREW}/teams/t2`), { name: 'Sneaky' }));
    await assertFails(getDocs(collection(as('stranger'), `crews/${CREW}/teams`)));
    await assertSucceeds(deleteDoc(doc(as('owner'), `crews/${CREW}/teams/t1`)));
  });
});

describe('AI jobs', () => {
  test('scorekeepers ask for AI stats and the worker (a scorekeeper login) moves them along; members watch', async () => {
    const job = { gameId: 'g1', videoId: 'v1', state: 'queued', step: 'roster' };
    await assertSucceeds(setDoc(doc(as('scorer'), `crews/${CREW}/aiJobs/g1`), job));
    await assertSucceeds(getDoc(doc(as('member'), `crews/${CREW}/aiJobs/g1`)));
    await assertSucceeds(updateDoc(doc(as('scorer'), `crews/${CREW}/aiJobs/g1`), { state: 'running', step: 'plays' }));
    await assertFails(setDoc(doc(as('scorer'), `crews/${CREW}/aiJobs/g2`), { ...job, gameId: 'g2', state: 'done' }));
    await assertFails(setDoc(doc(as('member'), `crews/${CREW}/aiJobs/g2`), { ...job, gameId: 'g2' }));
    await assertFails(updateDoc(doc(as('member'), `crews/${CREW}/aiJobs/g1`), { state: 'done' }));
    await assertFails(setDoc(doc(as('scorer'), `crews/${CREW}/aiJobs/g3`), { ...job, gameId: 'other' }));
    await assertFails(getDoc(doc(as('stranger'), `crews/${CREW}/aiJobs/g1`)));
  });
});

describe('joining with an invite', () => {
  test('anyone signed in can look up a code, but not list codes', async () => {
    await assertSucceeds(getDoc(doc(as('newbie'), 'invites', CODE)));
    await assertFails(getDocs(collection(as('newbie'), 'invites')));
    await assertFails(getDoc(doc(anon(), 'invites', CODE)));
  });

  test('the right code lets you join as a member', async () => {
    await assertSucceeds(
      setDoc(doc(as('newbie'), `crews/${CREW}/members/newbie`), { uid: 'newbie', role: 'member', code: CODE }),
    );
    await assertSucceeds(getDoc(doc(as('newbie'), `crews/${CREW}/players/p1`)));
  });

  test('a wrong code, joining as admin, or adding someone else all fail', async () => {
    await assertFails(
      setDoc(doc(as('newbie'), `crews/${CREW}/members/newbie`), { uid: 'newbie', role: 'member', code: 'WRONG1' }),
    );
    await assertFails(
      setDoc(doc(as('newbie'), `crews/${CREW}/members/newbie`), { uid: 'newbie', role: 'admin', code: CODE }),
    );
    await assertFails(
      setDoc(doc(as('newbie'), `crews/${CREW}/members/friend`), { uid: 'friend', role: 'member', code: CODE }),
    );
  });

  test('guests (name only) join with the code and can watch, not edit', async () => {
    const db = guest('g1');
    await assertSucceeds(getDoc(doc(db, 'invites', CODE)));
    await assertSucceeds(
      setDoc(doc(db, `crews/${CREW}/members/g1`), { uid: 'g1', name: 'Kev', role: 'member', code: CODE, guest: true }),
    );
    await assertSucceeds(getDoc(doc(db, `crews/${CREW}/players/p1`)));
    await assertFails(setDoc(doc(db, `crews/${CREW}/players/p9`), { name: 'Nope' }));
    await assertFails(setDoc(doc(guest('g2'), `crews/${CREW}/members/g2`), { uid: 'g2', role: 'member', code: 'WRONG1' }));
  });

  test('only admins can see or change the invite code', async () => {
    await assertSucceeds(getDoc(doc(as('owner'), `crews/${CREW}/private/invite`)));
    await assertFails(getDoc(doc(as('scorer'), `crews/${CREW}/private/invite`)));
    await assertFails(getDoc(doc(as('member'), `crews/${CREW}/private/invite`)));
    await assertFails(setDoc(doc(as('scorer'), 'invites', 'NEW123'), { crewId: CREW, crewName: 'x' }));
    await assertSucceeds(setDoc(doc(as('owner'), 'invites', 'NEW123'), { crewId: CREW, crewName: 'x' }));
  });
});

describe('roles', () => {
  test('nobody promotes themselves; admins set roles', async () => {
    await assertFails(updateDoc(doc(as('member'), `crews/${CREW}/members/member`), { role: 'admin' }));
    await assertFails(updateDoc(doc(as('scorer'), `crews/${CREW}/members/member`), { role: 'scorer' }));
    await assertSucceeds(updateDoc(doc(as('owner'), `crews/${CREW}/members/member`), { role: 'scorer' }));
  });

  test('you can rename yourself and leave; admins can remove people', async () => {
    await assertSucceeds(updateDoc(doc(as('member'), `crews/${CREW}/members/member`), { name: 'New Name' }));
    await assertFails(deleteDoc(doc(as('member'), `crews/${CREW}/members/scorer`)));
    await assertSucceeds(deleteDoc(doc(as('owner'), `crews/${CREW}/members/scorer`)));
    await assertSucceeds(deleteDoc(doc(as('member'), `crews/${CREW}/members/member`)));
  });

  test('after being removed you can still see that you were removed', async () => {
    await env.withSecurityRulesDisabled((ctx) => deleteDoc(doc(ctx.firestore(), `crews/${CREW}/members/member`)));
    const snap = await assertSucceeds(getDoc(doc(as('member'), `crews/${CREW}/members/member`)));
    if (snap.exists()) throw new Error('should read as missing');
    await assertFails(getDoc(doc(as('member'), `crews/${CREW}/players/p1`)));
  });
});

describe('check-in photos', () => {
  const meta = { gameDayId: 'd1', playerId: 'p1', view: 'front', takenAt: '2026-12-15T19:00:00Z', thumb: 'abc' };
  test('scorekeepers and admins take and see them', async () => {
    await assertSucceeds(setDoc(doc(as('scorer'), `crews/${CREW}/checkins/d1_p1_front`), meta));
    await assertSucceeds(setDoc(doc(as('scorer'), `crews/${CREW}/checkinPhotos/d1_p1_front`), { data: 'xyz' }));
    await assertSucceeds(getDoc(doc(as('owner'), `crews/${CREW}/checkinPhotos/d1_p1_front`)));
    await assertSucceeds(deleteDoc(doc(as('owner'), `crews/${CREW}/checkins/d1_p1_front`)));
  });

  test('members and guests can neither see nor add them', async () => {
    await env.withSecurityRulesDisabled((ctx) => setDoc(doc(ctx.firestore(), `crews/${CREW}/checkinPhotos/x`), { data: 'xyz' }));
    await assertFails(getDoc(doc(as('member'), `crews/${CREW}/checkinPhotos/x`)));
    await assertFails(getDocs(collection(as('member'), `crews/${CREW}/checkins`)));
    await assertFails(setDoc(doc(as('member'), `crews/${CREW}/checkins/y`), meta));
    await assertFails(getDoc(doc(as('stranger'), `crews/${CREW}/checkinPhotos/x`)));
  });

  test('oversized photos are refused', async () => {
    await assertFails(setDoc(doc(as('scorer'), `crews/${CREW}/checkinPhotos/big`), { data: 'x'.repeat(900001) }));
    await assertFails(setDoc(doc(as('scorer'), `crews/${CREW}/checkins/big`), { ...meta, thumb: 'x'.repeat(60001) }));
  });
});

describe('creating a crew', () => {
  test('you can create a crew you own and make yourself its admin', async () => {
    const db = as('founder');
    await assertSucceeds(setDoc(doc(db, 'crews', 'crew2'), { name: 'New Crew', ownerUid: 'founder', settings: {} }));
    await assertSucceeds(setDoc(doc(db, 'crews/crew2/members/founder'), { uid: 'founder', role: 'admin' }));
    await assertSucceeds(setDoc(doc(db, 'crews/crew2/private/invite'), { code: 'XYZ789' }));
    await assertSucceeds(setDoc(doc(db, 'invites', 'XYZ789'), { crewId: 'crew2', crewName: 'New Crew' }));
  });

  test("you can't create a crew in someone else's name or grab admin of an existing crew", async () => {
    await assertFails(setDoc(doc(as('faker'), 'crews', 'crew3'), { name: 'X', ownerUid: 'someone' }));
    await assertFails(setDoc(doc(as('faker'), `crews/${CREW}/members/faker`), { uid: 'faker', role: 'admin' }));
  });

  test("guests can't start a crew", async () => {
    await assertFails(setDoc(doc(guest('g1'), 'crews', 'crew4'), { name: 'Guest Crew', ownerUid: 'g1', settings: {} }));
  });

  test('your crew list is private', async () => {
    await assertSucceeds(setDoc(doc(as('member'), 'users/member'), { crews: { [CREW]: 'Tuesday Hoops' } }));
    await assertFails(getDoc(doc(as('stranger'), 'users/member')));
  });
});
