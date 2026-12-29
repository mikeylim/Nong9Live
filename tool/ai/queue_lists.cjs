// Asks the AI for a list of rebounds, steals and blocks to check in finished games. The worker
// (worker/run_ai_jobs.cjs) makes a few a day, after new games, and never changes the games themselves.
//
//   NODE_PATH=tool/rules-test/node_modules node tool/ai/queue_lists.cjs 2026-12-22:5 2026-12-22:10 [--apply]
//
// Games are made in the order given. Without --apply it only says what it would do.
const fs = require('fs');
const path = require('path');
const { initializeApp } = require('firebase/app');
const { getAuth, signInWithEmailAndPassword, signOut } = require('firebase/auth');
const { getFirestore, doc, getDoc, getDocs, collection, setDoc, serverTimestamp } = require('firebase/firestore');

const root = path.resolve(__dirname, '../..');
const apply = process.argv.includes('--apply');
const wanted = process.argv.slice(2).filter((a) => /^\d{4}-\d\d-\d\d:\d+$/.test(a));
const env = {};
for (const line of fs.readFileSync(path.join(root, '.env'), 'utf8').split('\n')) {
  const m = line.match(/^([A-Z0-9_]+)=(.*)$/);
  if (m) env[m[1]] = m[2].trim().replace(/^["']|["']$/g, '');
}
const src = fs.readFileSync(path.join(root, 'lib/firebase_options.dart'), 'utf8');
const web = src.slice(src.indexOf('static const FirebaseOptions web'));
const pick = (k) => web.match(new RegExp(k + ":\\s*'([^']+)'"))[1];
const app = initializeApp({ apiKey: pick('apiKey'), appId: pick('appId'), projectId: pick('projectId'), authDomain: pick('authDomain') });
const auth = getAuth(app);
const db = getFirestore(app);
const login = env.NONG9_STATS_LOGIN;
const email = login.includes('@') ? login : `${login.toLowerCase()}@nong9-live.web.app`;

(async () => {
  const { user } = await signInWithEmailAndPassword(auth, email, env.NONG9_STATS_PASSWORD);
  try {
    for (const crew of Object.keys((await getDoc(doc(db, 'users', user.uid))).data()?.crews || {})) {
      const all = async (c) => (await getDocs(collection(db, `crews/${crew}/${c}`))).docs.map((d) => ({ ...d.data(), id: d.id }));
      const [days, games, jobs] = await Promise.all(['gameDays', 'games', 'aiJobs'].map(all));
      for (const w of wanted) {
        const [date, number] = w.split(':');
        const dayIds = days.filter((d) => d.date.startsWith(date)).map((d) => d.id);
        const g = games.find((x) => dayIds.includes(x.gameDayId) && x.number === Number(number));
        const job = jobs.find((j) => j.id === g?.id);
        const videos = (g?.videos || []).filter((v) => v.anchorMs);
        const no = !g ? 'no such game'
          : g.status !== 'finished' ? `the game is ${g.status}`
            : !videos.length ? 'no video with a start time'
              : g.extrasTagged ? 'already tagged'
                : job && job.state !== 'done' ? `the AI already has a job for it (${job.state})`
                  : job?.plays ? 'it already has a list' : null;
        if (!no && apply) {
          await setDoc(doc(db, `crews/${crew}/aiJobs/${g.id}`), {
            gameId: g.id, videoId: videos[0].id, listOnly: true, state: 'queued', step: 'roster', requestedAt: serverTimestamp(),
          });
        }
        console.log(`${date} Game ${number}: ${no ? `skipped, ${no}` : `${apply ? 'asked for' : 'would ask for'} a list (${videos.length} video(s))`}`);
      }
    }
  } finally {
    await signOut(auth);
  }
  process.exit(0);
})().catch((e) => {
  console.error('failed:', e.code || e.message);
  process.exit(1);
});
