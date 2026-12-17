"""Step 2b: re-check each made basket from a close look at a short clip.

For every made shot in a play-by-play, Gemini re-watches ~14 seconds around
it at a higher frame rate and decides whether it really went in, who shot and
who passed. Writes a new play-by-play with the corrections.

  python3 tool/ai/verify.py <youtube link> <plays json> [--model M] [--fps 8]
"""
import argparse
import concurrent.futures
import json
import pathlib
import re

from gemini import ROOT, ask_about_video, youtube_url
from playbyplay import load_roster, photo_note, roster_text

MADE = {'insideMade', 'outsideMade', 'ftMade'}
WORDS = {w: i for i, w in enumerate(
    'zero one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen '
    'seventeen eighteen nineteen twenty twenty-one'.split())}


def secs(t: str) -> int:
    m, s = t.split(':')
    return int(m) * 60 + int(s)


def called_score(call: str) -> list[int] | None:
    """'Five-two' or '5-2' -> [5, 2]; None if the call has no score."""
    nums = [int(x) if x.isdigit() else WORDS[x] for x in re.findall(r'\d+|[a-z]+', call.lower()) if x.isdigit() or x in WORDS]
    return nums[:2] if len(nums) >= 2 else None


def score_gaps(events: list, calls: list, points: dict) -> list[dict]:
    """Where the players' score calls get ahead of the baskets in the play-by-play: usually a basket
    the camera missed or that was cut from the video. Each new gap once, with its window."""
    gaps, short, last_ok = [], 0, '00:00'
    for c in calls or []:
        called = called_score(c.get('call', ''))
        if not called:
            continue
        score = {}
        for e in events:
            if secs(e['t']) <= secs(c['t']) and e['type'] in points:
                score[e['team']] = score.get(e['team'], 0) + points[e['type']]
        have = (sorted(score.values(), reverse=True) + [0, 0])[:2]
        gap = sum(called) - sum(have)
        if gap > short:
            gaps.append({'from': last_ok, 'to': c['t'], 'points': gap - short, 'call': c['call'],
                         'logged': f'{have[0]}-{have[1]}'})
            short = gap
        if gap == short:
            last_ok = c['t']
    return gaps


def gap_text(g: dict) -> str:
    return (f"between {g['from']} and {g['to']}: the call '{g['call']}' is {g['points']} point(s) more than "
            f"the baskets logged ({g['logged']}). A basket may be missing (cut from the video?)")


def prompt(roster, t_rel):
    return f"""This short clip is from a pickup basketball game (no jersey numbers; teams by shirt colour).
Someone shoots about {t_rel} seconds into this clip. It may have gone in or it may have missed:
check, don't assume. Watch the ball all the way to the rim, then what happens next. A make drops
through the net, and then the OTHER team gets the ball and takes it out from under the basket. If the
shooting team keeps the ball right after (offensive rebound, putback), the shot missed. Touching the rim
or backboard is not a make.

ROSTER:
{roster_text(roster)}
{photo_note(roster)}
Using only roster IDs:
- went_in: did that shot go in?
- shooter: who released it (follow the ball from the last touch)
- passer: who passed directly to the shooter right before the shot, or null if it was unassisted
  (an offensive rebound putback has no assist)
- points: 2 (inside the arc) or 3 (behind the arc)

Return JSON: {{"went_in": true, "rim_evidence": "what you saw at the rim and right after",
"shooter": "ID", "shooter_confidence": "high/medium/low",
"passer": "ID or null", "passer_confidence": "high/medium/low", "points": 2,
"why": "what you saw that identifies the shooter (clothing, shoes, height...)"}}"""


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('url')
    ap.add_argument('plays')
    ap.add_argument('--model', default='gemini-4-hydrogen')
    ap.add_argument('--fps', type=float, default=8)
    ap.add_argument('--roster', help='roster file (default: the one the play-by-play used)')
    ap.add_argument('--only', help='re-check just the basket at this time (mm:ss)')
    a = ap.parse_args()
    vid = youtube_url(a.url).split('v=')[1]
    out = ROOT / 'tool/ai/out'
    plays = json.loads(pathlib.Path(a.plays).read_text())
    roster_path = a.roster or (str(out / plays['roster_file']) if plays.get('roster_file') else None)
    roster, roster_file = load_roster(vid, roster_path)
    images = roster.get('images', [])
    events = plays['events']
    shots = [i for i, e in enumerate(events) if e['type'] in MADE and (not a.only or e['t'] == a.only)]
    if not shots:
        raise SystemExit('No made baskets to check' + (f' at {a.only}' if a.only else ''))

    def check(i):
        t = secs(events[i]['t'])
        start = max(0, t - 8)
        text, _ = ask_about_video(a.url, prompt(roster, t - start), a.model, fps=a.fps, high_res=True,
                                  clip=(start, t + 6), images=images)
        return i, json.loads(text)

    with concurrent.futures.ThreadPoolExecutor(2) as pool:
        results = dict(pool.map(check, shots))

    new_events = []
    after_verified_shot = False
    for i, e in enumerate(events):
        if e['type'] == 'assist' and after_verified_shot:
            continue  # the verified passer replaces it
        after_verified_shot = i in results
        if i in results:
            r = results[i]
            old = e['player']
            if not r.get('went_in', r.get('basket_scored', True)):
                miss = 'outsideMiss' if e['type'] == 'outsideMade' else 'insideMiss'
                print(f"{e['t']}  {old} {e['type']}: it missed ({r.get('rim_evidence')}), now a {miss}")
                new_events.append({**e, 'type': miss, 'what': r.get('rim_evidence', e['what'])})
                continue
            e = {**e, 'player': r['shooter'], 'type': 'outsideMade' if r.get('points') == 3 else 'insideMade',
                 'confidence': r.get('shooter_confidence'), 'what': r.get('why', e['what'])}
            new_events.append(e)
            print(f"{e['t']}  shooter {old} -> {r['shooter']} ({r.get('shooter_confidence')}), "
                  f"{r.get('points')}pt, passer {r.get('passer')} ({r.get('passer_confidence')})")
            if r.get('passer'):
                new_events.append({'t': e['t'], 'team': e['team'], 'player': r['passer'], 'type': 'assist',
                                   'confidence': r.get('passer_confidence'), 'what': 'verified assist'})
            continue
        new_events.append(e)
    path = pathlib.Path(a.plays).with_name(pathlib.Path(a.plays).stem + '_verified.json')
    if a.only:
        return  # a spot check: printed above, nothing saved
    pts = {'insideMade': 2, 'outsideMade': 3, 'ftMade': 1}
    gaps = score_gaps(new_events, plays.get('score_calls_heard'), pts)
    for g in gaps:
        print('CHECK:', gap_text(g))
    path.write_text(json.dumps({**plays, 'events': new_events, 'roster_file': roster_file.name,
                                'gaps': gaps, 'review': [gap_text(g) for g in gaps]}, indent=1))
    print('saved', path.resolve().relative_to(ROOT))


if __name__ == '__main__':
    main()
