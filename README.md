# Nong9 Live 🏀

Scorekeeper, stat tracker and highlight finder for a weekly pickup run or a
community league with a fixed crew. Teams change every week; the stats follow
each player.

## Features

| Area | What it does |
|---|---|
| **Runs** | One "run" per game day: date, gym, who showed up (whole crew pre-checked), any number of games. History of every run with scores and Day MVP. |
| **Team builder** | Players-per-team stepper, ⚖️ **Balance** (uses points, assists and win rate + spreads guards/bigs), 🎲 **Random**, "Same as last game". Whoever has played the fewest games today gets in first. 🔒 Lock a team for **winner stays**. Shirt-color team names. |
| **Live scorer** | Jumbotron scoreboard, tap a player → action pad (+1/+2/+3, misses, REB, AST, STL, BLK, TO, FOUL, AIRBALL). Asks "Assisted by?" after makes and "Rebound?" after misses (both optional). Undo, full play-by-play with delete, team fouls, optional game clock, "first to N" (+ win by 2) with game-over prompt, subs mid-game, team-only scoring. Supports **2s & 3s** and streetball **1s & 2s**. Screen stays on. |
| **Game summary** | Final score with confetti, auto MVP (Game Score, override-able), box score per team, play-by-play, share as text, **Next game** → winner stays / run it back / new teams. |
| **Players** | Trading-card profiles: photo **or a custom cartoon avatar** (skin, hair, expression, facial hair, glasses/goggles, headband, jersey + number, or 🎲 surprise me), nickname, jersey #, positions (G/F/C), height/weight (cm/kg or ft/lb), shooting hand, strengths & weaknesses, bio. Career splits, streaks, career highs, points created, crew ranks, late points and winning shots, form over the last 5 games, who sets up whom, records against each team, points-per-game chart with dates, a play style and scouting report worked out from recorded games, best teammates (win % together), game log. |
| **Stats** | Leaderboards (total points, total assists, 3PM, W, PPG, APG, WIN%, GP) with podium, and single-game records. Rebounds, steals and blocks are hidden everywhere until you turn them on in Settings. All time / last 2 weeks / last 30 days. |
| **YouTube** | Each game gets its own video: add the link on the game's page and watch it inside the app. **Sync** once (pause on the tip-off, tap Sync) and every play in that game becomes a tap-to-jump moment. Filter by player ("all of Jay's buckets"). Filmed in parts? Add each part. Older runs' run-level videos can be moved into a game. |
| **Ref mode** | Soundboard: whistle, swish/+1/+2/+3, airball (sad trombone), brick, block, steal, travel, timeout horn, crowd, air horn, tip-off, game-over buzzer. 24/14 shot clock with countdown beeps. Text-to-speech announcer ("Jay for three!", "Rejected!", "Game point, Black!") + say-anything box. The same sounds fire automatically while scoring (toggle in Settings). |
| **Data** | Everything stays on the phone (offline at the gym). Export/restore a backup file (photos included) to move phones or hand scoring to someone else. Demo data to try it out. |

## Run it

```bash
flutter pub get
flutter run                      # phone plugged in with USB debugging, or an emulator
flutter test                     # 35 unit + widget tests
```

### Install on your Android phone without a cable

```bash
flutter build apk --release --split-per-abi
```

Copy `build/app/outputs/flutter-apk/app-arm64-v8a-release.apk` to the phone
(Drive, email, chat to yourself), open it, and allow "install unknown apps"
when Android asks. Release builds are currently signed with the debug key,
which is fine for personal sideloading. Set up a proper signing key before
publishing to the Play Store.

## Project layout

```
lib/
  main.dart, app.dart          app start, providers, bottom tabs
  models/                      Player, GameDay, Game (+rules/teams/videos), VideoLink, GameEvent, AppSettings
  data/                        AppStore (Hive, in-memory + write-through), backup, photos, demo data
  logic/                       stats engine, scoring rules, team balancer, YouTube parsing, formatting
  services/                    SoundService (SFX + TTS), Announcer (which sound/line for a play)
  screens/                     runs, game (team builder, live, summary), players, stats, ref, video, settings
  widgets/                     shared UI (avatars, badges, game cards, box score table)
assets/
  sounds/                      synthesized WAVs (see tool/generate_sounds.py)
  fonts/                       Barlow + Barlow Condensed (SIL OFL, see OFL.txt)
  icon/                        app icon (see tool/generate_icon.py)
tool/                          asset generators (pure Python, no dependencies)
test/                          unit + widget tests
```

**How stats work:** a game stores only its play-by-play (`GameEvent`s). Scores,
box scores, careers, leaderboards and records are all derived from those events,
so **undo** is just deleting an event, and fixing an old game recalculates
everything.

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
Or skip sign-in and use the app on one phone only, like before.

Three ways in:

- **Google, or username/email + password:** for admins and anyone who wants
  their own login. A username (like `mike23`) needs no email, but can't get a
  reset link.
- **Shared login:** an admin makes one under Settings → Members & roles →
  *Add a shared login* (e.g. username `scorer`, role Scorekeeper) and sends it
  to the people keeping score. Change its password there if it leaks; everyone
  on the old one is signed out within the hour.
- **Guest:** open the invite link, type your name, done. On an iPhone,
  add the page to the home screen first and join from the icon (the page shows
  how): the icon keeps its own login. View only, no
  password. Clearing the browser means tapping the link again.

- **Roles:** *Admin* (invites people, sets roles), *Scorekeeper* (creates runs
  and games, keeps score, edits players), *Member* (sees everything, including
  live scores, but can't change anything). The security rules in
  `firestore.rules` enforce this on the server, not just in the app.
- **Inviting:** Settings → Invite people → share the link
  (`https://<project>.web.app/?join=CODE`) or the 6-letter code.
- **Offline:** scoring works with no signal; changes sync when you reconnect.
- **Check-in photos:** on a run's page, admins and scorekeepers take one
  photo of each player from the front (full body, shoes visible) for the AI that reads game
  videos (`tool/ai/`). Shrunk and stripped of location data on the phone, visible
  only to admins and scorekeepers, deleted after 30 days.
- **Bringing existing data:** when creating a crew you can upload what's
  already on your phone.

### Firebase setup (once)

```bash
firebase login                                  # or: firebase login --reauth
flutterfire configure --project=<project-id> --platforms=android,web
firebase deploy --only firestore:rules --project <project-id>
flutter build web --release && firebase deploy --only hosting --project <project-id>
```

Then in the Firebase console → Authentication → Sign-in method, turn on
**Email/Password** (usernames use it too), **Anonymous** (guests) and **Google**. For Google sign-in on Android, add the
signing key's SHA-1 (Project settings → Android app).

Redeploying the website: `tool/deploy_web.sh` (add `--rules` to also publish
`firestore.rules`). Firebase Hosting's free plan doesn't allow `.apk` files,
so the Android app is shared through GitHub Releases instead:
https://github.com/mikeylim/Nong9Live/releases/latest/download/nong9live.apk.
Publish a new one with `tool/release_android.sh <x.y.z> <notes.md>` (bumps the
version, tests, builds, pushes and uploads `nong9live.apk`).
Always use split builds: they get version codes 2000 higher than plain builds,
so a plain build can't install over a split one without uninstalling (which
erases anything kept only on that phone).

Rules tests (local emulator, no project needed):
`cd tool/rules-test && npm install && npm test`.

End-to-end test against the real project (makes throwaway accounts, then
deletes them): `flutter test integration_test/cloud_e2e_test.dart -d <android device>`.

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
- Verified on Android (emulator, API 36). The iOS project is configured
  (photo/camera permissions, icon), but it hasn't been built because Xcode
  isn't installed on this machine.
- Data lives on one phone. If several people need to score or view live,
  the next step is cloud sync (e.g. Firebase). Every model is already plain
  JSON, so that's a contained change in `AppStore`.
- Video sync assumes one continuous recording per video. If the camera was
  stopped mid-game, add the parts to the game separately and sync each one.
