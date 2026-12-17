"""Lines up a live scoresheet with an AI play-by-play, basket by basket.

The app logs when the scorekeeper tapped, which can lag the real basket by
seconds or minutes (a game started late in the app, a few baskets logged at
once), so clock times don't line up. The ORDER of baskets does: this aligns
the two sequences of (team, points) like a diff, allowing for baskets one
side has and the other doesn't. Only team, points and order are used, never
who scored, so grading the scorers afterwards stays fair.

  python3 tool/ai/align_live.py <truth_live json> <plays json> <names json>
      prints the side-by-side comparison and writes truth_<video id>.json
      (the sheet's baskets at the AI's video times, where they matched)
"""
import json
import pathlib
import sys

from grade import POINTS, team_key


def ai_baskets(plays, names):
    ev = plays['events']
    out = []
    for i, e in enumerate(ev):
        if e['type'] in POINTS:
            nxt = ev[i + 1] if i + 1 < len(ev) else None
            out.append({'t': e['t'], 'team': team_key(e['team']), 'points': POINTS[e['type']],
                        'scorer': names.get(e['player'], 'unknown'),
                        'assist': names.get(nxt['player'], 'unknown') if nxt and nxt['type'] == 'assist' else None,
                        'confidence': e.get('confidence'), 'off_camera': e.get('off_camera', False)})
    return out


def align(a, b):
    """Needleman-Wunsch on (team, points): pairs of indexes, None where one side has nothing."""
    def score(x, y):
        if x['team'] != y['team']:
            return -2
        return 2 if x['points'] == y['points'] else 1  # same team, 2 vs 3: still the same basket
    gap = -1
    n, m = len(a), len(b)
    best = [[0] * (m + 1) for _ in range(n + 1)]
    for i in range(1, n + 1):
        best[i][0] = i * gap
    for j in range(1, m + 1):
        best[0][j] = j * gap
    for i in range(1, n + 1):
        for j in range(1, m + 1):
            best[i][j] = max(best[i - 1][j - 1] + score(a[i - 1], b[j - 1]), best[i - 1][j] + gap, best[i][j - 1] + gap)
    pairs, i, j = [], n, m
    while i or j:
        if i and j and best[i][j] == best[i - 1][j - 1] + score(a[i - 1], b[j - 1]):
            pairs.append((i - 1, j - 1)); i -= 1; j -= 1
        elif i and best[i][j] == best[i - 1][j] + gap:
            pairs.append((i - 1, None)); i -= 1
        else:
            pairs.append((None, j - 1)); j -= 1
    return pairs[::-1]


def main():
    live_path, plays_path, names_path = map(pathlib.Path, sys.argv[1:4])
    live = json.loads(live_path.read_text())
    sheet = live['baskets']
    ai = ai_baskets(json.loads(plays_path.read_text()), json.loads(names_path.read_text()))
    pairs = align(sheet, ai)
    same = lambda x, y: 'ok' if x == y else 'DIFF'
    print(f"{'sheet (tapped)':38} | {'AI (video)':44} | scorer  pts")
    matched = []
    for i, j in pairs:
        s = sheet[i] if i is not None else None
        g = ai[j] if j is not None else None
        left = f"{s['wall']} {s['team']:5} {s['scorer']:10} {s['points']}" + (f" a:{s['assist']}" if s and s['assist'] else '') if s else '(not on the sheet)'
        right = (f"{g['t']} {g['team']:5} {g['scorer']:10} {g['points']}" + (f" a:{g['assist']}" if g['assist'] else '')
                 + (' [low]' if g['confidence'] == 'low' else '')) if g else '(AI has nothing)'
        verdict = f"{same(s['scorer'], g['scorer']):7} {same(s['points'], g['points'])}" if s and g else ''
        print(f'{left:38} | {right:44} | {verdict}')
        if s and g:
            matched.append({**{k: v for k, v in s.items() if k != 'wall'}, 't': g['t']})
    truth = {'note': live.get('note', '') + ' Matched to the video by order (align_live.py); unmatched sheet baskets left out.',
             'final_score': live['final_score'], 'baskets': matched}
    vid = plays_path.name.split('_')[0]
    out = plays_path.with_name(f'truth_{vid}.json')
    out.write_text(json.dumps(truth, indent=1))
    print(f'{len(matched)}/{len(sheet)} sheet baskets matched; saved {out.name}')


if __name__ == '__main__':
    main()
