# AI stats from game videos: testing by hand

Gemini watches a public YouTube video of one game and writes the play-by-play;
we grade it against the game as scored in the app.

The app does this by itself now: **Make stats with AI** on a game's page runs the
pipeline in `functions/` through `worker/run_ai_jobs.cjs` (see
[AI stats from video](../../README.md#ai-stats-from-video)). The scripts here are
for trying models and prompts, grading them, and adding games from answer sheets
(`add_game.cjs`).

**Privacy:** Gemini only sees player IDs (BLACK-1, WHITE-3…), never names. The
ID → name maps, photos, crew snapshots and all results stay in the git-ignored
`tool/ai/photos/` and `tool/ai/out/`. On Gemini's free tier Google may use what's
sent to improve its products; that's the public video, photos and descriptions.

## Setup (once)
```bash
python3 -m venv tool/ai/.venv && tool/ai/.venv/bin/pip install -r tool/ai/requirements.txt
```
`GEMINI_API_KEY` goes in `.env` at the repo root (git-ignored).

## Each game day
1. **Photos:** in the app, open the run → **Check-in photos** → one photo of
   each player from the front (full body, shoes visible). Admins and scorekeepers only; deleted
   after 30 days. (Or drop files in `tool/ai/photos/<YYYY-MM-DD>/` named by player:
   `Jay_front.jpg`, `Jay_back.jpg`; group photos: `group_black.jpg` plus a
   line in `groups.txt`: `group_black.jpg: Jay, Sam, Danny`, left to right.)
   Screenshots from the night's own videos can be saved with the view `video`; the AI uses those instead of a
   player's check-in photo, because they show what the player wore in the game.
2. **Line-ups and photos from the app:**
   `NODE_PATH=tool/rules-test/node_modules node tool/ai/fetch_games.cjs <invite code> <YYYY-MM-DD>`
   Photos download into `tool/ai/photos/<date>/` when `.env` has a scorekeeper login
   (`NONG9_STATS_LOGIN=stats`, `NONG9_STATS_PASSWORD=...`; a shared login the admin
   makes under Members & roles). Without it, it joins briefly as a view-only guest
   and gets only the line-ups.
3. **Roster from the photos** for the game on the video:
   `tool/ai/.venv/bin/python tool/ai/photo_roster.py <video> --photos tool/ai/photos/<date> --crew tool/ai/out/crew_<date>.json --game <n>`
4. **Play-by-play:** `python3 tool/ai/playbyplay.py <video>` (`--dry-run` shows what's sent).
5. **Close-up re-check** of each basket: `python3 tool/ai/verify.py <video> tool/ai/out/<plays>.json`
   (`--only mm:ss` for one basket). It asks whether each shot really went in (a miss logged as a make
   becomes a miss again) and compares the players' score calls with the baskets: a gap is flagged as
   `CHECK: between 02:42 and 05:24 ... 3 point(s) more` (usually a basket cut from the video).
6. **Into the app for review:** the AI's baskets become a draft game that a scorekeeper checks on the
   phone (run → the game → Review: ▶ to each basket, ✓ / ✕ / fix, add what it missed). Nothing counts
   in the stats until they tap Finish review.
   `NODE_PATH=tool/rules-test/node_modules node tool/ai/push_draft.cjs tool/ai/out/<plays>_verified.json --code <invite> --date <YYYY-MM-DD> --game <n> --team black="Team A" --team white="Team B"`
   (a dry run; add `--apply` to write). It uses the run and game if they exist (never a game that
   already has plays), links the video so 0:00 is tip-off, and maps roster IDs to players by name.
7. **Grade** against a confirmed answer key (`tool/ai/out/truth_<video id>.json`):
   `cd tool/ai/out && python3 ../grade.py truth_<id>.json names_<id>.json <plays>.json ...`

Without photos, `roster.py <video>` has Gemini describe the players from the video itself.

Filming tip: the people filming sometimes stop recording or look away, so a basket can be missing
from the video. Calling the score out loud after every basket is what lets the AI notice.

## Results so far

Dec 1 Game 5 (9 baskets), Gemini Helium, run from the app and checked by a scorekeeper:
| Baskets found | Right scorer | Right 2/3 | Assists | Score |
|---|---|---|---|---|
| 9/9 | 9/9 | 9/9 | 7/9 | 12–7 (exact) |

Dec 8 Game 2 (10 minutes, 5 baskets, one of them cut from the video), Gemini 4 Hydrogen:
| Pass | Baskets found | Right scorer | Right 2/3 | Assists | Mistakes |
|---|---|---|---|---|---|
| Play-by-play | 4/5 (the 5th was cut) | 4/4 seen | 4/4 | 4/4 | turned a miss into a make to fit the "5-2" call |
| + re-check ("did it go in?") and score-call check | 4/5 | 4/4 seen | 4/4 | 4/4 | none; flagged the 3 missing points between 2:42 and 5:24 |

Dec 8 Game 8 (was "game 1"; 5 minutes, 8 baskets):
| Model | Baskets found | Right scorer | Right 2/3 | Score |
|---|---|---|---|---|
| Gemini 4 Hydrogen | 8/8 | 5/8 | 8/8 | 13–6 (exact) |
| Hydrogen + close-up re-check | 8/8 | 6/8 | 7/8 | 12–6 |
| Gemini 3.8 Flash | 5/8 | 2/8 | 3/5 | 12–2 |
| Gemini Flash Latest | 5/8 | 4/8 | 3/5 | 9–2 |
