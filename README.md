# Nong9 Live 🏀

Scorekeeper, stat tracker and highlight finder for a weekly pickup run or a
community league with a fixed crew. Score games live, type them in later, or let
an AI draft the stats from the game's YouTube video.

- **Android:** [download the latest APK](https://github.com/mikeylim/Nong9Live/releases/latest/download/nong9live.apk)
- **iPhone or computer:** open https://nong9-live.web.app
- **What changed:** [version history](#version-history) below, full notes on the
  [Releases page](https://github.com/mikeylim/Nong9Live/releases)

## Features

### Game days and teams

- **Runs:** one "run" per game day, with the date, gym, who showed up and any
  number of games. Each run shows its scores, a team results table, day leaders
  (sort by W-L, PTS or AST) and the Day MVP.
- **Set teams:** make your teams once, with a name, color and players. They get
  standings (GP, W, L, WIN%, +/-), a team page with every game by date, and can be
  retired when a new season starts.
- **Game setup:** tap two teams for the matchup and only the players who are
  there get filled in. It suggests who's up next: the winner stays and the team
  that has waited longest comes on. No set teams? Use ⚖️ **Balance** (points,
  assists, win rate, guards and bigs) or 🎲 **Random**, 5 on 5 by default.
- **Shirts:** games are black vs white. The winner keeps its shirt, and
  **Swap shirts** flips them.
- **Subs:** a side plays as the team most of its players are on, so the win or
  loss goes to the right team.
- **Game numbers** can be set to match the video titles, and can skip.

### Three ways to record a game

| | How it works |
|---|---|
| **Live** | Jumbotron scoreboard: tap a player, then +1/+2/+3, a miss, assist, turnover, foul or airball. Asks "Assisted by?" after a basket (optional). Undo, subs mid-game, optional game clock, "first to N" with win by 2. Standard **2s & 3s** or streetball **1s & 2s**. |
| **Typed in later** | *Start a game → Played already? Add its stats → Type in the baskets.* Add baskets one at a time while the video plays, or paste a list with one per line, like `0:35 Jay 2 (Sam)`. Misspelled names are pointed out before anything is added. |
| **AI draft** | Add the YouTube link and tap **Make stats with AI**. It drafts every basket, scorer and assist, and a scorekeeper checks them. Nothing counts until the review is finished. See [AI stats from video](#ai-stats-from-video). |

Any finished game can be fixed later (baskets, times, teams, shirts, number,
MVP), and all stats recalculate.

### Game page and video

- Final score, automatic MVP (can be changed), box score per team, share as
  text, and a play-by-play from the first basket to the last.
- **Next game:** winner stays, run it back, or new teams.
- **YouTube:** each game has its own video, in one or more parts. Sync it once
  on any basket and every play becomes a tap-to-jump moment. Filter by player to
  see all of someone's baskets, or press and hold a play to fix its time.

### Players and stats

- **Profiles:** photo or custom cartoon avatar, nickname, jersey number,
  positions, height and weight, shooting hand, bio. Sort the crew by team, name
  or stats.
- **Player page:** totals and averages with crew rank, career highs,
  streaks, points created, game winners, last 5 games, who sets up whom, best
  teammates, record against each team, points chart, game log.
- **Play style and scouting report** are worked out from recorded games and
  appear after 3 games (*Minimum games for averages* in Settings).
- **Leaderboards:** total points, total assists, threes made, wins, PPG, APG,
  WIN% and games played, for all time, the last 2 weeks or the last 30 days.
  Single-game records list everyone who is tied.
- **Rebounds, steals and blocks** are added from the video after the game: open
  a game's menu (⋮) → *Tag rebounds, steals & blocks*, press play, and tap a
  player's REB, STL or BLK button as it happens. If the AI has watched the
  game, it starts with the plays the AI saw instead: the video jumps to each
  one, you tap who it was (or *Doesn't count*), then add any it missed. Tap
  **Done** when you've finished that game: it counts from then on, and averages
  only use the games that are done. They're hidden everywhere until you turn
  them on in Settings.
- **Left to check** (scorekeepers, on the Runs page) lists every game that still
  needs its rebounds, steals and blocks, with how many plays are left in each,
  the shortest first.

### Ref mode

- **Soundboard:** whistle, swish, airball, brick, block, travel, buzzer and
  more, plus a 24/14 shot clock with countdown beeps.
- **Announcer:** calls plays out loud ("Jay for three!", "Game point, Black!")
  and says anything you type. The same sounds play by themselves while scoring;
  turn them off in Settings.

### Data

- **In a crew:** everyone sees the same games and stats, on Android or in a
  browser. Scoring works with no signal and syncs later.
- **Without an account:** everything stays on the one phone.
- Export or restore a backup file (photos included), or load demo data to try
  the app out.

## Run it

```bash
flutter pub get
flutter run          # phone plugged in with USB debugging, or an emulator
```

### Tests

```bash
flutter analyze && flutter test                          # app
cd tool/rules-test && npm install && npm test            # security rules (local emulator)

python3 -m venv functions/venv && functions/venv/bin/pip install pytest   # once
functions/venv/bin/python -m pytest -q functions/tests   # AI pipeline (no API key needed)
```

End-to-end test against the real Firebase project (makes throwaway accounts,
then deletes them). Use an emulator, not a phone with your own data on it:
`flutter test integration_test/cloud_e2e_test.dart -d <emulator>`.

### Install on an Android phone

**Without a cable:** open the
[download link](https://github.com/mikeylim/Nong9Live/releases/latest/download/nong9live.apk)
on the phone, open the file, and allow "install unknown apps" if Android asks.

**With a cable** (USB debugging on, phone unlocked):

```bash
adb devices                                  # the phone should be listed as "device"
curl -L -o ~/Downloads/nong9live.apk https://github.com/mikeylim/Nong9Live/releases/latest/download/nong9live.apk
adb install -r ~/Downloads/nong9live.apk     # -r updates the app and keeps its data
```

**Your own build,** to try changes before a release:

```bash
flutter build apk --release --split-per-abi --target-platform android-arm64
adb install -r build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
```

- Always use split builds. Their version codes are 2000 higher than plain
  builds, so a plain build can't install over a released one.
- Don't use `flutter install`: it removes the app first, which erases anything
  kept only on that phone.
- Release builds are signed with the debug key of the computer that made them. A
  build from another computer won't install over them. Set up a proper signing key
  before publishing to the Play Store.

### Publish a new version

```bash
tool/release_android.sh <x.y.z> <notes.md>   # bumps the version, tests, builds, pushes, makes the GitHub release
tool/deploy_web.sh                           # website (add --rules to also publish firestore.rules)
```

The download link always serves the newest release. The APK is on GitHub because
Firebase Hosting's free plan doesn't allow `.apk` files.

## Project layout

```
lib/
  main.dart, app.dart          app start, providers, bottom tabs
  models/                      Player, Team, GameDay, Game, GameEvent, VideoLink, AiDraft, AppSettings
  data/                        AppStore (Hive, in-memory + write-through), backup, photos, demo data
  cloud/                       sign-in, crews, Firestore sync, check-in photos, AI jobs
  logic/                       stats engine, scoring rules, play style, team balancer, typed-in baskets, draft review
  services/                    sounds, voice clips, announcer
  screens/                     auth, runs, game, review (AI drafts), players, teams, stats, ref, video, settings
  widgets/                     shared UI (avatars, game cards, box score, standings, basket editor)
functions/                     AI pipeline in Python: video -> play-by-play -> re-check -> draft
worker/                        runs queued AI jobs (GitHub Actions, or by hand)
.github/workflows/             the AI worker's schedule
firestore.rules                who can read and change what
assets/                        sounds, announcer clips, fonts, icon
tool/                          release and deploy scripts, sound/voice/icon generators, rules tests
tool/ai/                       scripts for testing and grading the AI by hand (own README)
test/, integration_test/       unit, widget and end-to-end tests
```

**How stats work:** a game stores only its play-by-play (`GameEvent`s). Scores,
box scores, careers, leaderboards and records are all derived from those events,
so **undo** is just deleting an event, and fixing an old game recalculates
everything.

## AI stats from video

1. A scorekeeper adds a game's YouTube link, checks the line-ups and shirts, and
   taps **Make stats with AI**. The video has to be public.
2. The app queues a job in Firestore. A GitHub Actions workflow
   (`.github/workflows/ai-worker.yml`) looks for new jobs about every 15 minutes.
3. Gemini watches the video in steps: who's who, the play-by-play, then a
   close-up re-check of each basket.
4. The result comes back as an **AI draft**. A scorekeeper jumps to each basket
   in the video and accepts it, fixes it or rejects it, and adds any that were
   missed. Warnings point out where points seem to be missing.
5. **Finish review** adds the game to the stats.

**Finished games** that were scored live or typed in can get a list of rebounds,
steals and blocks to check, without touching their score:
`tool/ai/queue_lists.cjs` asks for them, and the worker makes up to six a day,
after any new games. With check-in photos the list has names; without them,
players are named by the baskets they're known to have made, and unclear ones are
left for a person to pick.

**Telling players apart:** there are no jersey numbers to read, so the AI goes
by looks. **Check-in photos** on the run's page (one per player, from the front,
full body, shoes visible) let the draft come back with names. Without them, the
scorekeeper matches each described player to a name first, under **Who's who**.
On Android the app helps with pictures: it plays the video to the moments the AI
picked and shows two pictures of each player, from different parts of the game.
The box around the player is approximate. These pictures stay on the phone. On
the web, tap ▶ to see the same moments in the video.

**Privacy:** Gemini gets the public video, the photos and codes like `BLACK-1`,
never names. Photos are shrunk and stripped of location data on the phone, are
visible only to admins and scorekeepers, and are deleted after 30 days. On
Gemini's free plan, Google may use what it's sent to improve its products.

**Limits:** the free plan covers a few games a day; the rest wait and continue
by themselves.

**Keeping the worker going:** GitHub skips most runs of a frequent schedule, so
each round of the workflow starts the next one after a pause. The pause is a
15-minute wait timer on the `ai-worker-pause` environment (repository Settings →
Environments; without the timer, only the schedule is left). An hourly schedule
starts it again if a round is lost. `gh workflow disable ai-worker.yml` stops it.

**Setup:** add three repository secrets, `GEMINI_API_KEY`, `NONG9_STATS_LOGIN`
and `NONG9_STATS_PASSWORD` (a shared scorekeeper login; the worker serves the
crews it belongs to). To run queued jobs now instead of waiting, put the same
three in `.env` and run:

```bash
npm ci --prefix tool/rules-test
NODE_PATH=tool/rules-test/node_modules node worker/run_ai_jobs.cjs
```

`functions/main.py` runs the same steps as a Cloud Function, for a project on
Firebase's paid plan. It isn't deployed here.

## Announcer voice (ElevenLabs)

The commentator lines are real-sounding clips generated **once** with
ElevenLabs and bundled in `assets/voice/`. Playing them costs nothing and works
offline. Anything without a clip falls back to the phone's text-to-speech.

```bash
# needs ELEVENLABS_API_KEY=... in .env (git-ignored)
python3 tool/generate_voice.py --dry-run                     # show cost first
python3 tool/generate_voice.py --players "Jay Park=J-Splash, Danny Kim"
python3 tool/generate_voice.py --backup nong9live-backup.json   # whole roster from an app backup
```

- **Player names:** ~7 lines per player (~200 credits each), e.g. "J-Splash for three!".
  The app uses a player's own clip about 2 out of 3 times and a generic call otherwise.
  Names must match the player's full name in the app. The script speaks the nickname,
  or the first name if there's no nickname.
- **Re-runs only pay for new or changed lines.** The generic pack (69 clips) cost 1,700 credits.
- **Changing the voice:** `--voice <voice_id> --force`, then rebuild. On the free plan the API can
  use only ElevenLabs' built-in voices (default: Adam). Voice Library voices such as
  "Sam – Engaging Game Narrator" or "David – Sports Arena Announcer" need a paid plan.
  A custom designed voice needs the *Voice Generation* permission on the API key.
- Edit the lines in `LINES` / `PLAYER_LINES` inside the script. `[excited]`, `[shouting]`
  and `[laughs]` are v3 audio tags.
- Free-plan audio is for non-commercial use. Settings credits ElevenLabs.

## Crews: shared stats in the cloud

Create or join a **crew**; everyone in it sees the same runs, games, players
and stats, on their phone or in a web browser (https://nong9-live.web.app).
Or skip sign-in and use the app on one phone only.

Three ways in:

- **Google, or username/email + password:** for admins and anyone who wants
  their own login. A username (like `jay23`) needs no email, but can't get a
  reset link.
- **Shared login:** an admin makes one under Settings → Members & roles →
  *Add a shared login* (e.g. username `scorer`, role Scorekeeper) and sends it
  to the people keeping score. Change its password there if it leaks; everyone
  on the old one is signed out within the hour.
- **Guest:** open the invite link, type your name, done. View only, no password.
  Clearing the browser means tapping the link again. On an iPhone, add the page
  to the home screen first and join from the icon (the page shows how), because
  the icon keeps its own login.

How it works:

- **Roles:** *Admin* (invites people, sets roles), *Scorekeeper* (creates runs
  and games, keeps score, edits players and teams), *Member* (sees everything,
  including live scores, but can't change anything). The security rules in
  `firestore.rules` enforce this on the server, not just in the app.
- **Inviting:** Settings → Invite people → share the link
  (`https://<project>.web.app/?join=CODE`) or the 6-letter code.
- **Offline:** scoring works with no signal; changes sync when you reconnect.
- **Bringing existing data:** when creating a crew you can upload what's
  already on your phone.

### Firebase setup (once)

The free Spark plan is enough.

```bash
firebase login                                  # or: firebase login --reauth
flutterfire configure --project=<project-id> --platforms=android,web
firebase deploy --only firestore:rules --project <project-id>
flutter build web --release && firebase deploy --only hosting --project <project-id>
```

Then in the Firebase console → Authentication → Sign-in method, turn on
**Email/Password** (usernames use it too), **Anonymous** (guests) and **Google**.
For Google sign-in on Android, add the signing key's SHA-1 (Project settings →
Android app).

## Customizing

- **Sounds:** edit the recipes in `tool/generate_sounds.py`, then
  `python3 tool/generate_sounds.py`. Or drop in your own WAV with the same file name.
- **Icon:** `python3 tool/generate_icon.py && dart run flutter_launcher_icons`.
- **Colors / fonts:** `lib/theme/app_theme.dart`.
- **Announcer lines:** `lib/services/announcer.dart` and the pads in `lib/screens/ref/ref_screen.dart`.

## Notes & limitations

- Built against Flutter 3.38 / Dart 3.10. Some dependencies are pinned below
  their latest versions because the newest ones need a newer Flutter.
  `flutter upgrade` and then `flutter pub upgrade` will lift them.
- Used on Android and on the web. The iOS project is configured (photo/camera
  permissions, icon) but has never been built, so iPhones use the website.
- Video sync assumes one continuous recording per video. If the camera was
  stopped mid-game, add the parts to the game separately and sync each one.
- The AI can only log what the video shows. Calling the score out loud after
  every basket helps it notice one the camera missed.

## Version history

The main change in each version. Full notes are on the
[Releases page](https://github.com/mikeylim/Nong9Live/releases) from 1.3 on.

| Version | Date | What's new |
|---|---|---|
| 1.22 | Jan 1, 2027 | **Left to check:** a list of the games that still need their rebounds, steals and blocks, the shortest first. AI stats start within about 20 minutes instead of a few hours. |
| 1.21 | Dec 29, 2026 | **Check the AI's rebounds, steals and blocks** instead of tagging a game from scratch: the video jumps from play to play and one tap says who it was. The tagging screen shows what counts as a rebound. |
| 1.20 | Dec 29, 2026 | **Tag rebounds, steals and blocks** while a game's video plays. Games nobody has tagged are left out of those averages. On the website, tapping a play now jumps to it in the video. |
| 1.19 | Dec 28, 2026 | **Who's who** in an AI draft shows pictures of each player, taken from the video. A sub who isn't in the line-up can be added there. Win rates on the Teams page. |
| 1.18 | Dec 24, 2026 | More player stats (points created, crew rank, last 5 games, who sets up whom, record against each team, late points). Sides are named after the team with the most players. Tied records are all listed. Play-by-play runs first basket to last. |
| 1.17 | Dec 23, 2026 | Leaderboards for total points and total assists. Synced videos open straight on their plays. |
| 1.16 | Dec 22, 2026 | Type in or paste a game that was already played. Edit baskets and times on finished games. Stats for the last 2 weeks or 30 days. |
| 1.15 | Dec 22, 2026 | Team results for each night, play style chart and scouting report from real games, one check-in photo per player. Rebounds, steals and blocks became optional. |
| 1.14 | Dec 22, 2026 | Sort players by team or stats. Simpler leaderboards. |
| 1.13 | Dec 22, 2026 | Sort the day leaders by wins, points or assists. |
| 1.12 | Dec 19, 2026 | Fix the teams and shirts on any game. Better suggestions when adding past games. |
| 1.11 | Dec 17, 2026 | **Make stats with AI** from a game's YouTube video. |
| 1.10 | Dec 17, 2026 | Review AI drafts in the app before they count. |
| 1.9 | Dec 15, 2026 | Black and white shirts tracked per game; the winner keeps its shirt. |
| 1.8 | Dec 15, 2026 | Set teams with standings and team pages. |
| 1.7 | Dec 14, 2026 | Reliable video times; pin a play to its moment in the video. |
| 1.6 | Dec 14, 2026 | Custom game numbers to match the videos. |
| 1.5 | Dec 12, 2026 | Each game has its own video. |
| 1.4 | Dec 10, 2026 | Check-in photos. |
| 1.3 | Dec 10, 2026 | Crews: cloud sync, roles, guest links and the website. |
| 1.2 | Nov 17, 2026 | Custom cartoon avatars. |
| 1.1 | Nov 17, 2026 | Realistic announcer voice. |
| 1.0 | Nov 17, 2026 | Live scoring, stats, player profiles, video highlights and ref mode. |
