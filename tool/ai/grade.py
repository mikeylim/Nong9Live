"""Grades a Gemini play-by-play against a confirmed answer key, play by play.

Baskets are matched by time (within a few seconds) and team; then the scorer,
2-or-3 and the assist are checked. Names stay local (IDs -> names map).

  python3 tool/ai/grade.py <truth json> <names json> <plays json> [<plays json> ...]
"""
import json
import pathlib
import sys

POINTS = {'insideMade': 2, 'outsideMade': 3, 'ftMade': 1}


def secs(t):
    m, s = t.split(':')
    return int(m) * 60 + float(s)


def team_key(label):
    """'white / light grey' -> 'white', 'dark (black...)' -> 'black': Gemini words shirt colours its own way."""
    word = label.replace('/', ' ').replace('(', ' ').split()[0].lower() if label else ''
    return {'dark': 'black', 'light': 'white', 'grey': 'gray'}.get(word, word)


def gemini_baskets(events, names):
    out = []
    for i, e in enumerate(events):
        if e['type'] in POINTS:
            nxt = events[i + 1] if i + 1 < len(events) else None
            assist = names.get(nxt['player'], 'unknown') if nxt and nxt['type'] == 'assist' else 'none'
            out.append({'t': secs(e['t']), 'team': team_key(e['team']), 'scorer': names.get(e['player'], 'unknown'),
                        'points': POINTS[e['type']], 'assist': assist})
    return out


def grade(truth, names, plays_path, window=5, verbose=True):
    plays = json.loads(pathlib.Path(plays_path).read_text())
    roster_f = pathlib.Path(plays_path).with_name(plays.get('roster_file', '-'))
    if roster_f.exists() and json.loads(roster_f.read_text()).get('names'):
        names = json.loads(roster_f.read_text())['names']  # photo rosters carry their own ID -> name map
    g = gemini_baskets(plays['events'], names)
    used = set()
    found = scorer = pts = ast = ast_n = 0
    lines = []
    for b in truth['baskets']:
        t = secs(b['t'])
        cut = '  (cut from the video)' if b.get('off_camera') else ''
        cands = [(abs(x['t'] - t), i) for i, x in enumerate(g)
                 if i not in used and x['team'] == team_key(b['team']) and abs(x['t'] - t) <= window]
        if not cands:
            lines.append(f"  {b['t']} {b['scorer']:12} {b['points']}pt  MISSED{cut}")
            continue
        i = min(cands)[1]
        used.add(i)
        x = g[i]
        found += 1
        ok_s, ok_p = x['scorer'] == b['scorer'], x['points'] == b['points']
        scorer += ok_s
        pts += ok_p
        a_txt = ''
        if b['assist'] is not None:
            ast_n += 1
            ok_a = x['assist'] == b['assist']
            ast += ok_a
            a_txt = f"  assist {'ok' if ok_a else 'WRONG: ' + x['assist']}"
        lines.append(f"  {b['t']} {b['scorer']:12} {b['points']}pt  scorer {'ok' if ok_s else 'WRONG: ' + x['scorer']}"
                     f"  {'' if ok_p else 'points WRONG: ' + str(x['points'])}{a_txt}{cut}")
    extra = [x for i, x in enumerate(g) if i not in used]
    score = {}
    for x in g:
        score[x['team']] = score.get(x['team'], 0) + x['points']
    n = len(truth['baskets'])
    print(f"\n{pathlib.Path(plays_path).name}")
    print(f"  baskets found {found}/{n}, scorer right {scorer}/{n}, 2-or-3 right {pts}/{found}, "
          f"assists right {ast}/{ast_n}, extra baskets {len(extra)}, score {score} (truth {truth['final_score']})")
    if verbose:
        print('\n'.join(lines))
        for x in extra:
            print(f"  EXTRA basket at {int(x['t'] // 60):02d}:{int(x['t'] % 60):02d} by {x['scorer']}")


def main():
    args = sys.argv[1:]
    window = 5
    if '--window' in args:  # wider for live scoresheets: taps land a few seconds after the basket
        i = args.index('--window')
        window = float(args[i + 1])
        del args[i:i + 2]
    truth = json.loads(pathlib.Path(args[0]).read_text())
    names = json.loads(pathlib.Path(args[1]).read_text())
    for p in args[2:]:
        grade(truth, names, p, window=window)


if __name__ == '__main__':
    main()
