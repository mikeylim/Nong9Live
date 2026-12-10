"""Build a roster from game-day photos instead of guessing from the video.

Put that day's photos in a folder (never committed), named by player:

    tool/ai/photos/2026-12-15/
        Dohyun.jpg            front, full body, shoes visible
        Dohyun_back.jpg       back (the camera often sees backs)
        Kyoung hwan.jpg       spaces and capitals don't matter; close spellings are matched
        group_black.jpg       optional group photo per team...
        groups.txt            ...with one line each:  group_black.jpg: Dohyun, Jaeho, Taehan, Yongkyu, Youngbin
                              (names left to right)

Then, with the line-ups straight from the app (see fetch_games.cjs):

    tool/ai/.venv/bin/python tool/ai/photo_roster.py <youtube link> \\
        --photos tool/ai/photos/2026-12-15 --crew tool/ai/out/crew_2026-12-15.json --game 2

or typed by hand:

        --team "black=Dohyun,Jaeho,Taehan,Yongkyu,Youngbin" --team "white=Paul,Kyoung hwan,Bonjin,Dongjoon,Youngsang"

Photos are shrunk, turned upright and stripped of hidden data (GPS location,
phone model) before anything is sent. Names never leave this computer: Gemini
sees IDs like BLACK-1, and the ID -> name map is kept in the local roster file.
"""
import argparse
import difflib
import json
import pathlib
import re

from gemini import ROOT, generate, image_parts, youtube_url

VIEWS = {'front', 'back', 'side', 'left', 'right', 'full', 'face', '1', '2', '3', '4', '5'}
EXTS = {'.jpg', '.jpeg', '.png', '.heic', '.webp'}


def norm(s: str) -> str:
    return re.sub(r'[^a-z0-9가-힣]', '', s.lower())


def match_name(stem: str, names: list[str]) -> str | None:
    by_norm = {norm(n): n for n in names}
    if norm(stem) in by_norm:
        return by_norm[norm(stem)]
    close = difflib.get_close_matches(norm(stem), list(by_norm), n=1, cutoff=0.8)
    return by_norm[close[0]] if close else None


def prepare(src: pathlib.Path, dst: pathlib.Path) -> pathlib.Path:
    """Upright, at most 1024 px, JPEG, no metadata."""
    from PIL import Image, ImageOps  # tool/ai/.venv (pip install -r tool/ai/requirements.txt)

    try:
        import pillow_heif  # optional, for iPhone HEIC photos

        pillow_heif.register_heif_opener()
    except ImportError:
        pass
    with Image.open(src) as im:
        im = ImageOps.exif_transpose(im).convert('RGB')
        im.thumbnail((1024, 1024))
        dst.parent.mkdir(parents=True, exist_ok=True)
        im.save(dst, 'JPEG', quality=85)  # no exif= argument: metadata is dropped
    return dst


DESCRIBE = """These are reference photos of pickup basketball players, taken at the gym on game day,
labelled by ID ({ids}). Later you'll have to spot these players in a distant, moving game video
where teams wear the same shirt colour and there are no jersey numbers.

For each ID, describe what will identify them FROM A DISTANCE: relative height and build (compare
players if group photos allow), hair/head (headband, cap...), big facial features only (beard,
glasses), exact shirt (sleeves or sleeveless, logos, layers), shorts or pants colour and length,
socks, shoes (colours!), and accessories (knee or arm sleeves, watch, tape).

Return JSON:
{{"teams": [{{"shirt": "colour", "players": [{{"id": "ID", "height": "tallest / tall / average / short / shortest",
"build": "...", "head": "...", "face": "...", "clothing": "...", "shoes": "...", "style_of_play": "unknown",
"notes": "the single most distinctive thing, and who they could be confused with"}}]}}]}}"""


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('url')
    ap.add_argument('--photos', required=True)
    ap.add_argument('--team', action='append', help='"colour=Name1,Name2,..." (or use --crew + --game)')
    ap.add_argument('--crew', help='crew snapshot from fetch_games.cjs: heights, and line-ups with --game')
    ap.add_argument('--game', type=int, help='game number in the app for this video (needs --crew)')
    ap.add_argument('--model', default='gemini-4-hydrogen')
    a = ap.parse_args()

    vid = youtube_url(a.url).split('v=')[1]
    folder = pathlib.Path(a.photos)
    teams = []
    if a.game:
        if not a.crew:
            raise SystemExit('--game needs --crew (a snapshot from fetch_games.cjs)')
        snap = json.loads(pathlib.Path(a.crew).read_text())
        pname = {p['id']: p['name'] for p in snap['players']}
        day = max(snap['days'], key=lambda d: d.get('createdAt', ''))  # newest run on that date
        game = next((g for g in snap['games'] if g['gameDayId'] == day['id'] and g['number'] == a.game), None)
        if not game:
            raise SystemExit(f'No game {a.game} in the run on {day["date"][:10]}')
        for t in game['teams']:
            teams.append((t['name'].strip().lower(), [pname.get(i, i) for i in t['playerIds']]))
        print('line-ups from the app:', '; '.join(f'{c}: {", ".join(ns)}' for c, ns in teams))
    for t in a.team or []:
        colour, names = t.split('=', 1)
        teams.append((colour.strip().lower(), [n.strip() for n in names.split(',') if n.strip()]))
    if len(teams) != 2:
        raise SystemExit('Need two teams: --team twice, or --crew + --game')
    all_names = [n for _, ns in teams for n in ns]
    ids, names_by_id = {}, {}
    for colour, ns in teams:
        for i, n in enumerate(ns, 1):
            ids[n] = f'{colour.upper()}-{i}'
            names_by_id[ids[n]] = n

    heights = {}
    if a.crew:
        for p in json.loads(pathlib.Path(a.crew).read_text())['players']:
            if p.get('heightCm') and p['name'] in ids:
                heights[ids[p['name']]] = round(p['heightCm'])

    cache = ROOT / 'tool/ai/out/photo_cache' / vid
    images, photos_by_id, problems = [], {}, []
    groups = {}
    if (folder / 'groups.txt').exists():
        for line in (folder / 'groups.txt').read_text().splitlines():
            if ':' in line:
                f, ns = line.split(':', 1)
                groups[f.strip()] = [n.strip() for n in ns.split(',') if n.strip()]
    for f in sorted(folder.iterdir()):
        if f.suffix.lower() not in EXTS:
            continue
        if f.name in groups:
            people = []
            for n in groups[f.name]:
                m = match_name(n, all_names)
                people.append(ids[m] if m else '?')
                if not m:
                    problems.append(f'{f.name}: "{n}" is not on either team')
            out = prepare(f, cache / f'{f.stem if f.stem.startswith("group") else "group_" + f.stem}.jpg')
            images.append({'label': f'Group photo, left to right: {", ".join(people)}', 'path': str(out)})
            continue
        stem, view = f.stem, 'front'
        if '_' in stem and stem.rsplit('_', 1)[1].lower() in VIEWS:
            stem, view = stem.rsplit('_', 1)[0], stem.rsplit('_', 1)[1].lower()
        name = match_name(stem, all_names)
        if not name:
            problems.append(f'{f.name}: no player on these teams matches "{stem}"')
            continue
        pid = ids[name]
        out = prepare(f, cache / f'{pid}_{view}_{len(photos_by_id.get(pid, []))}.jpg')
        photos_by_id.setdefault(pid, []).append(str(out))
        images.append({'label': f'Reference photo of {pid} ({view})', 'path': str(out)})
    missing = [f'{pid} ({n})' for n, pid in ids.items() if pid not in photos_by_id and not any(pid in im['label'] for im in images)]
    for p in problems:
        print('!', p)
    if missing:
        print('! no photo for:', ', '.join(missing))
    if not images:
        raise SystemExit('No usable photos found.')

    prompt = DESCRIBE.format(ids=', '.join(names_by_id))
    if heights:
        prompt += '\nKnown heights: ' + ', '.join(f'{k} {v} cm' for k, v in heights.items())
    text, usage = generate([*image_parts(images), {'text': prompt}], a.model, high_res=True)
    described = {p['id']: p for t in json.loads(text).get('teams', []) for p in t.get('players', [])}
    blank = {'height': 'unknown', 'build': 'unknown', 'head': 'unknown', 'face': 'unknown', 'clothing': 'unknown',
             'shoes': 'unknown', 'style_of_play': 'unknown', 'notes': 'no photo'}
    # Teams and shirt colours come from the app's line-ups, not from Gemini.
    roster = {'teams': [
        {'shirt': colour, 'players': [{**blank, **described.get(ids[n], {}), 'id': ids[n]} for n in ns]}
        for colour, ns in teams
    ]}
    for team in roster['teams']:
        for p in team['players']:
            if p['id'] in heights:
                p['height_cm'] = heights[p['id']]
    roster['source'] = 'photos'
    roster['images'] = images  # labels use IDs only; sent with every play-by-play / verify request
    roster['names'] = names_by_id  # LOCAL ONLY: never put into prompts
    path = ROOT / 'tool/ai/out' / f'{vid}_roster_photos.json'
    path.write_text(json.dumps(roster, indent=2, ensure_ascii=False))
    print(f'saved {path.relative_to(ROOT)}: {len(images)} photos, {sum(len(t["players"]) for t in roster["teams"])} players described')
    print('usage:', json.dumps({k: usage.get(k) for k in ('promptTokenCount', 'candidatesTokenCount', 'seconds')}))


if __name__ == '__main__':
    main()
