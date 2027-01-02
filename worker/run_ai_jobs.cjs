// Runs "Make stats with AI" jobs on the free Firebase plan (no Cloud Functions).
//
// The app queues a job at crews/{crewId}/aiJobs/{gameId}. This worker signs in as the crew's shared
// scorekeeper login, picks up queued jobs (and waiting ones whose time has come), runs every step with
// functions/step_cli.py (the same code a Cloud Function would run) and writes the AI draft into the game.
//
// A job with listOnly is for a finished game: it only gets the list of rebounds, steals and blocks to check, and
// the game is never written. Those wait until no new game needs the AI (tool/ai/queue_lists.cjs asks for them).
//
// Runs about every 15 minutes in GitHub Actions (.github/workflows/ai-worker.yml), or on a Mac:
//   NODE_PATH=tool/rules-test/node_modules node worker/run_ai_jobs.cjs [--dry-run]
// Settings come from the environment, or from .env on a Mac: GEMINI_API_KEY, NONG9_STATS_LOGIN and
// NONG9_STATS_PASSWORD. It works for every crew that login belongs to (NONG9_INVITE_CODE, if set,
// limits it to that crew).
// Logs only counts and step names: a public repository's workflow logs are public.
const fs = require('fs');
const path = require('path');
const { spawnSync } = require('child_process');
const { initializeApp } = require('firebase/app');
const { getAuth, signInWithEmailAndPassword, signOut } = require('firebase/auth');
const {
  getFirestore, doc, getDoc, getDocs, collection, query, where, updateDoc, runTransaction,
  serverTimestamp, increment, deleteField,
} = require('firebase/firestore');

const root = path.resolve(__dirname, '..');
const dryRun = process.argv.includes('--dry-run');
const STALE_MS = 45 * 60 * 1000; // a "running" job untouched this long was cut off: run it again
const UNREADABLE_TRIES = 3; // an answer that isn't the JSON asked for: ask again this many times in all
const LISTS_PER_DAY = 6; // 2 requests each: leaves part of the free daily allowance (about 20) for new games
const STEPS_WITH_PHOTOS = new Set(['roster', 'plays']);

const env = { ...process.env };
const dotenv = path.join(root, '.env');
if (fs.existsSync(dotenv)) {
  for (const line of fs.readFileSync(dotenv, 'utf8').split('\n')) {
    const m = line.match(/^([A-Z0-9_]+)=(.*)$/);
    if (m && !env[m[1]]) env[m[1]] = m[2].trim().replace(/^["']|["']$/g, '');
  }
}
const missing = ['GEMINI_API_KEY', 'NONG9_STATS_LOGIN', 'NONG9_STATS_PASSWORD'].filter((k) => !env[k]);
if (missing.length) {
  console.log(`AI worker not set up yet (missing ${missing.join(', ')}); nothing to do.`);
  process.exit(0);
}

const src = fs.readFileSync(path.join(root, 'lib/firebase_options.dart'), 'utf8');
const web = src.slice(src.indexOf('static const FirebaseOptions web'));
const pick = (k) => web.match(new RegExp(k + ":\\s*'([^']+)'"))[1];
const app = initializeApp({ apiKey: pick('apiKey'), appId: pick('appId'), projectId: pick('projectId'), authDomain: pick('authDomain') });
const auth = getAuth(app);
const db = getFirestore(app);
const login = env.NONG9_STATS_LOGIN;
const email = login.includes('@') ? login : `${login.toLowerCase()}@nong9-live.web.app`;

/** Gemini's daily allowance resets at midnight Pacific; try a few minutes after. */
function nextQuotaReset() {
  const now = new Date();
  const pacific = new Date(now.toLocaleString('en-US', { timeZone: 'America/Los_Angeles' }));
  const msToMidnight = (24 * 3600 - (pacific.getHours() * 3600 + pacific.getMinutes() * 60 + pacific.getSeconds())) * 1000;
  return new Date(now.getTime() + msToMidnight + 5 * 60 * 1000);
}

function plain(x) {
  return JSON.parse(JSON.stringify(x ?? null));
}

function runStep(payload) {
  const python = env.PYTHON || 'python3';
  const r = spawnSync(python, [path.join(root, 'functions/step_cli.py')], {
    input: JSON.stringify(payload),
    env: { PATH: env.PATH, GEMINI_API_KEY: env.GEMINI_API_KEY },
    maxBuffer: 64 * 1024 * 1024,
    timeout: 55 * 60 * 1000,
  });
  try {
    return JSON.parse(String(r.stdout).trim().split('\n').pop());
  } catch (_) {
    return { error: 'crash', message: `step runner failed (exit ${r.status}): ${String(r.stderr).slice(-800)}` };
  }
}

async function photosFor(crew, game) {
  const wanted = new Set(game.teams.flatMap((t) => t.playerIds || []));
  const metas = await getDocs(query(collection(db, `crews/${crew}/checkins`), where('gameDayId', '==', game.gameDayId)));
  const out = {};
  for (const m of metas.docs) {
    const meta = m.data();
    if (!wanted.has(meta.playerId)) continue;
    const photo = (await getDoc(doc(db, `crews/${crew}/checkinPhotos/${m.id}`))).data();
    if (photo && photo.data) (out[meta.playerId] ||= []).push([meta.view || 'front', photo.data]);
  }
  return out;
}

/** What the app calls each player. They go into the finished list, never to Gemini. */
async function namesOf(crew) {
  const all = await getDocs(collection(db, `crews/${crew}/players`));
  return Object.fromEntries(all.docs.map((d) => [d.id, d.data().nickname || d.data().name]));
}

/** Marks a job as running, once (a Mac and GitHub could both be looking). */
async function claim(ref) {
  return runTransaction(db, async (tx) => {
    const snap = await tx.get(ref);
    if (!snap.exists()) return null;
    const j = snap.data();
    const due = j.state === 'queued'
      || (j.state === 'waiting' && (!j.retryAt || new Date(j.retryAt) <= new Date()))
      || (j.state === 'running' && j.updatedAt && Date.now() - j.updatedAt.toMillis() > STALE_MS);
    if (!due) return null;
    tx.update(ref, { state: 'running', updatedAt: serverTimestamp() });
    return j;
  });
}

async function runJob(crew, ref, job) {
  const gameRef = doc(db, `crews/${crew}/games/${ref.id}`);
  for (let guard = 0; guard < 12; guard++) {
    const game = (await getDoc(gameRef)).data();
    if (!game) {
      await updateDoc(ref, { state: 'failed', message: 'This game was deleted.', updatedAt: serverTimestamp() });
      return 'failed';
    }
    if (job.listOnly && game.extrasTagged) {
      await updateDoc(ref, { state: 'done', step: 'done', message: null, updatedAt: serverTimestamp() });
      console.log('  already tagged by hand: skipped');
      return 'skipped';
    }
    const step = job.step || 'roster';
    const names = job.listOnly ? await namesOf(crew) : {};
    const photos = STEPS_WITH_PHOTOS.has(step) ? await photosFor(crew, game) : {};
    const out = runStep({ job: plain(job), game: plain(game), photos, names });
    if (out.error) {
      const waits = (job.busyWaits || 0) + 1;
      const unreadable = (job.unreadable || 0) + 1;
      const update = {
        quota: { state: 'waiting', retryAt: nextQuotaReset().toISOString(),
          message: "Gemini's free daily allowance is used up. This continues by itself after it resets (midnight Pacific time)." },
        busy: { state: 'waiting', busyWaits: waits,
          // Gemini can stay busy for hours: back off to hourly, but don't lose a whole day.
          retryAt: new Date(Date.now() + (waits < 4 ? 15 : 60) * 60 * 1000).toISOString(),
          message: 'Gemini is busy right now. This tries again by itself.' },
        unreadable: unreadable < UNREADABLE_TRIES
          ? { state: 'waiting', unreadable, retryAt: new Date(Date.now() + 15 * 60 * 1000).toISOString(),
            message: "Gemini's answer could not be read. This tries again by itself." }
          : { state: 'failed', unreadable: 0,
            message: "Gemini's answer could not be read, several times in a row. Try again later." },
        job: { state: 'failed', message: out.message },
        crash: { state: 'failed', error: out.message,
          message: 'Something went wrong while making the stats. Try again; if it keeps happening, tell the admin.' },
      }[out.error] || { state: 'failed', message: 'The AI worker could not finish.' };
      // What Gemini really said goes with the job (crew members only), not in the public log.
      await updateDoc(ref, { ...update, lastError: String(out.message || '').slice(0, 500), updatedAt: serverTimestamp() });
      console.log(`  ${step}: ${out.error}`);
      return out.error;
    }
    const result = out.ok;
    const usage = result.usage || [];
    delete result.usage;
    const cost = { requests: increment(usage.length),
      tokens: increment(usage.reduce((a, u) => a + (Number(u.totalTokenCount) || 0), 0)), busyWaits: 0,
      unreadable: 0, lastError: deleteField() };
    if (result.draft) {
      await updateDoc(gameRef, { status: 'draft', aiDraft: result.draft, updatedAt: serverTimestamp() });
      // The full play-by-play (rebounds, steals, blocks...) and the close-up answers stay with the job, for
      // grading against answer sheets; the draft only has the baskets. The roster is copied into the draft.
      await updateDoc(ref, { ...cost, state: 'done', step: 'done', message: null, roster: deleteField(),
        updatedAt: serverTimestamp() });
      console.log(`  ${step}: draft written`);
      return 'done';
    }
    const state = result.step === 'done' ? 'done' : 'running';
    await updateDoc(ref, { ...cost, ...result, state, message: null, updatedAt: serverTimestamp() });
    console.log(`  ${step}: done -> ${result.step}`);
    if (state === 'done') return 'done';
    job = { ...job, ...result };
  }
  await updateDoc(ref, { state: 'failed', message: 'The AI took too many steps.', updatedAt: serverTimestamp() });
  return 'failed';
}

/** The crews to work for: the login's own crew list (users/{uid}), or the one invite code given. */
async function crewIds(uid) {
  if (env.NONG9_INVITE_CODE) {
    const inv = (await getDoc(doc(db, 'invites', env.NONG9_INVITE_CODE.toUpperCase()))).data();
    if (!inv) throw new Error('the invite code in NONG9_INVITE_CODE does not work');
    return [inv.crewId];
  }
  return Object.keys((await getDoc(doc(db, 'users', uid))).data()?.crews || {});
}

(async () => {
  const { user } = await signInWithEmailAndPassword(auth, email, env.NONG9_STATS_PASSWORD);
  try {
    for (const crew of await crewIds(user.uid)) {
      await runCrew(crew);
    }
  } finally {
    await signOut(auth);
  }
  process.exit(0);
})().catch((e) => {
  console.error('AI worker failed:', e.code || e.message);
  process.exit(1);
});

async function runCrew(crew) {
  const jobs = collection(db, `crews/${crew}/aiJobs`);
  const snaps = await getDocs(query(jobs, where('state', 'in', ['queued', 'waiting', 'running'])));
  // New games first, in the order they were asked for, then the lists for finished games.
  const asked = (s) => s.data().requestedAt?.toMillis?.() ?? 0;
  const open = [...snaps.docs].sort((a, b) => !!a.data().listOnly - !!b.data().listOnly || asked(a) - asked(b));
  const lists = open.filter((s) => s.data().listOnly).length;
  console.log(`${open.length} AI job(s) open${lists ? `, ${lists} of them lists for finished games` : ''}`);
  let listsLeft = 0;
  if (lists) {
    const dayStart = nextQuotaReset().getTime() - 24 * 3600 * 1000;
    const done = (await getDocs(query(jobs, where('listOnly', '==', true)))).docs.map((d) => d.data())
      .filter((j) => j.state === 'done' && j.requests && j.updatedAt?.toMillis() > dayStart);
    listsLeft = LISTS_PER_DAY - done.length;
  }
  // While Gemini has turned a job away, a list would only be turned away too.
  let turnedAway = open.some((s) => s.data().state === 'waiting' && new Date(s.data().retryAt || 0) > new Date());
  let n = 0;
  for (const s of open) {
    n++;
    const j = s.data();
    const later = j.listOnly && (turnedAway || listsLeft <= 0);
    if (dryRun) {
      console.log(`  job ${n}: ${j.state} at ${j.step || 'roster'}${j.retryAt ? ` (retry ${j.retryAt})` : ''}`
        + `${j.listOnly ? ' [list]' : ''}${later ? ' left for later' : ''}`);
      continue;
    }
    if (later) {
      console.log(`  job ${n}: list, left for later`);
      continue;
    }
    const job = await claim(s.ref);
    if (!job) {
      console.log(`  job ${n}: not due yet`);
      continue;
    }
    console.log(`  job ${n}:`);
    const result = await runJob(crew, s.ref, job);
    if (result === 'quota' || result === 'busy') turnedAway = true;
    if (job.listOnly && result === 'done') listsLeft--;
  }
}
