"""Step 3 of the AI stats test: Gemini's play-by-play vs the game scored in the app.

Names stay local: Gemini only ever sees IDs; tool/ai/out/names_<video>.json
maps them to the crew's player names here.

  python3 tool/ai/compare.py <plays json> <crew snapshot json> <names json> <game id prefix>
"""
import collections
import json
import sys

SHOTS = {'insideMade': 'made 2', 'outsideMade': 'made 3', 'ftMade': 'made FT'}


def baskets_and_assists(events, name_of, team_of):
    """Made baskets as (team, scorer, kind) and assists as (passer -> scorer)."""
    baskets, assists = [], []
    last_shot = None
    for e in events:
        who = name_of(e)
        if e['type'] in SHOTS:
            last_shot = (team_of(e), who, SHOTS[e['type']])
            baskets.append(last_shot)
        elif e['type'] == 'assist' and last_shot:
            assists.append(f'{who} -> {last_shot[1]}')
    return baskets, assists


def overlap(a, b):
    ca, cb = collections.Counter(a), collections.Counter(b)
    return sum((ca & cb).values()), ca - cb, cb - ca


def main():
    plays_f, crew_f, names_f, game_prefix = sys.argv[1:5]
    plays = json.load(open(plays_f))
    crew = json.load(open(crew_f))
    names = json.load(open(names_f))
    players = {p['id']: p['name'] for p in crew['players']}
    game = next(g for g in crew['games'] if g['id'].startswith(game_prefix))
    team_names = [t['name'].lower() for t in game['teams']]

    key_events = sorted(game['events'], key=lambda e: e['at'])
    k_b, k_a = baskets_and_assists(key_events, lambda e: players.get(e.get('playerId'), 'team'), lambda e: team_names[e['team']])
    g_b, g_a = baskets_and_assists(plays['events'], lambda e: names.get(e['player'], 'unknown'), lambda e: e['team'])

    def score(bs):
        s = collections.Counter()
        for team, _, kind in bs:
            s[team] += {'made 2': 2, 'made 3': 3, 'made FT': 1}[kind]
        return dict(s)

    print('FINAL SCORE   app:', score(k_b), '  gemini:', score(g_b))
    hit, missed, extra = overlap(k_b, g_b)
    print(f'\nBASKETS: {hit} of {len(k_b)} right (scorer + 2/3 both correct); Gemini logged {len(g_b)}')
    for (t, who, kind), n in missed.items():
        print(f'  missed: {who} {kind} x{n}')
    for (t, who, kind), n in extra.items():
        print(f'  wrong/extra: {who} {kind} x{n}')
    hit, missed, extra = overlap(k_a, g_a)
    print(f'\nASSISTS: {hit} of {len(k_a)} right; Gemini logged {len(g_a)}')
    for a, n in missed.items():
        print(f'  missed: {a} x{n}')
    for a, n in extra.items():
        print(f'  wrong/extra: {a} x{n}')

    k_pts, g_pts = collections.Counter(), collections.Counter()
    for t, who, kind in k_b:
        k_pts[who] += {'made 2': 2, 'made 3': 3, 'made FT': 1}[kind]
    for t, who, kind in g_b:
        g_pts[who] += {'made 2': 2, 'made 3': 3, 'made FT': 1}[kind]
    print('\nPOINTS BY PLAYER (app / gemini)')
    for who in sorted(set(k_pts) | set(g_pts), key=lambda w: -k_pts[w]):
        mark = '' if k_pts[who] == g_pts[who] else '  <-'
        print(f'  {who:12} {k_pts[who]:>2} / {g_pts[who]:>2}{mark}')


if __name__ == '__main__':
    main()
