// Reads one day's runs, games and players from the crew, and that day's
// check-in photos.
//
//   NODE_PATH=tool/rules-test/node_modules node tool/ai/fetch_games.cjs <invite code> <YYYY-MM-DD>
//   -> tool/ai/out/crew_<date>.json                 (git-ignored; includes the games' AI jobs, with the full
//                                                   play-by-play once a job is done)
//   -> tool/ai/photos/<date>/<Name>_<front|back>.jpg (git-ignored; needs a login, below)
//
// Check-in photos are admins/scorekeepers only. With a scorekeeper login in
// .env (a shared login the admin made, e.g. "stats"):
//   NONG9_STATS_LOGIN=stats
//   NONG9_STATS_PASSWORD=...
// it signs in as that. Otherwise it joins as a temporary view-only guest
// ("Stats checker"), skips the photos, then leaves and deletes the guest.
const fs = require('fs');
const path = require('path');
const { initializeApp } = require('firebase/app');
const { getAuth, signInAnonymously, signInWithEmailAndPassword, signOut, deleteUser } = require('firebase/auth');
const {
  getFirestore, doc, getDoc, getDocs, collection, query, where, setDoc, deleteDoc, serverTimestamp,
} = require('firebase/firestore');

const root = path.resolve(__dirname, '../..');
const [code, date] = process.argv.slice(2);
if (!code || !/^\d{4}-\d{2}-\d{2}$/.test(date || '')) {
  console.error('usage: node tool/ai/fetch_games.cjs <invite code> <YYYY-MM-DD>');
  process.exit(2);
}
const src = fs.readFileSync(path.join(root, 'lib/firebase_options.dart'), 'utf8');
const web = src.slice(src.indexOf('static const FirebaseOptions web'));
const pick = (k) => web.match(new RegExp(k + ":\\s*'([^']+)'"))[1];
const app = initializeApp({ apiKey: pick('apiKey'), appId: pick('appId'), projectId: pick('projectId'), authDomain: pick('authDomain') });
const auth = getAuth(app);
const db = getFirestore(app);

const env = {};
try {
  for (const line of fs.readFileSync(path.join(root, '.env'), 'utf8').split('\n')) {
    const m = line.match(/^([A-Z0-9_]+)=(.*)$/);
    if (m) env[m[1]] = m[2].trim().replace(/^["']|["']$/g, '');
  }
} catch (_) {}
const login = env.NONG9_STATS_LOGIN;
const email = login && (login.includes('@') ? login : `${login.toLowerCase()}@nong9-live.web.app`);

(async () => {
  const { user } = login
    ? await signInWithEmailAndPassword(auth, email, env.NONG9_STATS_PASSWORD || '')
    : await signInAnonymously(auth);
  try {
    const inv = (await getDoc(doc(db, 'invites', code.toUpperCase()))).data();
    if (!inv) throw new Error("that invite code doesn't work (ask the admin for the current one)");
    const crew = inv.crewId;
    const me = login ? null : doc(db, `crews/${crew}/members/${user.uid}`);
    if (me) {
      await setDoc(me, { uid: user.uid, name: 'Stats checker', email: null, role: 'member', code: code.toUpperCase(), guest: true, joinedAt: serverTimestamp() });
    }
    try {
      const all = async (c) => (await getDocs(collection(db, `crews/${crew}/${c}`))).docs.map((d) => d.data());
      const players = await all('players');
      const teams = await all('teams');
      const days = (await all('gameDays')).filter((d) => d.date.startsWith(date));
      const games = (await all('games')).filter((g) => days.some((d) => d.id === g.gameDayId));
      const aiJobs = [];
      for (const g of games) {
        const j = (await getDoc(doc(db, `crews/${crew}/aiJobs/${g.id}`))).data();
        if (j) aiJobs.push({ ...j, gameId: g.id, number: g.number });
      }
      const out = path.join(root, `tool/ai/out/crew_${date}.json`);
      fs.mkdirSync(path.dirname(out), { recursive: true });
      fs.writeFileSync(out, JSON.stringify({ crewName: inv.crewName, players, teams, days, games, aiJobs }, null, 1));
      const names = Object.fromEntries(players.map((p) => [p.id, p.name]));
      console.log(`${inv.crewName}: ${days.length} run(s) on ${date}`);
      for (const t of teams.filter((t) => !t.archived)) {
        console.log(`  team ${t.name}: ${t.playerIds.map((i) => names[i] || '?').join(', ')}`);
      }
      for (const g of games.sort((a, b) => a.number - b.number)) {
        console.log(`  game ${g.number} (${g.status}, ${g.events.length} plays): ` +
          g.teams.map((t) => `${t.name}: ${t.playerIds.map((i) => names[i] || '?').join(', ')}`).join('  vs  '));
        for (const v of g.videos || []) console.log(`    video: ${v.url}${v.title ? ` (${v.title})` : ''}`);
        const j = aiJobs.find((x) => x.gameId === g.id);
        if (j) console.log(`    AI job: ${j.state}${j.plays ? `, ${(j.plays.events || []).length} AI plays kept` : ''}`);
      }
      console.log('saved', path.relative(root, out));

      if (!login) {
        console.log('check-in photos skipped: they need a scorekeeper login (NONG9_STATS_LOGIN / NONG9_STATS_PASSWORD in .env)');
      } else {
        const dir = path.join(root, `tool/ai/photos/${date}`);
        let n = 0;
        for (const day of days) {
          const metas = await getDocs(query(collection(db, `crews/${crew}/checkins`), where('gameDayId', '==', day.id)));
          for (const m of metas.docs) {
            const photo = (await getDoc(doc(db, `crews/${crew}/checkinPhotos/${m.id}`))).data();
            if (!photo) continue;
            fs.mkdirSync(dir, { recursive: true });
            const name = (names[m.data().playerId] || m.data().playerId).replace(/[\/:]/g, '-');
            fs.writeFileSync(path.join(dir, `${name}_${m.data().view}.jpg`), Buffer.from(photo.data, 'base64'));
            n++;
          }
        }
        console.log(`check-in photos: ${n} saved to ${path.relative(root, dir)}`);
      }
    } finally {
      if (me) await deleteDoc(me);
    }
  } finally {
    if (login) await signOut(auth);
    else await deleteUser(user);
  }
  process.exit(0);
})().catch((e) => { console.error('failed:', e.code || e.message); process.exit(1); });
