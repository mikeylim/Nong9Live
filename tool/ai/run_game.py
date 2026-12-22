"""Tests one game on this Mac with the app's own AI steps (functions/jobs.py), from a photo of each player.

  tool/ai/.venv/bin/python tool/ai/run_game.py <youtube link> --name dec15_g1 --photos <folder> \
      --black "Hosuk,Bonjin,..." --white "Youngbin,Yongkyu,..." [--to 11] [--dry-run]

<folder> holds one or more pictures per player named <Player>_front.jpg, <Player>_back.png, or <Player>.png.
Every step is saved to tool/ai/out/<name>_job.json, so running the same command again continues where it
stopped (Gemini busy, or the free daily allowance used up) without repeating finished requests.

Writes tool/ai/out/<name>_first.json (the play-by-play) and <name>_final.json (after the close-up re-check),
both with players by name, plus <name>_draft.json (the app's draft format). Nothing is written to the app.

Player names stay on this Mac: Gemini sees codes (BLACK-1) and photos labelled with codes, and a request is
refused if a name slips into its text.
"""
import argparse
import io
import json
import pathlib
import re
import sys
import time
from datetime import datetime, timezone

from PIL import Image, ImageOps

ROOT = pathlib.Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'functions'))
sys.path.insert(0, str(ROOT / 'tool/ai'))

import jobs  # noqa: E402
from gemini import api_key  # noqa: E402
from gemini_client import Busy, GeminiClient, OutOfQuota  # noqa: E402
from pipeline import MODEL, SHIRTS, apply_recheck, youtube_id  # noqa: E402

OUT = ROOT / 'tool/ai/out'
VIEWS = ('front', 'back', 'side')


def load_photos(folder: pathlib.Path, players: list[str]) -> dict[str, list[tuple[str, bytes]]]:
    """Player -> [(view, jpeg bytes)]; re-encoding drops any metadata."""
    out: dict[str, list[tuple[str, bytes]]] = {}
    by_name = {p.lower(): p for p in players}
    for f in sorted(folder.iterdir()):
        if f.suffix.lower() not in ('.jpg', '.jpeg', '.png', '.webp'):
            continue
        stem, view = f.stem, 'front'
        if '_' in stem and stem.rsplit('_', 1)[1].lower() in VIEWS:
            stem, view = stem.rsplit('_', 1)
        player = by_name.get(stem.lower())
        if not player:
            print(f'! {f.name}: not a player in this game, skipped')
            continue
        with Image.open(f) as im:
            buf = io.BytesIO()
            ImageOps.exif_transpose(im).convert('RGB').save(buf, 'JPEG', quality=92)
        out.setdefault(player, []).append((view.lower(), buf.getvalue()))
    return out


class LocalStorage:
    def __init__(self, game, photos):
        self._game, self._photos = game, photos

    def game(self):
        return self._game

    def photos(self, game):
        return self._photos


class Guarded:
    """Gemini, but a request whose text contains a player's name is never sent."""

    def __init__(self, names, model_name):
        self.names = names
        self.model_name = model_name

    def ask(self, parts):
        text = '\n'.join(p.get('text', '') for p in parts)
        leaked = [n for n in self.names if re.search(rf'\b{re.escape(n)}\b', text, re.IGNORECASE)]
        if leaked:
            raise SystemExit(f'Refusing to send: player names in the request ({", ".join(leaked)})')
        return GeminiClient(api_key(), model=self.model_name, budget=3000, reserve=600, waits=(600,)).ask(parts)


def named(events: list[dict], known: dict[str, str]) -> list[dict]:
    return [{**e, 'code': e.get('player'), 'player': known.get(e.get('player'), 'unknown')} for e in events]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('url')
    ap.add_argument('--name', required=True, help='short name for the output files, e.g. dec15_g1')
    ap.add_argument('--photos', required=True)
    ap.add_argument('--black', required=True, help='players in black, comma separated')
    ap.add_argument('--white', required=True, help='players in white, comma separated')
    ap.add_argument('--to', type=int, default=11)
    ap.add_argument('--model', default=MODEL, help=f'Gemini model (default: the app\'s, {MODEL})')
    ap.add_argument('--dry-run', action='store_true', help='show what is ready, without calling Gemini')
    a = ap.parse_args()

    sides = {s: [n.strip() for n in getattr(a, s).split(',') if n.strip()] for s in ('black', 'white')}
    players = sides['black'] + sides['white']
    photos = load_photos(pathlib.Path(a.photos), players)
    missing = [p for p in players if p not in photos]
    print(f'video {youtube_id(a.url)}; black {len(sides["black"])}, white {len(sides["white"])}; '
          f'photos for {len(photos)}/{len(players)}' + (f' (missing {", ".join(missing)})' if missing else ''))
    game = {
        'status': 'draft', 'events': [], 'rules': {'scoring': 'standard', 'targetScore': a.to},
        'videos': [{'id': 'v', 'url': a.url}],
        'teams': [{'name': s, 'colorValue': 0xFF000000 | SHIRTS[s], 'playerIds': sides[s]} for s in sides],
    }
    path = OUT / f'{a.name}_job.json'
    job = json.loads(path.read_text()) if path.exists() else {'videoId': 'v', 'step': 'roster'}
    if a.dry_run:
        print(f'next step: {job["step"]} (nothing sent)')
        return

    model = Guarded(players, a.model)
    print(f'model {a.model}')
    storage = LocalStorage(game, photos)
    busy = 0
    while job['step'] != 'done':
        step = job['step']
        t = time.time()
        try:
            result = jobs.run_step(job, storage, model, datetime.now(timezone.utc).isoformat())
        except OutOfQuota:
            raise SystemExit(f"{step}: today's free Gemini allowance is used up. Run this again after it resets "
                             '(midnight Pacific); finished steps are saved.')
        except Busy as e:
            busy += 1
            # Busy answers count toward the free daily allowance: a few tries, far apart.
            if busy > 2:
                raise SystemExit(f'{step}: Gemini is still busy ({e}). Run this again later; finished steps are saved.')
            print(f'{step}: Gemini is busy, waiting 15 minutes ({busy}/2)', flush=True)
            time.sleep(900)
            continue
        usage = result.pop('usage', [])
        cost = job.setdefault('cost', {'requests': 0, 'input': 0, 'output': 0})
        cost['requests'] += len(usage)
        cost['input'] += sum(u.get('promptTokenCount', 0) for u in usage)
        cost['output'] += sum(u.get('candidatesTokenCount', 0) + u.get('thoughtsTokenCount', 0) for u in usage)
        job.update(result)
        path.write_text(json.dumps(job, indent=1))
        print(f'{step}: done in {time.time() - t:.0f}s ({len(usage)} request(s))', flush=True)

    known = job['roster'].get('known', {})
    events, calls = job['plays']['events'], job['plays'].get('calls', [])
    final = apply_recheck(events, {int(k): v for k, v in job['answers'].items()}, 2, 3)
    for label, evs in (('first', events), ('final', final)):
        (OUT / f'{a.name}_{label}.json').write_text(json.dumps(
            {'events': named(evs, known), 'score_calls_heard': calls, 'gaps': job['draft']['gaps']}, indent=1))
    (OUT / f'{a.name}_draft.json').write_text(json.dumps(job['draft'], indent=1))
    c = job['cost']
    print(f"total: {c['requests']} requests, {c['input']:,} tokens in, {c['output']:,} out")


if __name__ == '__main__':
    main()
