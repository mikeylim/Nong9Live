"""Step 2b: re-check each made basket from a close look at a short clip.

For every made shot in a play-by-play, Gemini re-watches ~12 seconds around
it at a higher frame rate and decides who shot and who passed. Writes a new
play-by-play with the corrections.

  python3 tool/ai/verify.py <youtube link> <plays json> [--model M] [--fps 8]
"""
import argparse
import concurrent.futures
import json
import pathlib

from gemini import ROOT, ask_about_video, youtube_url
from playbyplay import load_roster, photo_note, roster_text

MADE = {'insideMade', 'outsideMade', 'ftMade'}


def secs(t: str) -> int:
    m, s = t.split(':')
    return int(m) * 60 + int(s)


def prompt(roster, t_rel):
    return f"""This short clip is from a pickup basketball game (no jersey numbers; teams by shirt colour).
A basket was scored about {t_rel} seconds into this clip. Watch the ball closely.

ROSTER:
{roster_text(roster)}
{photo_note(roster)}
Identify, using only roster IDs:
- shooter: who released the shot that went in (follow the ball from the last touch)
- passer: who passed directly to the shooter right before the shot, or null if it was unassisted
  (an offensive rebound putback has no assist)
- points: 2 (inside the arc) or 3 (behind the arc)
- If no basket is actually scored in this clip, say so.

Return JSON: {{"basket_scored": true, "shooter": "ID", "shooter_confidence": "high/medium/low",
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
                                  clip=(start, t + 4), images=images)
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
            if not r.get('basket_scored', True):
                print(f"{e['t']}  {old} {e['type']}: no basket in the clip, dropped")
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
    path.write_text(json.dumps({**plays, 'events': new_events, 'roster_file': roster_file.name}, indent=1))
    print('saved', path.resolve().relative_to(ROOT))


if __name__ == '__main__':
    main()
