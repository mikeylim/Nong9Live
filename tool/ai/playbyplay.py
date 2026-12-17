"""Step 2 of the AI stats test: the play-by-play.

Gemini watches the game with the roster from roster.py (IDs only, no names)
and logs every play in the app's event types. Prints a box score per ID.

  python3 tool/ai/playbyplay.py <youtube link> [--model M] [--fps 2] [--to 11] [--points 2,3]
"""
import argparse
import collections
import json
import pathlib

from gemini import ROOT, ask_about_video, youtube_url

TYPES = ['insideMade', 'insideMiss', 'outsideMade', 'outsideMiss', 'ftMade', 'ftMiss',
         'rebound', 'assist', 'steal', 'block', 'turnover', 'foul']


def roster_text(roster: dict) -> str:
    lines = []
    for team in roster['teams']:
        for p in team['players']:
            h = f" ({p['height_cm']} cm)" if p.get('height_cm') else ''
            lines.append(
                f"- {p['id']} ({team['shirt']} shirt): {p['height']}{h}, {p['build']}; head: {p['head']}; "
                f"face: {p['face']}; wears: {p['clothing']}; shoes: {p['shoes']}; plays: {p['style_of_play']}. "
                f"{p.get('notes', '')}"
            )
    return '\n'.join(lines)


def photo_note(roster: dict) -> str:
    if not roster.get('images'):
        return ''
    return ('\nThe reference photos above were taken at the gym the same day: shorts, shoes, socks, sleeves and '
            'accessories match the video. Teams often swap black and white shirts between games, so a '
            "player's shirt in the video may differ from the photo: tell players apart by everything else.\n")


def load_roster(vid: str, path: str | None) -> tuple[dict, pathlib.Path]:
    """An explicit roster file, else the photo roster if there is one, else the newest video roster."""
    out = ROOT / 'tool/ai/out'
    if path:
        f = pathlib.Path(path)
    elif (out / f'{vid}_roster_photos.json').exists():
        f = out / f'{vid}_roster_photos.json'
    else:
        f = sorted(out.glob(f'{vid}_roster_*.json'), key=lambda x: x.stat().st_mtime)[-1]
    return json.loads(f.read_text()), f


def prompt(roster: dict, inside: int, outside: int, to: int) -> str:
    teams = ' vs '.join(t['shirt'] for t in roster['teams'])
    return f"""You are the official scorekeeper for a recreational pickup basketball game ({teams}).
Scoring: inside the arc = {inside} points, behind the arc = {outside} points. First to {to} wins.
Players call the score out loud; use those calls to check your count.

ROSTER (identify players only by these IDs; there are no jersey numbers):
{roster_text(roster)}
{photo_note(roster)}
Log EVERY play in order, from tip-off to the final basket. Event types:
- insideMade / insideMiss: shot inside the arc (layups, tip-ins, putbacks included)
- outsideMade / outsideMiss: shot from behind the arc
- ftMade / ftMiss: free throws (rare in pickup)
- rebound: whoever secures a missed shot (offensive or defensive)
- assist: the pass that directly led to a made basket (log it right after the shot)
- steal, block, turnover (bad pass, lost ball, out of bounds, travel, offensive foul), foul

Rules for you:
- Every missed shot that isn't the last play should be followed by a rebound (or a turnover/out of bounds).
- A basket counts ONLY if the ball goes down through the net; rim, backboard or rolling out is a miss, even on a
  layup. After a made basket the OTHER team gets the ball, so if the shooting team keeps it right after, it missed.
- If the camera misses a play, infer it from what happens next and from score calls, and mark confidence "low".
- The players film this themselves and sometimes stop recording or point the camera away, so the video can
  SKIP a basket entirely (a cut: players suddenly in different spots, or the ball back at half court). Never
  turn a shot you saw miss into a make to fit a score call. Instead, when a score call is higher than the
  baskets you saw, log the missing basket where the cut or the camera gap is, with "off_camera": true,
  the team the call says scored, the type from the points it added, and player "unknown" (or your best
  guess with confidence "low").
- If you can't tell who did it, use player "unknown" but still give the team.
- Airball: set "airball": true on the miss.

Return JSON:
{{
  "events": [
    {{"t": "mm:ss", "team": "{roster['teams'][0]['shirt']} or {roster['teams'][1]['shirt']}", "player": "ID or unknown",
      "type": "one of {', '.join(TYPES)}", "airball": false, "off_camera": false,
      "confidence": "high / medium / low", "what": "very short description"}}
  ],
  "score_calls_heard": [{{"t": "mm:ss", "call": "what was said"}}],
  "final_score": {{"{roster['teams'][0]['shirt']}": 0, "{roster['teams'][1]['shirt']}": 0}},
  "notes": "anything that made this hard or uncertain"
}}"""


def box_score(events: list, inside: int, outside: int) -> dict:
    box = collections.defaultdict(lambda: collections.Counter())
    for e in events:
        b = box[(e['team'], e['player'])]
        t = e['type']
        if t in ('insideMade', 'insideMiss'):
            b['FGA'] += 1
            if t == 'insideMade':
                b['FGM'] += 1
                b['PTS'] += inside
        elif t in ('outsideMade', 'outsideMiss'):
            b['FGA'] += 1
            b['3PA'] += 1
            if t == 'outsideMade':
                b['FGM'] += 1
                b['3PM'] += 1
                b['PTS'] += outside
        elif t == 'ftMade':
            b['PTS'] += 1
        else:
            b[{'rebound': 'REB', 'assist': 'AST', 'steal': 'STL', 'block': 'BLK',
               'turnover': 'TO', 'foul': 'PF'}.get(t, t)] += 1
    return box


def print_box(box: dict) -> None:
    cols = ['PTS', 'FGM', 'FGA', '3PM', '3PA', 'REB', 'AST', 'STL', 'BLK', 'TO', 'PF']
    print(f"{'team':6} {'player':9} " + ' '.join(f'{c:>4}' for c in cols))
    for (team, player), b in sorted(box.items()):
        print(f'{team:6} {player:9} ' + ' '.join(f'{b[c]:>4}' for c in cols))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('url')
    ap.add_argument('--model', default='gemini-4-hydrogen')
    ap.add_argument('--fps', type=float, default=2)
    ap.add_argument('--to', type=int, default=11)
    ap.add_argument('--points', default='2,3')
    ap.add_argument('--roster', help='roster file (default: photo roster if any, else newest)')
    ap.add_argument('--dry-run', action='store_true', help='show what would be sent, without calling Gemini')
    a = ap.parse_args()
    inside, outside = (int(x) for x in a.points.split(','))
    vid = youtube_url(a.url).split('v=')[1]
    roster, roster_file = load_roster(vid, a.roster)
    text_prompt = prompt(roster, inside, outside, a.to)
    images = roster.get('images', [])
    if a.dry_run:
        print(f'roster: {roster_file.name}; {len(images)} photos:')
        for im in images:
            print('  ', im['label'])
        print(text_prompt)
        return
    text, usage = ask_about_video(a.url, text_prompt, a.model, fps=a.fps, high_res=True, images=images)
    tag = '_photos' if roster.get('source') == 'photos' else ''
    path = ROOT / 'tool/ai/out' / f'{vid}_plays_{a.model}_fps{a.fps:g}{tag}.json'
    data = json.loads(text)
    data['roster_file'] = roster_file.name
    path.write_text(json.dumps(data, indent=1, ensure_ascii=False))
    print(f'saved {path.relative_to(ROOT)}  ({len(data["events"])} events)')
    print('final score (Gemini):', data.get('final_score'))
    print_box(box_score(data['events'], inside, outside))
    print('usage:', json.dumps({k: usage.get(k) for k in ('promptTokenCount', 'candidatesTokenCount', 'thoughtsTokenCount', 'seconds')}))


if __name__ == '__main__':
    main()
