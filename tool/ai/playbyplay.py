"""Step 2 of the AI stats test: the play-by-play.

Gemini watches the game with the roster from roster.py (IDs only, no names)
and logs every play in the app's event types. Prints a box score per ID.

  python3 tool/ai/playbyplay.py <youtube link> [--model M] [--fps 2] [--to 11] [--points 2,3]
"""
import argparse
import collections
import json

from gemini import ROOT, ask_about_video, youtube_url

TYPES = ['insideMade', 'insideMiss', 'outsideMade', 'outsideMiss', 'ftMade', 'ftMiss',
         'rebound', 'assist', 'steal', 'block', 'turnover', 'foul']


def roster_text(roster: dict) -> str:
    lines = []
    for team in roster['teams']:
        for p in team['players']:
            lines.append(
                f"- {p['id']} ({team['shirt']} shirt): {p['height']}, {p['build']}; head: {p['head']}; "
                f"face: {p['face']}; wears: {p['clothing']}; shoes: {p['shoes']}; plays: {p['style_of_play']}. "
                f"{p.get('notes', '')}"
            )
    return '\n'.join(lines)


def prompt(roster: dict, inside: int, outside: int, to: int) -> str:
    teams = ' vs '.join(t['shirt'] for t in roster['teams'])
    return f"""You are the official scorekeeper for a recreational pickup basketball game ({teams}).
Scoring: inside the arc = {inside} points, behind the arc = {outside} points. First to {to} wins.
Players call the score out loud; use those calls to check your count.

ROSTER (identify players only by these IDs; there are no jersey numbers):
{roster_text(roster)}

Log EVERY play in order, from tip-off to the final basket. Event types:
- insideMade / insideMiss: shot inside the arc (layups, tip-ins, putbacks included)
- outsideMade / outsideMiss: shot from behind the arc
- ftMade / ftMiss: free throws (rare in pickup)
- rebound: whoever secures a missed shot (offensive or defensive)
- assist: the pass that directly led to a made basket (log it right after the shot)
- steal, block, turnover (bad pass, lost ball, out of bounds, travel, offensive foul), foul

Rules for you:
- Every missed shot that isn't the last play should be followed by a rebound (or a turnover/out of bounds).
- If the camera misses a play, infer it from what happens next and from score calls, and mark confidence "low".
- If you can't tell who did it, use player "unknown" but still give the team.
- Airball: set "airball": true on the miss.

Return JSON:
{{
  "events": [
    {{"t": "mm:ss", "team": "{roster['teams'][0]['shirt']} or {roster['teams'][1]['shirt']}", "player": "ID or unknown",
      "type": "one of {', '.join(TYPES)}", "airball": false, "confidence": "high / medium / low",
      "what": "very short description"}}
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
    a = ap.parse_args()
    inside, outside = (int(x) for x in a.points.split(','))
    vid = youtube_url(a.url).split('v=')[1]
    out = ROOT / 'tool/ai/out'
    roster = json.loads(sorted(out.glob(f'{vid}_roster_*.json'))[-1].read_text())
    text, usage = ask_about_video(a.url, prompt(roster, inside, outside, a.to), a.model, fps=a.fps, high_res=True)
    path = out / f'{vid}_plays_{a.model}_fps{a.fps:g}.json'
    path.write_text(text)
    data = json.loads(text)
    print(f'saved {path.relative_to(ROOT)}  ({len(data["events"])} events)')
    print('final score (Gemini):', data.get('final_score'))
    print_box(box_score(data['events'], inside, outside))
    print('usage:', json.dumps({k: usage.get(k) for k in ('promptTokenCount', 'candidatesTokenCount', 'thoughtsTokenCount', 'seconds')}))


if __name__ == '__main__':
    main()
