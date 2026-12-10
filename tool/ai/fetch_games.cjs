// Reads one day's runs, games and players from the crew, as a temporary
// view-only guest ("Stats checker"), then leaves and deletes the guest.
// The admin sees it in Members only while it runs.
//
//   NODE_PATH=tool/rules-test/node_modules node tool/ai/fetch_games.cjs <invite code> <YYYY-MM-DD>
//   -> tool/ai/out/crew_<date>.json   (git-ignored)
const fs = require('fs');
const path = require('path');
const { initializeApp } = require('firebase/app');
const { getAuth, signInAnonymously, deleteUser } = require('firebase/auth');
const { getFirestore, doc, getDoc, getDocs, collection, setDoc, deleteDoc, serverTimestamp } = require('firebase/firestore');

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

(async () => {
  const { user } = await signInAnonymously(auth);
  try {
    const inv = (await getDoc(doc(db, 'invites', code.toUpperCase()))).data();
    if (!inv) throw new Error("that invite code doesn't work (ask the admin for the current one)");
    const crew = inv.crewId;
    const me = doc(db, `crews/${crew}/members/${user.uid}`);
    await setDoc(me, { uid: user.uid, name: 'Stats checker', email: null, role: 'member', code: code.toUpperCase(), guest: true, joinedAt: serverTimestamp() });
    try {
      const all = async (c) => (await getDocs(collection(db, `crews/${crew}/${c}`))).docs.map((d) => d.data());
      const players = await all('players');
      const days = (await all('gameDays')).filter((d) => d.date.startsWith(date));
      const games = (await all('games')).filter((g) => days.some((d) => d.id === g.gameDayId));
      const out = path.join(root, `tool/ai/out/crew_${date}.json`);
      fs.mkdirSync(path.dirname(out), { recursive: true });
      fs.writeFileSync(out, JSON.stringify({ crewName: inv.crewName, players, days, games }, null, 1));
      const names = Object.fromEntries(players.map((p) => [p.id, p.name]));
      console.log(`${inv.crewName}: ${days.length} run(s) on ${date}`);
      for (const g of games.sort((a, b) => a.number - b.number)) {
        console.log(`  game ${g.number} (${g.status}, ${g.events.length} plays): ` +
          g.teams.map((t) => `${t.name}: ${t.playerIds.map((i) => names[i] || '?').join(', ')}`).join('  vs  '));
      }
      console.log('saved', path.relative(root, out));
    } finally {
      await deleteDoc(me);
    }
  } finally {
    await deleteUser(user);
  }
  process.exit(0);
})().catch((e) => { console.error('failed:', e.code || e.message); process.exit(1); });
