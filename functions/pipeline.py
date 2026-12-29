"""The AI stats pipeline: prompts, parsing and the draft, with no Firebase or network code.

A job runs in steps, one Cloud Function run each (a run must finish within 9 minutes):

  roster   who's who: from check-in photos (players known) or from the video (codes only)
  plays    the play-by-play of the whole video
  recheck  a close look at each basket: did it really go in, who shot, who passed
  draft    the AI draft a scorekeeper reviews in the app

A finished game can get only the list of rebounds, steals and blocks to check: roster and plays, no draft.

Player names never reach Gemini: it sees codes such as BLACK-2, and check-in photos labelled with
those codes. Names are only put into a finished game's list, after Gemini has answered.
"""
from __future__ import annotations

import json
import re
import uuid
from datetime import datetime, timezone

MODEL = 'gemini-helium'  # free tier, same price as Gemini 4 Hydrogen (switched 2026-12-22)
CLIPS_PER_REQUEST = 8  # close-up clips sent together in one re-check request

MADE = ('insideMade', 'outsideMade', 'ftMade')
MISS_OF = {'insideMade': 'insideMiss', 'outsideMade': 'outsideMiss', 'ftMade': 'ftMiss'}
TYPES = ['insideMade', 'insideMiss', 'outsideMade', 'outsideMiss', 'ftMade', 'ftMiss',
         'rebound', 'assist', 'steal', 'block', 'turnover', 'foul']

# The app's shirt colours (lib/models/game.dart teamColorPresets).
SHIRTS = {'white': 0xF1F1F1, 'black': 0x2B2B2B, 'red': 0xE53935, 'blue': 0x1E88E5, 'green': 0x43A047,
          'yellow': 0xFDD835, 'orange': 0xFF6B1A, 'purple': 0x8E24AA, 'gray': 0x9E9E9E, 'navy': 0x283593}


class JobError(Exception):
    """A problem the scorekeeper can fix (shown in the app as is)."""


# ---------------------------------------------------------------- basics

def shirt_name(color_value: int) -> str:
    """The nearest shirt colour name for a side's colour."""
    rgb = [(color_value >> s) & 0xFF for s in (16, 8, 0)]
    return min(SHIRTS, key=lambda k: sum((a - ((SHIRTS[k] >> s) & 0xFF)) ** 2 for a, s in zip(rgb, (16, 8, 0))))


def secs(t: str) -> float:
    """'02:09' or '1:02:09' or '02:09.5' -> seconds."""
    total = 0.0
    for part in str(t).split(':'):
        total = total * 60 + float(part)
    return total


def mmss(s: float) -> str:
    return f'{int(s // 60):02d}:{int(s % 60):02d}'


def youtube_id(url: str) -> str:
    m = re.search(r'(?:youtu\.be/|v=|/shorts/|/live/)([A-Za-z0-9_-]{11})', url or '')
    if not m:
        raise JobError(f"That doesn't look like a YouTube link: {url}")
    return m.group(1)


def parse_json(text: str) -> dict:
    """Gemini's JSON, with or without a ```json fence. Sometimes something follows the answer: a stray bracket
    (ignored), or a second object with the rest of the fields or players (added; what came first is kept)."""
    t = re.sub(r'^```(?:json)?\s*', '', text.strip())
    decoder = json.JSONDecoder()
    answer, end = decoder.raw_decode(t)
    while isinstance(answer, dict) and (gap := re.compile(r'[\s,]*(?=\{)').match(t, end)):
        try:
            more, end = decoder.raw_decode(t, gap.end())
        except json.JSONDecodeError:
            break
        players = answer.get('players')
        if isinstance(players, list) and isinstance(more.get('players'), list):
            have = {p.get('id') for p in players}
            players += [p for p in more['players'] if p.get('id') not in have]
        answer = {**more, **answer}
    return answer


def points_for(rules: dict) -> tuple[int, int]:
    """(inside, outside) points for the game's scoring."""
    return (1, 2) if rules.get('scoring') == 'streetball' else (2, 3)


def side_shirts(game: dict) -> list[str]:
    shirts = [shirt_name(int(t.get('colorValue', 0x9E9E9E))) for t in game['teams']]
    if shirts[0] == shirts[1]:
        raise JobError('Both teams have the same shirt colour in this game. Set each team\'s shirt in the app '
                       '(the colour bar on the game) and try again.')
    return shirts


def team_key(label: str) -> str:
    """Gemini's team label ('black', 'black / dark', 'dark (black...)') -> a shirt name."""
    word = re.split(r'[\s/(,]+', (label or '').strip().lower())[0] if label else ''
    return {'dark': 'black', 'light': 'white', 'grey': 'gray'}.get(word, word)


# ---------------------------------------------------------------- the rules Gemini gets

def basketball_rules(inside: int, outside: int, to: int | None) -> str:
    return f"""HOW TO SCORE THIS GAME (read carefully: most mistakes come from calling a miss a make)
- A basket counts ONLY if you see the ball go DOWN THROUGH the hoop: the net moves and the ball drops out of the
  bottom of the net. Touching the rim, rolling on it, hitting the backboard or bouncing off is a MISS, even on an
  easy layup, a tip-in or a putback. Layups are missed often in pickup; never assume a close shot went in.
- After a made basket the OTHER team gets the ball (they take it out or check it). So what happens next tells you:
  if the shooting team still has the ball right after (an offensive rebound, a putback), the shot MISSED; if the
  other team calmly brings the ball up from under the basket, it went in. After a miss, players fight for the
  rebound and play goes on. Use this whenever the rim isn't clearly visible.
- If you still can't tell, log it as a make with confidence "low" so a person checks it. Never "high" unless
  you saw the ball go through.
- Inside the arc = {inside} point{'s' if inside != 1 else ''}, behind the arc = {outside} points (feet behind the
  line when the ball leaves the hand). Free throws are rare.{f' The game is to {to}.' if to else ''}
- The players call the score out loud; each call should go up by exactly the basket just scored. Never turn a
  shot you saw miss into a make to fit a call. The people filming sometimes stop recording or look away, so a
  basket can be missing from the video (a cut: players suddenly elsewhere, or the ball back at half court).
  When a call is ahead of the baskets you saw, log the missing basket where the gap is with "off_camera": true,
  the team the call says scored, the type from the points it added, and player "unknown"."""


def roster_text(roster: dict) -> str:
    lines = []
    for team in roster['teams']:
        for p in team['players']:
            bits = [p.get('height'), p.get('build')]
            desc = ', '.join(b for b in bits if b and b != 'unknown')
            for k, label in (('head', 'head'), ('clothing', 'wears'), ('shoes', 'shoes'), ('notes', 'note')):
                if p.get(k) and p[k] != 'unknown':
                    desc += f'; {label}: {p[k]}'
            lines.append(f"- {p['id']} ({team['shirt']} shirt): {desc}")
    return '\n'.join(lines)


def describe_photos_prompt(codes: list[str]) -> str:
    return f"""These are reference photos of pickup basketball players, taken at the gym on game day and labelled by
code ({', '.join(codes)}). Later you'll have to spot these players in a distant, moving game video where teams wear
the same shirt colour and there are no jersey numbers. Teams often swap black and white shirts from game to game,
so describe the shirt, but rely on everything else.

For each code, describe what will identify them FROM A DISTANCE: relative height and build, hair/head (headband,
cap...), big facial features only (beard, glasses), shorts or pants colour and length, socks, shoes (colours!),
sleeves and accessories (knee or arm sleeves, tape), and the shirt.

Return JSON: {{"players": [{{"id": "CODE", "height": "tallest / tall / average / short / shortest", "build": "...",
"head": "...", "clothing": "...", "shoes": "...", "notes": "the most distinctive thing apart from the shirt, and who
they could be confused with"}}]}}"""


def describe_video_prompt(shirts: list[str], counts: list[int]) -> str:
    teams = ' and '.join(f'{n} players in {s} shirts (codes {s.upper()}-1 to {s.upper()}-{n})'
                         for s, n in zip(shirts, counts))
    return f"""You are watching a recreational pickup basketball game filmed by the players: {teams}.
There are no jersey numbers. Build a roster so a person can put a name to each code later, from your description and
from still pictures of the moments you pick.

- One code is ONE person for the whole video. When someone comes on for a player during the game, give the newcomer
  the next free code of that shirt (e.g. {shirts[0].upper()}-{counts[0] + 1}), even if that makes more codes than above.
  Never describe two people under one code. Don't give codes to people who only watch or play on another court.
- "moments": up to 3 for each code, spread over the time they play (early, middle, late), at least 20 seconds apart and
  not in the first 5 seconds of the video. Pick seconds when they are large in the picture, sharp, facing the camera or
  side-on, hidden by nobody, standing still or walking, and the camera isn't swinging around.
- Before you answer, check every moment again: at that exact second, is the person inside the box really that code, and
  not a teammate in similar clothes? Leave out a moment you aren't sure of.

Watch the whole video, then return JSON:
{{"players": [{{"id": "{shirts[0].upper()}-1", "shirt": "{shirts[0]}", "height": "tallest / tall / average / short / shortest",
"build": "...", "head": "hair, headband...", "clothing": "shirt, shorts, socks, sleeves", "shoes": "colours",
"notes": "the single most distinctive thing", "moments": [{{"t": "mm:ss", "box_2d": [ymin, xmin, ymax, xmax],
"where": "where to look, in a few plain words, e.g. 'far left, by the bench'"}}]}}],
"camera": "fixed or moving, how much of the court is visible", "game_start": "mm:ss", "game_end": "mm:ss"}}
box_2d is the whole person, head to shoes, in thousandths of the picture's height and width (0 to 1000)."""


def plays_prompt(roster: dict, inside: int, outside: int, to: int | None, photos: bool) -> str:
    shirts = [t['shirt'] for t in roster['teams']]
    photo_note = ('\nThe reference photos above were taken at the gym the same day: shorts, shoes, socks, sleeves and '
                  'accessories match the video, but the shirt may be a different colour. Use them to tell players apart.\n'
                  if photos else '')
    return f"""You are the official scorekeeper for a recreational pickup basketball game ({shirts[0]} vs {shirts[1]}).

ROSTER (identify players only by these codes; there are no jersey numbers):
{roster_text(roster)}
{photo_note}
{basketball_rules(inside, outside, to)}

Log EVERY play in order, from tip-off to the final basket. Event types:
- insideMade / insideMiss: shot inside the arc (layups, tip-ins, putbacks included)
- outsideMade / outsideMiss: shot from behind the arc
- ftMade / ftMiss: free throws
- rebound: whoever secures a missed shot (offensive or defensive)
- assist: the pass that directly led to a made basket (log it right after the shot)
- steal, block, turnover (bad pass, lost ball, out of bounds, travel, offensive foul), foul
Every missed shot that isn't the last play should be followed by a rebound (or a turnover/out of bounds).
If you can't tell who did something, use player "unknown" but still give the team.

Return JSON:
{{"events": [{{"t": "mm:ss", "team": "{shirts[0]} or {shirts[1]}", "player": "CODE or unknown",
  "type": "one of {', '.join(TYPES)}", "off_camera": false, "confidence": "high / medium / low",
  "what": "very short description"}}],
 "score_calls_heard": [{{"t": "mm:ss", "call": "what was said"}}],
 "final_score": {{"{shirts[0]}": 0, "{shirts[1]}": 0}},
 "notes": "anything that made this hard"}}"""


def recheck_prompt(roster: dict, clips: list[dict], inside: int, outside: int) -> str:
    listing = '\n'.join(f"- Clip {i + 1}: someone shoots about {c['at']:.0f} seconds into the clip "
                        f"(the play-by-play said {c['team']} {c['type']})" for i, c in enumerate(clips))
    return f"""The {len(clips)} short clips above are from one pickup basketball game (no jersey numbers; teams by shirt
colour). In each, someone shoots. It may have gone in or it may have missed: check, don't assume.
{listing}

ROSTER:
{roster_text(roster)}

A basket counts ONLY if the ball goes DOWN THROUGH the hoop and the net. Rim, backboard, rolling out or bouncing off is
a miss, even on a layup. Watch the ball all the way, then what happens next: after a make the OTHER team gets the
ball and takes it out; if the shooting team keeps the ball (offensive rebound, putback), the shot missed; after a miss
players fight for the rebound. Inside the arc = {inside}, behind it = {outside}.

For each clip, using only roster codes: did that shot go in, who released it (follow the ball from the last touch), who
passed directly to the shooter (null if unassisted; a putback has no assist), and 2 or 3.

Return JSON: {{"clips": [{{"clip": 1, "went_in": true, "rim_evidence": "what you saw at the rim and right after",
"shooter": "CODE or unknown", "shooter_confidence": "high/medium/low", "passer": "CODE or null",
"passer_confidence": "high/medium/low", "points": {inside}}}]}}"""


# ---------------------------------------------------------------- results

def made_shots(events: list[dict]) -> list[int]:
    """The baskets worth a close-up look: off-camera ones are left out, as a clip can't show them either."""
    return [i for i, e in enumerate(events)
            if e.get('type') in MADE and str(e.get('off_camera')).lower() != 'true']


def clip_window(t: float) -> tuple[int, int]:
    """Seconds of video around a shot: 8 before (to see it develop), 6 after (to see what happens next)."""
    return max(0, int(t) - 8), int(t) + 6


def apply_recheck(events: list[dict], answers: dict[int, dict], inside: int, outside: int) -> list[dict]:
    """The play-by-play with the close-up answers applied: misses logged as makes become misses again,
    shooter, points and the assist are corrected. [answers] maps event index -> the clip's answer."""
    out = []
    skip_assist = False
    for i, e in enumerate(events):
        if e.get('type') == 'assist' and skip_assist:
            skip_assist = False
            continue  # replaced by the re-checked passer
        skip_assist = False
        r = answers.get(i)
        if r is None:
            out.append(e)
            continue
        skip_assist = True
        if not r.get('went_in', True):
            out.append({**e, 'type': MISS_OF.get(e['type'], e['type']), 'confidence': 'high',
                        'what': r.get('rim_evidence') or 'missed (close-up re-check)', 'rechecked': True})
            continue
        typ = e['type'] if e['type'] == 'ftMade' else ('outsideMade' if r.get('points') == outside else 'insideMade')
        shooter = r.get('shooter') or e.get('player', 'unknown')
        confidence, what = r.get('shooter_confidence', e.get('confidence')), e.get('what')
        # Two separate looks that disagree are the best warning there is, better than the model's own "high":
        # anything but high confidence shows as "check this" in the app's review.
        differ = [w for w, changed in (('a different scorer', shooter != e.get('player')),
                                       ('2 or 3 differently', typ != e['type'])) if changed]
        if differ:
            confidence = 'low'
            what = f"{what or 'basket'} (the AI's second look saw {' and '.join(differ)})"
        out.append({**e, 'type': typ, 'player': shooter, 'confidence': confidence, 'what': what, 'rechecked': True})
        if r.get('passer') and r['passer'] not in ('null', 'unknown', shooter):
            out.append({'t': e['t'], 'team': e['team'], 'player': r['passer'], 'type': 'assist',
                        'confidence': r.get('passer_confidence', 'medium'), 'what': 'assist (close-up re-check)'})
    return out


WORDS = {w: i for i, w in enumerate(
    'zero one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen '
    'seventeen eighteen nineteen twenty twenty-one'.split())}


def called_score(call: str) -> list[int] | None:
    """'Five-two', '5-2' or 'twenty-one, nine' -> the two numbers; None if the call has no score."""
    text = (call or '').lower().replace('twenty-one', '21')
    nums = [int(x) if x.isdigit() else WORDS[x] for x in re.findall(r'\d+|[a-z]+', text) if x.isdigit() or x in WORDS]
    return nums[:2] if len(nums) >= 2 else None


def score_gaps(events: list[dict], calls: list[dict], inside: int, outside: int) -> list[dict]:
    """Where the players' score calls get ahead of the logged baskets: usually a basket cut from the video."""
    pts = {'insideMade': inside, 'outsideMade': outside, 'ftMade': 1}
    gaps, short, last_ok = [], 0, '00:00'
    for c in calls or []:
        called = called_score(c.get('call', ''))
        if not called:
            continue
        score = {}
        for e in events:
            if secs(e['t']) <= secs(c['t']) and e.get('type') in pts:
                score[e['team']] = score.get(e['team'], 0) + pts[e['type']]
        have = (sorted(score.values(), reverse=True) + [0, 0])[:2]
        gap = sum(called) - sum(have)
        if gap > short:
            gaps.append({'from': last_ok, 'to': c['t'], 'points': gap - short, 'call': c.get('call')})
            short = gap
        if gap == short:
            last_ok = c['t']
    return gaps


def moments_of(player: dict) -> list[dict]:
    """The moments that show a player best, in the app's format: the box as shares (0 to 1) of the picture's left, top,
    right and bottom. One the AI didn't fill in properly is left out."""
    out = []
    for m in player.get('moments') or []:
        try:
            top, left, bottom, right = (min(max(float(v) / 1000, 0), 1) for v in m['box_2d'])
            if left < right and top < bottom:
                where = m.get('where')
                out.append({'sec': secs(m['t']), 'box': [left, top, right, bottom],
                            **({'where': str(where)} if where else {})})
        except (KeyError, TypeError, ValueError, AttributeError):
            continue
    return out


# ---------------------------------------------------------------- a finished game's rebounds, steals and blocks

def without_zone(at: str) -> float:
    """A play's time as saved by the phone: its own clock, without saying which zone."""
    return datetime.fromisoformat(at.replace('Z', '')).replace(tzinfo=timezone.utc).timestamp()


def known_baskets(game: dict, link: dict) -> list[dict]:
    """The baskets already scored in the app, with their second in the video [link]."""
    baskets = [e for e in game.get('events') or [] if e.get('type') in MADE and not e.get('untimed')]
    starts = [v['anchorMs'] / 1000 for v in game.get('videos') or [] if v.get('anchorMs')]
    if not baskets or not link.get('anchorMs'):
        return []
    # The videos have real times and the plays the phone's: the first basket falls in the first video's first hour
    # (or was put a little before it), which gives the hours between the two.
    first = min(without_zone(e['at']) for e in baskets)
    zone = (first - min(starts) + 300) // 3600 * 3600
    passer = {e.get('linkedId'): e.get('playerId') for e in game['events'] if e.get('type') == 'assist'}
    return [{'sec': without_zone(e['at']) - zone - link['anchorMs'] / 1000, 'team': e.get('team'),
             'scorer': e.get('playerId'), 'passer': passer.get(e.get('id'))} for e in baskets]


def who_by_baskets(events: list[dict], game: dict, link: dict, shirts: list[str]) -> dict[str, str]:
    """code -> playerId for a finished game without check-in photos: whoever has the known baskets and assists at the
    times the AI saw a code make them. Only the clear ones: the others stay unnamed for a person to pick."""
    known, votes = known_baskets(game, link), {}

    def vote(code, player, n):
        if player and code and code != 'unknown':
            votes[code, player] = votes.get((code, player), 0) + n

    for i, e in enumerate(events):
        side = team_key(e.get('team'))
        if e['type'] not in MADE or side not in shirts:
            continue
        near = [b for b in known if b['team'] == shirts.index(side) and abs(b['sec'] - secs(e['t'])) <= 6]
        if not near:
            continue
        b = min(near, key=lambda b: abs(b['sec'] - secs(e['t'])))
        vote(e.get('player'), b['scorer'], 2)
        if i + 1 < len(events) and events[i + 1]['type'] == 'assist':
            vote(events[i + 1].get('player'), b['passer'], 1)
    return {c: p for (c, p), n in votes.items()
            if n >= 2 and all(n > m for (c2, p2), m in votes.items() if (c2 == c) != (p2 == p))}


def with_names(events: list[dict], who: dict[str, str], names: dict[str, str], link_id: str) -> list[dict]:
    """The plays for the app's checking screen: players instead of codes. A finished game has no draft to look the
    codes up in. Each play says which of the game's videos it's in."""
    def name(m):
        return names.get(who.get(m[0]), 'someone')

    return [{**e, 'code': e.get('player'), 'player': who.get(e.get('player'), 'unknown'), 'videoId': link_id,
             'what': re.sub(r'\b[A-Z]+-\d+\b', name, str(e.get('what') or ''))} for e in events]


# ---------------------------------------------------------------- the draft

def build_draft(*, video_link_id: str, roster: dict, events: list[dict], gaps: list[dict], shirts: list[str],
                created_at: str, model: str = MODEL) -> dict:
    """The aiDraft field of a game, in the app's format (lib/models/ai_draft.dart)."""
    side = {s: i for i, s in enumerate(shirts)}
    known = roster.get('known', {})  # code -> playerId (from check-in photos)
    people = []
    for t in roster['teams']:
        for p in t['players']:
            desc = '; '.join(x for x in (p.get('clothing'), p.get('shoes'), p.get('head'), p.get('notes'))
                             if x and x != 'unknown')
            clear, moments = p.get('clear_view'), moments_of(p)
            people.append({'code': p['id'], 'team': side.get(team_key(t['shirt']), 0), 'description': desc or None,
                           'clearSec': moments[0]['sec'] if moments else secs(clear) if clear else None,
                           **({'moments': moments} if moments else {}), 'playerId': known.get(p['id'])})
    codes = {p['code'] for p in people}

    def code(x):
        return x if x in codes else None

    plays = []
    for i, e in enumerate(events):
        if e.get('type') not in MADE:
            continue
        team = side.get(team_key(e.get('team')))
        if team is None:
            continue  # a team the game doesn't have: dropped rather than guessed
        nxt = events[i + 1] if i + 1 < len(events) else None
        assist = code(nxt['player']) if nxt and nxt.get('type') == 'assist' else None
        guess = {'team': team, 'type': e['type'], 'code': code(e.get('player')), 'assistCode': assist,
                 'playerId': known.get(e.get('player')), 'assistId': known.get(assist) if assist else None}
        plays.append({'id': str(uuid.uuid4()), **guess, 'videoSec': secs(e['t']),
                      'confidence': e.get('confidence') or 'medium', 'note': e.get('what'),
                      **({'offCamera': True} if e.get('off_camera') else {}), 'state': 'pending', 'ai': dict(guess)})
    return {
        'videoId': video_link_id,
        'model': model,
        'createdAt': created_at,
        'plays': plays,
        'gaps': [{'id': str(uuid.uuid4()), 'fromSec': secs(g['from']), 'toSec': secs(g['to']), 'points': g['points'],
                  'call': g.get('call')} for g in gaps],
        'roster': people,
        'reviewedAt': None,
    }
