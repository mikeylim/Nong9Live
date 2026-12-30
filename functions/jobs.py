"""Runs one step of an AI job. Storage and Gemini are passed in, so tests can fake both."""
from __future__ import annotations

import base64
import json
from typing import Protocol

from pipeline import (CLIPS_PER_REQUEST, JobError, apply_recheck, build_draft, clip_window, describe_photos_prompt,
                      describe_video_prompt, made_shots, parse_json, plays_prompt, points_for, recheck_prompt,
                      score_gaps, secs, side_shirts, who_by_baskets, with_names, youtube_id)

STEP_LABELS = {
    'roster': 'Getting to know the players',
    'plays': 'Watching the game',
    'recheck': 'Checking each basket up close',
    'draft': 'Writing the draft',
}


class BadRequest(Exception):
    """Gemini refused the request itself (e.g. too many clips in one go)."""


class Unreadable(Exception):
    """Gemini answered, but not with the JSON it was asked for (or with nothing). Asking again usually works."""


class Storage(Protocol):
    def game(self) -> dict: ...

    def photos(self, game: dict) -> dict[str, list[tuple[str, bytes]]]:
        """Check-in photos of the game's players that day: playerId -> [(view, jpeg bytes)]."""
        ...

    def names(self) -> dict[str, str]:
        """playerId -> name, for the plays people read in the app. Never sent to Gemini."""
        ...


class Model(Protocol):
    def ask(self, parts: list[dict]) -> tuple[str, dict]:
        """(text, usage) for a request; raises BadRequest, or the client's busy/quota errors."""
        ...


def video_part(yid: str, fps: float | None = None, clip: tuple[int, int] | None = None) -> dict:
    part = {'file_data': {'file_uri': f'https://www.youtube.com/watch?v={yid}'}}
    meta = {}
    if fps:
        meta['fps'] = fps
    if clip:
        meta['start_offset'], meta['end_offset'] = f'{clip[0]}s', f'{clip[1]}s'
    if meta:
        part['video_metadata'] = meta
    return part


def image_parts(images: list[tuple[str, bytes]]) -> list[dict]:
    parts = []
    for label, data in images:
        parts.append({'text': label})
        parts.append({'inline_data': {'mime_type': 'image/jpeg', 'data': base64.b64encode(data).decode()}})
    return parts


def _best_photos(photos: dict[str, list[tuple[str, bytes]]]) -> dict[str, list[tuple[str, bytes]]]:
    """A picture cut from the night's own videos (view "video") shows what a player really wore, so when
    there is one, the player's other photos are left out."""
    return {pid: [s for s in shots if s[0] == 'video'] or shots for pid, shots in photos.items()}


def _photo_images(roster: dict, photos: dict[str, list[tuple[str, bytes]]]) -> list[tuple[str, bytes]]:
    by_player = {pid: code for code, pid in roster.get('known', {}).items()}
    return [(f'Reference photo of {by_player[pid]} ({view})', data)
            for pid, shots in photos.items() if pid in by_player for view, data in shots]


def run_step(job: dict, storage: Storage, model: Model, now_iso: str) -> dict:
    """Runs the job's current step and returns what to save: the next step's inputs and 'step'.
    The last step returns {'draft': ..., 'step': 'done'}; 'usage' lists what each request cost.

    A job with 'listOnly' is for a finished game: it only makes the list of rebounds, steals and blocks to check
    (roster, then plays for each of the game's videos) and has no draft, so the game itself is never changed."""
    game = storage.game()
    list_only = bool(job.get('listOnly'))
    if not list_only and (game.get('events') or []) and game.get('status') != 'draft':
        raise JobError('This game already has plays scored in the app, so the AI would mix with them.')
    videos = game.get('videos') or []
    link = next((v for v in videos if v.get('id') == job.get('videoId')), videos[0] if videos else None)
    if link is None:
        raise JobError("This game has no video yet. Add its YouTube link on the game's page first.")
    yid = youtube_id(link['url'])
    rules = game.get('rules') or {}
    inside, outside = points_for(rules)
    to = rules.get('targetScore')
    shirts = side_shirts(game)
    step = job.get('step') or 'roster'
    usage = []

    def ask(parts):
        text, u = model.ask(parts)
        usage.append(u)
        try:
            return parse_json(text)
        except json.JSONDecodeError as e:
            raise Unreadable(f'{e}; {len(text)} characters, starting {text[:200]!r}') from e

    if step == 'roster':
        sides = [list(t.get('playerIds') or []) for t in game['teams']]
        everyone = [p for side in sides for p in side]
        if not everyone:
            raise JobError('Pick who played on each team first, so the AI knows how many players to look for.')
        photos = _best_photos(storage.photos(game))
        # In a list, one player a side can be without: they're the one who matches none of the others.
        missing = {p for p in everyone if not photos.get(p)}
        if all(sum(p in missing for p in side) <= (1 if list_only and len(side) > 1 else 0) for side in sides):
            # Everyone has a check-in photo: the AI learns who's who from the photos.
            codes = {p: f'{shirts[t].upper()}-{i + 1}' for t, side in enumerate(sides) for i, p in enumerate(side)}
            roster = {'known': {c: p for p, c in codes.items()}, 'photos': True}
            got = ask([*image_parts(_photo_images(roster, photos)),
                       {'text': describe_photos_prompt([c for p, c in codes.items() if p not in missing])}])
            described = {d.get('id'): d for d in got.get('players', [])}
            described |= {codes[p]: {'notes': 'no photo; the one in this shirt who is none of the others'}
                          for p in missing}
            roster['teams'] = [{'shirt': shirts[t], 'players': [{**described.get(codes[p], {}), 'id': codes[p]}
                                                                  for p in side]} for t, side in enumerate(sides)]
        else:
            # No photos for everyone: the AI describes the players in the video; a person matches the
            # codes to names in the app's review.
            got = ask([video_part(yid, fps=1), {'text': describe_video_prompt(shirts, [len(s) for s in sides])}])
            people = got.get('players', [])
            roster = {'known': {}, 'photos': False, 'teams': [
                {'shirt': s, 'players': [p for p in people if str(p.get('id', '')).upper().startswith(s.upper() + '-')]}
                for s in shirts]}
            if not any(t['players'] for t in roster['teams']):
                raise JobError('The AI could not make out the players in this video. Is it the right video?')
        return {'roster': roster, 'step': 'plays', 'usage': usage}

    roster = job.get('roster') or {}
    if step == 'plays':
        cursor = int(job.get('cursor') or 0)
        if list_only:
            link = [v for v in videos if v.get('anchorMs')][cursor]
            yid = youtube_id(link['url'])
        images = _photo_images(roster, _best_photos(storage.photos(game))) if roster.get('photos') else []
        got = ask([*image_parts(images), video_part(yid, fps=2),
                   {'text': plays_prompt(roster, inside, outside, to, photos=bool(images))}])
        events = [e for e in got.get('events', []) if isinstance(e, dict) and e.get('t') and e.get('type')]
        if not events:
            raise JobError('The AI found no plays in this video. Is it the right video?')
        if list_only:
            who = roster.get('known') or who_by_baskets(events, game, link, shirts)
            done = (job.get('plays') or {}).get('events') or [] if cursor else []
            more = cursor + 1 < sum(1 for v in videos if v.get('anchorMs'))
            return {'plays': {'events': done + with_names(events, who, storage.names(), link['id']), 'calls': []},
                    'step': 'plays' if more else 'done', 'cursor': cursor + 1, 'usage': usage}
        return {'plays': {'events': events, 'calls': got.get('score_calls_heard') or []},
                'step': 'recheck', 'cursor': 0, 'answers': {}, 'usage': usage}

    plays = job.get('plays') or {}
    events = plays.get('events') or []
    if step == 'recheck':
        shots = made_shots(events)
        cursor = int(job.get('cursor') or 0)
        chunk = shots[cursor:cursor + CLIPS_PER_REQUEST]
        answers = dict(job.get('answers') or {})
        if chunk:
            clips, parts = [], []
            for n, i in enumerate(chunk):
                t = secs(events[i]['t'])
                start, end = clip_window(t)
                clips.append({'at': t - start, 'team': events[i].get('team'), 'type': events[i]['type']})
                parts += [{'text': f'Clip {n + 1}:'}, video_part(yid, fps=8, clip=(start, end))]
            try:
                got = ask([*parts, {'text': recheck_prompt(roster, clips, inside, outside)}]).get('clips', [])
            except BadRequest:
                # Some models take one video per request: check the clips one at a time.
                got = []
                for n in range(len(chunk)):
                    one = ask([parts[2 * n + 1], {'text': recheck_prompt(roster, [clips[n]], inside, outside)}])
                    got += [{**a, 'clip': n + 1} for a in one.get('clips', [])[:1]]
            for a in got:
                k = a.get('clip')
                if isinstance(k, int) and 1 <= k <= len(chunk):
                    answers[str(chunk[k - 1])] = a
            cursor += len(chunk)
        return {'answers': answers, 'cursor': cursor, 'step': 'draft' if cursor >= len(shots) else 'recheck',
                'usage': usage}

    if step == 'draft':
        fixed = apply_recheck(events, {int(k): v for k, v in (job.get('answers') or {}).items()}, inside, outside)
        gaps = score_gaps(fixed, plays.get('calls'), inside, outside)
        draft = build_draft(video_link_id=link['id'], roster=roster, events=fixed, gaps=gaps, shirts=shirts,
                            created_at=now_iso)
        return {'draft': draft, 'step': 'done', 'usage': usage}

    raise JobError(f'Unknown step: {step}')
