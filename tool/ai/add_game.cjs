// Adds a finished game to the app from a confirmed answer sheet (scorers and assists).
//
//   NODE_PATH=tool/rules-test/node_modules node tool/ai/add_game.cjs <sheet.json> [...] --code <invite code> [--apply]
//
// A sheet (kept in the git-ignored tool/ai/out/) is the answer key used for grading plus who played:
//   {"date": "YYYY-MM-DD", "number": 1, "video": "https://youtu.be/...", "title": "...", "to": 11,
//    "sides": [{"shirt": "black", "team": "Team A", "players": ["..."]}, {"shirt": "white", ...}],
//    "aliases": {"name on the sheet": "name in the app"}, "final_score": {"black": 11, "white": 4},
//    "baskets": [{"t": "02:26", "team": "black", "scorer": "...", "points": 2, "assist": "... or none"}]}
// A game paused and continued in a second video: "videos": [{"url": "...", "title": "...", "seconds": 195}, {...}]
// in place of "video"/"title", "pause_seconds" between them (default 60), and "part": 2 on the second video's baskets.
//
// Without --apply it only shows what it would add. It stops if a name is unknown, the baskets don't add up to
// the final score, or the run already has a game with that number. The game is finished (it counts in the stats),
// and its video is synced so each basket's link opens at its time on the sheet. Real tip-off times aren't known,
// so games are placed 12 minutes apart from 20:00 ("start": "21:25" sets it instead).
// A game ends 2 seconds after its last basket; "end": "07:05" (video time) sets it, e.g. for a game ended on time.
// With --ai the sheet needs no baskets or final score: the game is added as a draft and its "Make stats with AI" job
// is queued, as the app does (run worker/run_ai_jobs.cjs to start it now). Games over two videos can't use --ai.
// With --finish-draft a sheet may fill in a game that is already there as an AI draft with no plays yet: the game
// is finished from the sheet and its AI job is cancelled.
// With --by-hand the sheet needs no baskets either: the game is added as a draft for a scorekeeper to type in the
// baskets, and no AI job is queued.
// A side without a "team" is a pickup side named after its shirt: its players' stats count, but no team's record does.
// Needs NONG9_STATS_LOGIN / NONG9_STATS_PASSWORD (a scorekeeper login) in .env.
const fs = require('fs');
const path = require('path');
const crypto = require('crypto');
const { initializeApp } = require('firebase/app');
const { getAuth, signInWithEmailAndPassword, signOut } = require('firebase/auth');
const { getFirestore, doc, getDoc, getDocs, collection, writeBatch, serverTimestamp } = require('firebase/firestore');

const root = path.resolve(__dirname, '../..');
const argv = process.argv.slice(2);
const apply = argv.includes('--apply');
const forAi = argv.includes('--ai');
const byHand = argv.includes('--by-hand');
const draft = forAi || byHand; // no baskets yet
const finishDraft = argv.includes('--finish-draft');
const code = argv[argv.indexOf('--code') + 1];
const files = argv.filter((a) => a.endsWith('.json'));
if (!files.length || !argv.includes('--code')) {
  console.error('usage: add_game.cjs <sheet.json> [...] --code <invite code> [--apply]');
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
const login = env.NONG9_STATS_LOGIN || '';
const email = login.includes('@') ? login : `${login.toLowerCase()}@nong9-live.web.app`;

const SHIRTS = { black: 0xFF2B2B2B, white: 0xFFF1F1F1 };
const pad = (n, w = 2) => String(n).padStart(w, '0');
// The app stores local wall-clock times without a zone.
const local = (d) => `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}T${pad(d.getHours())}:${pad(d.getMinutes())}:${pad(d.getSeconds())}.${pad(d.getMilliseconds(), 3)}`;
const secs = (t) => t.split(':').reduce((a, x) => a * 60 + Number(x), 0);
const key = (s) => String(s).toLowerCase().replace(/\s+/g, '');

function build(sheet, players, teams, day, id = crypto.randomUUID()) {
  const find = (name) => {
    const want = key((sheet.aliases || {})[name] || name);
    const hit = players.filter((p) => key(p.name) === want);
    if (hit.length !== 1) throw new Error(`${hit.length ? 'more than one' : 'no'} player called "${name}" in the app`);
    return hit[0].id;
  };
  const start = new Date(`${sheet.date}T20:00:00`);
  if (sheet.start) start.setHours(...sheet.start.split(':').map(Number)); // "HH:MM", e.g. after a live-scored game
  else start.setMinutes((sheet.number - 1) * 12);
  const parts = sheet.videos || [{ url: sheet.video, title: sheet.title }];
  const anchors = [];
  parts.forEach((p, i) => {
    if (i && !parts[i - 1].seconds) throw new Error(`video ${i} needs "seconds" (its length) to place the next one`);
    anchors.push(i ? anchors[i - 1] + (parts[i - 1].seconds + (sheet.pause_seconds ?? 60)) * 1000 : start.getTime());
  });
  const momentOf = (b, extra = 0) => {
    const part = (b.part || 1) - 1;
    if (!(part in anchors)) throw new Error(`${b.t}: there is no video ${b.part}`);
    return anchors[part] + (secs(b.t) + extra) * 1000;
  };
  const at = (b, extra) => local(new Date(momentOf(b, extra)));
  const sides = sheet.sides.map((s) => {
    if (!s.team) {
      return { name: s.shirt[0].toUpperCase() + s.shirt.slice(1), colorValue: SHIRTS[s.shirt], playerIds: s.players.map(find) };
    }
    const team = teams.find((t) => t.name === s.team);
    if (!team) throw new Error(`no team called "${s.team}" in the app`);
    const playerIds = s.players.map(find);
    // With subs, a side plays as the team most of its players are on (the app does the same).
    const on = (t) => playerIds.filter((p) => t.playerIds.includes(p)).length;
    const most = teams.find((t) => on(t) > on(team));
    if (most) throw new Error(`the ${s.shirt} side has more ${most.name} players than ${team.name} players`);
    return { name: team.name, colorValue: SHIRTS[s.shirt], playerIds, teamId: team.id };
  });
  const events = [];
  const score = {};
  if (draft && (sheet.baskets || []).length) throw new Error('--ai and --by-hand are for games without an answer sheet yet');
  if (forAi && parts.length > 1) throw new Error('the AI works on one video per game');
  for (const b of sheet.baskets || []) {
    const team = sheet.sides.findIndex((s) => s.shirt === b.team);
    const scorer = find(b.scorer);
    if (!sides[team].playerIds.includes(scorer)) throw new Error(`${b.t}: ${b.scorer} isn't on the ${b.team} side`);
    const type = { 1: 'ftMade', 2: 'insideMade', 3: 'outsideMade' }[b.points];
    const shot = { id: crypto.randomUUID(), gameId: id, team, playerId: scorer, type, points: b.points, at: at(b) };
    events.push(shot);
    b.shotId = shot.id;
    score[b.team] = (score[b.team] || 0) + b.points;
    if (b.assist && b.assist !== 'none') {
      const passer = find(b.assist);
      if (!sides[team].playerIds.includes(passer) || passer === scorer) throw new Error(`${b.t}: check the assist by ${b.assist}`);
      events.push({ id: crypto.randomUUID(), gameId: id, team, playerId: passer, type: 'assist', points: 0, linkedId: shot.id, at: at(b, 0.5) });
    }
  }
  for (const s of draft ? [] : sheet.sides) {
    if ((score[s.shirt] || 0) !== sheet.final_score[s.shirt]) {
      throw new Error(`baskets add up to ${JSON.stringify(score)}, not ${JSON.stringify(sheet.final_score)}`);
    }
  }
  events.sort((a, b) => a.at.localeCompare(b.at));
  const last = draft ? null : Math.max(...sheet.baskets.map((b) => momentOf(b)));
  const videos = parts.map((p, i) => {
    const vid = p.url.match(/(?:youtu\.be\/|v=)([A-Za-z0-9_-]{11})/)[1];
    return { id: crypto.randomUUID(), url: `https://youtu.be/${vid}`, videoId: vid, title: p.title || null, anchorMs: anchors[i],
      ...(p.seconds ? { durationSec: p.seconds } : {}) };
  });
  return {
    id, gameDayId: day.id, number: sheet.number, teams: sides,
    rules: { scoring: 'standard', targetScore: sheet.to || 11, winByTwo: false, minutes: null },
    status: draft ? 'draft' : 'finished', createdAt: local(start), startedAt: local(start),
    endedAt: draft ? null : local(new Date(sheet.end ? momentOf({ t: sheet.end, part: parts.length }) : last + 2000)),
    clockRemainingMs: null, clockStartedAt: null, mvpOverrideId: null,
    videos,
    events,
  };
}

(async () => {
  await signInWithEmailAndPassword(auth, email, env.NONG9_STATS_PASSWORD || '');
  try {
    const inv = (await getDoc(doc(db, 'invites', code.toUpperCase()))).data();
    if (!inv) throw new Error("that invite code doesn't work");
    const base = `crews/${inv.crewId}`;
    const all = async (c) => (await getDocs(collection(db, `${base}/${c}`))).docs.map((d) => d.data());
    const players = (await all('players')).filter((p) => !p.archived);
    const teams = (await all('teams')).filter((t) => !t.archived);
    const days = await all('gameDays');
    const games = await all('games');
    const name = Object.fromEntries(players.map((p) => [p.id, p.name]));
    const batch = writeBatch(db);
    const attendees = new Map();

    for (const f of files) {
      const sheet = JSON.parse(fs.readFileSync(f, 'utf8'));
      const onDate = days.filter((d) => d.date.startsWith(sheet.date));
      if (onDate.length !== 1) throw new Error(`expected one run on ${sheet.date}, found ${onDate.length}`);
      const day = onDate[0];
      const there = games.find((g) => g.gameDayId === day.id && g.number === sheet.number);
      const fill = finishDraft && !draft && there?.status === 'draft' && !(there.events || []).length && !there.aiDraft;
      if (there && !fill) {
        throw new Error(`the ${sheet.date} run already has a Game ${sheet.number}; nothing was added`);
      }
      const g = build(sheet, players, teams, day, there?.id);
      if (fill) {
        console.log(`  finishes the waiting AI draft of Game ${sheet.number} and cancels its AI job`);
        batch.delete(doc(db, `${base}/aiJobs/${g.id}`));
      }
      games.push(g);
      console.log(`${sheet.date} Game ${g.number}${forAi ? ' (AI draft)' : byHand ? ' (draft to type in)' : ''}: ${g.teams.map((t, i) => `${t.name} (${sheet.sides[i].shirt})${draft ? '' : ` ${sheet.final_score[sheet.sides[i].shirt]}`}`).join(' - ')}`);
      g.teams.forEach((t) => {
        const subs = !t.teamId ? [] : t.playerIds.filter((p) => !teams.find((x) => x.id === t.teamId).playerIds.includes(p));
        console.log(`  ${t.name}: ${t.playerIds.map((p) => name[p] + (subs.includes(p) ? ' (sub)' : '')).join(', ')}`);
      });
      if (g.videos.length > 1) g.videos.forEach((v, i) => console.log(`  video ${i + 1}: ${v.url} (${v.title}) from ${local(new Date(v.anchorMs)).slice(11, 19)}`));
      (sheet.baskets || []).forEach((b) => {
        const shot = g.events.find((e) => e.id === b.shotId);
        const ast = g.events.find((e) => e.linkedId === shot.id);
        console.log(`  ${b.part ? `[video ${b.part}] ` : ''}${b.t} ${b.team} ${name[shot.playerId]} ${shot.points}${ast ? ` (assist ${name[ast.playerId]})` : ''}`);
      });
      const here = attendees.get(day.id) || new Set(day.attendeeIds || []);
      const before = here.size;
      g.teams.flatMap((t) => t.playerIds).forEach((p) => here.add(p));
      attendees.set(day.id, here);
      if (here.size > before) console.log(`  also checks in ${here.size - before} player(s) for that run`);
      batch.set(doc(db, `${base}/games/${g.id}`), { ...g, updatedAt: serverTimestamp() });
      if (forAi) {
        // What the app's "Make stats with AI" button writes.
        batch.set(doc(db, `${base}/aiJobs/${g.id}`), { gameId: g.id, videoId: g.videos[0].id, state: 'queued', step: 'roster', requestedAt: serverTimestamp() });
        console.log('  queues its AI job');
      }
    }
    for (const [id, here] of attendees) {
      if (here.size !== (days.find((d) => d.id === id).attendeeIds || []).length) {
        batch.update(doc(db, `${base}/gameDays/${id}`), { attendeeIds: [...here], updatedAt: serverTimestamp() });
      }
    }
    if (!apply) { console.log('preview only: nothing was added (use --apply)'); return; }
    await batch.commit(); // all the games, or none
    console.log(`added ${files.length} game(s)`);
  } finally {
    await signOut(auth);
  }
  process.exit(0);
})().catch((e) => { console.error('failed:', e.code || e.message); process.exit(1); });
