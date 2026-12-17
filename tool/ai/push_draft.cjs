// Puts an AI play-by-play into the app as a draft game for a scorekeeper to
// review (Game → Review). Nothing counts in the stats until it's reviewed.
//
//   NODE_PATH=tool/rules-test/node_modules node tool/ai/push_draft.cjs <plays json> \
//     --code <invite code> --date YYYY-MM-DD --game N \
//     [--team black="Team A" --team white="Team B"] [--names names.json] [--to 11] [--apply]
//
// - The run for that date and game N are used if they exist (a game that
//   already has plays is refused, so drafts never mix with live scoring),
//   otherwise created: sides from the roster IDs (BLACK-/DARK- vs WHITE-),
//   linked to set teams with --team, shirts black and white.
// - The game's video (from the file name's video id) is added and synced so
//   0:00 is tip-off, unless the game already has it synced.
// - Roster IDs become players by name (names_<video id>.json, or the photo
//   roster's own map). Names only ever go to the crew's own database.
// Needs NONG9_STATS_LOGIN / NONG9_STATS_PASSWORD (a scorekeeper) in .env.
// Without --apply it only shows what it would do.
const fs = require('fs');
const path = require('path');
const crypto = require('crypto');
const { initializeApp } = require('firebase/app');
const { getAuth, signInWithEmailAndPassword, signOut } = require('firebase/auth');
const { getFirestore, doc, getDoc, getDocs, collection, setDoc, updateDoc, serverTimestamp } = require('firebase/firestore');

const root = path.resolve(__dirname, '../..');
const argv = process.argv.slice(2);
const opt = (k) => { const i = argv.indexOf(k); return i >= 0 ? argv[i + 1] : undefined; };
const opts = (k) => argv.flatMap((a, i) => (a === k ? [argv[i + 1]] : []));
const playsPath = argv.find((a) => a.endsWith('.json') && argv[argv.indexOf(a) - 1] !== '--names');
const code = opt('--code'), date = opt('--date'), number = Number(opt('--game'));
const apply = argv.includes('--apply');
if (!playsPath || !code || !/^\d{4}-\d{2}-\d{2}$/.test(date || '') || !number) {
  console.error('usage: push_draft.cjs <plays json> --code <invite> --date YYYY-MM-DD --game N [--team black="Team A"] [--apply]');
  process.exit(2);
}

const src = fs.readFileSync(path.join(root, 'lib/firebase_options.dart'), 'utf8');
const web = src.slice(src.indexOf('static const FirebaseOptions web'));
const pick = (k) => web.match(new RegExp(k + ":\\s*'([^']+)'"))[1];
const app = initializeApp({ apiKey: pick('apiKey'), appId: pick('appId'), projectId: pick('projectId'), authDomain: pick('authDomain') });
const auth = getAuth(app);
const db = getFirestore(app);
const env = {};
for (const line of fs.readFileSync(path.join(root, '.env'), 'utf8').split('\n')) {
  const m = line.match(/^([A-Z0-9_]+)=(.*)$/);
  if (m) env[m[1]] = m[2].trim().replace(/^["']|["']$/g, '');
}
if (!env.NONG9_STATS_LOGIN) throw new Error('NONG9_STATS_LOGIN / NONG9_STATS_PASSWORD missing from .env');
const login = env.NONG9_STATS_LOGIN;
const email = login.includes('@') ? login : `${login.toLowerCase()}@nong9-live.web.app`;

// The app stores local wall-clock times without a zone, like "2026-12-15T20:00:00.000".
const pad = (n, w = 2) => String(n).padStart(w, '0');
const local = (d) => `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}T${pad(d.getHours())}:${pad(d.getMinutes())}:${pad(d.getSeconds())}.${pad(d.getMilliseconds(), 3)}`;
const secs = (t) => t.split(':').reduce((a, x) => a * 60 + Number(x), 0);
const mmss = (s) => `${Math.floor(s / 60)}:${pad(Math.floor(s % 60))}`;

const SHIRTS = { white: 0xFFF1F1F1, black: 0xFF2B2B2B, red: 0xFFE53935, blue: 0xFF1E88E5, green: 0xFF43A047,
  yellow: 0xFFFDD835, orange: 0xFFFF6B1A, purple: 0xFF8E24AA, gray: 0xFF9E9E9E, navy: 0xFF283593 };
const shirtOfLabel = (label) => {
  const w = String(label || '').replace('/', ' ').split(/\s+/)[0].toLowerCase();
  return { dark: 'black', light: 'white', grey: 'gray' }[w] || w;
};
const shirtOfColor = (cv) => {
  const rgb = (v) => [(v >> 16) & 255, (v >> 8) & 255, v & 255];
  const [r, g, b] = rgb(cv);
  return Object.keys(SHIRTS).reduce((best, k) => {
    const [r2, g2, b2] = rgb(SHIRTS[k]);
    const d = (r - r2) ** 2 + (g - g2) ** 2 + (b - b2) ** 2;
    return d < best.d ? { k, d } : best;
  }, { k: 'gray', d: Infinity }).k;
};
const MADE = { insideMade: 1, outsideMade: 1, ftMade: 1 };

const plays = JSON.parse(fs.readFileSync(playsPath, 'utf8'));
const base = path.basename(playsPath);
const vid = base.split('_')[0];
const model = (base.match(/_plays_(.+?)_fps/) || [])[1] || null;
let names = null;
if (opt('--names')) names = JSON.parse(fs.readFileSync(opt('--names'), 'utf8'));
else {
  const rf = plays.roster_file && path.join(path.dirname(playsPath), plays.roster_file);
  const r = rf && fs.existsSync(rf) ? JSON.parse(fs.readFileSync(rf, 'utf8')) : null;
  const nf = path.join(path.dirname(playsPath), `names_${vid}.json`);
  names = r && r.names ? r.names : fs.existsSync(nf) ? JSON.parse(fs.readFileSync(nf, 'utf8')) : null;
}
if (!names) throw new Error(`no ID -> name map (names_${vid}.json or --names)`);
const teamOpts = Object.fromEntries(opts('--team').map((t) => {
  const [shirt, ...rest] = t.split('=');
  return [shirt.trim().toLowerCase(), rest.join('=').trim()];
}));

(async () => {
  await signInWithEmailAndPassword(auth, email, env.NONG9_STATS_PASSWORD || '');
  try {
    const inv = (await getDoc(doc(db, 'invites', code.toUpperCase()))).data();
    if (!inv) throw new Error("that invite code doesn't work");
    const crew = inv.crewId;
    const all = async (c) => (await getDocs(collection(db, `crews/${crew}/${c}`))).docs.map((d) => d.data());
    const players = (await all('players')).filter((p) => !p.archived);
    const setTeams = (await all('teams')).filter((t) => !t.archived);
    const playerId = (name) => players.find((p) => p.name.trim().toLowerCase() === String(name).trim().toLowerCase())?.id || null;
    const nameOf = Object.fromEntries(players.map((p) => [p.id, p.name]));

    // The run and the game.
    const days = (await all('gameDays')).filter((d) => d.date.startsWith(date)).sort((a, b) => (a.createdAt < b.createdAt ? 1 : -1));
    let day = days[0];
    const newDay = !day;
    if (newDay) {
      day = { id: crypto.randomUUID(), date: `${date}T20:00:00.000`, location: null, notes: null, attendeeIds: [], videos: [], createdAt: local(new Date()) };
    }
    const games = newDay ? [] : (await all('games')).filter((g) => g.gameDayId === day.id);
    let game = games.find((g) => g.number === number);
    const newGame = !game;
    if (game && (game.events || []).length && !argv.includes('--force')) {
      throw new Error(`Game ${number} already has ${game.events.length} plays (scored in the app). A draft would mix with them; use another game number.`);
    }
    if (newGame) {
      // Sides from the roster IDs: BLACK-1 / DARK-1 ... vs WHITE-1 ...
      const bySide = {};
      for (const [id, name] of Object.entries(names)) {
        const shirt = shirtOfLabel(id.split('-')[0]);
        (bySide[shirt] ||= []).push(playerId(name) || (() => { throw new Error(`no player named ${name} in the crew`); })());
      }
      const shirts = Object.keys(bySide);
      if (shirts.length !== 2) throw new Error(`expected two shirts in the roster IDs, got ${shirts.join(', ')}`);
      shirts.sort((a, b) => (a === 'black' ? -1 : b === 'black' ? 1 : 0));
      const start = new Date(`${date}T20:00:00`);
      start.setMinutes(start.getMinutes() + (number - 1) * 12);
      game = {
        id: crypto.randomUUID(), gameDayId: day.id, number,
        teams: shirts.map((shirt) => {
          const t = teamOpts[shirt] ? setTeams.find((x) => x.name === teamOpts[shirt]) : null;
          if (teamOpts[shirt] && !t) throw new Error(`no team called "${teamOpts[shirt]}"`);
          return { name: t ? t.name : shirt[0].toUpperCase() + shirt.slice(1), colorValue: SHIRTS[shirt] ?? SHIRTS.gray,
            playerIds: bySide[shirt], ...(t ? { teamId: t.id } : {}) };
        }),
        rules: { scoring: 'standard', targetScore: Number(opt('--to') || 11), winByTwo: false, minutes: null },
        status: 'draft', createdAt: local(new Date()), startedAt: local(start), endedAt: null,
        clockRemainingMs: null, clockStartedAt: null, mvpOverrideId: null, videos: [], events: [],
      };
    }
    const sideOf = Object.fromEntries(game.teams.map((t, i) => [shirtOfColor(t.colorValue), i]));
    if (Object.keys(sideOf).length !== 2) {
      throw new Error(`Game ${number}'s two sides have the same shirt colour in the app; set each team's shirt first.`);
    }

    // The video, synced so 0:00 is tip-off unless it already is synced.
    game.videos ||= [];
    let video = game.videos.find((v) => v.videoId === vid);
    if (!video) {
      video = { id: crypto.randomUUID(), url: `https://youtu.be/${vid}`, videoId: vid, title: null };
      game.videos.push(video);
    }
    if (video.anchorMs == null) video.anchorMs = new Date(game.startedAt || `${date}T20:00:00`).getTime();

    // The draft: every made basket, with the assist logged right after it.
    const ev = plays.events;
    const draftPlays = [];
    ev.forEach((e, i) => {
      if (!MADE[e.type]) return;
      const team = sideOf[shirtOfLabel(e.team)];
      if (team == null) throw new Error(`basket at ${e.t}: no side in a ${shirtOfLabel(e.team)} shirt`);
      const nxt = ev[i + 1];
      const scorer = names[e.player] ? playerId(names[e.player]) : null;
      const assist = nxt && nxt.type === 'assist' && names[nxt.player] ? playerId(names[nxt.player]) : null;
      const guess = { team, type: e.type, playerId: scorer, assistId: assist };
      draftPlays.push({ id: crypto.randomUUID(), ...guess, videoSec: secs(e.t), confidence: e.confidence || 'medium',
        note: e.what || null, ...(e.off_camera ? { offCamera: true } : {}), state: 'pending', ai: guess });
    });
    let gaps = plays.gaps || (plays.review || []).map((r) => {
      const m = r.match(/between (\S+) and (\S+): the call '(.+)' is (\d+) point/);
      return m && { from: m[1], to: m[2], call: m[3], points: Number(m[4]) };
    }).filter(Boolean);
    gaps = gaps.map((g) => ({ id: crypto.randomUUID(), fromSec: secs(g.from), toSec: secs(g.to), points: g.points, call: g.call }));
    const aiDraft = { videoId: video.id, model, createdAt: local(new Date()), plays: draftPlays, gaps, reviewedAt: null };

    const inGame = [...new Set(game.teams.flatMap((t) => t.playerIds))];
    const attendees = [...new Set([...(day.attendeeIds || []), ...inGame])];

    console.log(`${inv.crewName}: run ${date} (${newDay ? 'new' : 'existing'}), Game ${number} (${newGame ? 'new' : 'existing, no plays yet'})`);
    game.teams.forEach((t, i) => console.log(`  side ${i}: ${t.name} in ${shirtOfColor(t.colorValue)}: ${t.playerIds.map((p) => nameOf[p] || '?').join(', ')}`));
    console.log(`  video https://youtu.be/${vid}, AI model ${model}`);
    for (const p of draftPlays) {
      console.log(`  ${mmss(p.videoSec)}  ${game.teams[p.team].name}: ${nameOf[p.playerId] || 'not sure who'} ${p.type}` +
        `${p.assistId ? ` (assist ${nameOf[p.assistId]})` : ''}${p.confidence !== 'high' ? ` [${p.confidence}]` : ''}`);
    }
    for (const g of gaps) console.log(`  WARNING ${mmss(g.fromSec)}-${mmss(g.toSec)}: ${g.points} point(s) missing (call "${g.call}")`);
    if (!apply) { console.log('dry run: nothing written (add --apply)'); return; }

    if (newDay) await setDoc(doc(db, `crews/${crew}/gameDays/${day.id}`), { ...day, attendeeIds: attendees, updatedAt: serverTimestamp() });
    else if (attendees.length !== day.attendeeIds.length) {
      await updateDoc(doc(db, `crews/${crew}/gameDays/${day.id}`), { attendeeIds: attendees, updatedAt: serverTimestamp() });
    }
    const ref = doc(db, `crews/${crew}/games/${game.id}`);
    if (newGame) await setDoc(ref, { ...game, aiDraft, updatedAt: serverTimestamp() });
    else await updateDoc(ref, { status: 'draft', videos: game.videos, aiDraft, updatedAt: serverTimestamp() });
    console.log(`written: open the run in the app, then Game ${number} → Review`);
  } finally {
    await signOut(auth);
  }
  process.exit(0);
})().catch((e) => { console.error('failed:', e.code || e.message); process.exit(1); });
