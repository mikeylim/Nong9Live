"""Cloud Functions for "Make stats with AI".

The app asks for stats by writing crews/{crewId}/aiJobs/{gameId} with state "queued". Each write
that leaves a job queued runs one step (see jobs.py), saves its result and queues the next step, so
no single run comes near the 9-minute limit. When Gemini is busy or the free daily allowance is used
up, the job waits; a scheduled function puts waiting jobs back in the queue when it's time.
The finished draft is written to the game (status "draft"), where a scorekeeper reviews it.
"""
from __future__ import annotations

import base64
import logging
from datetime import datetime, timedelta, timezone
from zoneinfo import ZoneInfo

from firebase_admin import firestore, initialize_app
from firebase_functions import firestore_fn, options, params, scheduler_fn
from google.cloud.firestore_v1 import FieldFilter, Increment

import jobs
from gemini_client import Busy, GeminiClient, OutOfQuota
from pipeline import JobError

initialize_app()
GEMINI_API_KEY = params.SecretParam('GEMINI_API_KEY')
DB_REGION = 'northamerica-northeast2'  # Firestore triggers run where the database is (Toronto)


def _now() -> datetime:
    return datetime.now(timezone.utc)


def _next_quota_reset() -> datetime:
    """Gemini's daily allowance resets at midnight Pacific time."""
    pacific = _now().astimezone(ZoneInfo('America/Los_Angeles'))
    midnight = (pacific + timedelta(days=1)).replace(hour=0, minute=5, second=0, microsecond=0)
    return midnight.astimezone(timezone.utc)


class FirestoreStorage:
    def __init__(self, db, crew_id: str, game_id: str):
        self.db, self.crew, self.game_id = db, crew_id, game_id

    def game(self) -> dict:
        snap = self.db.document(f'crews/{self.crew}/games/{self.game_id}').get()
        if not snap.exists:
            raise JobError('This game was deleted.')
        return snap.to_dict()

    def photos(self, game: dict) -> dict[str, list[tuple[str, bytes]]]:
        wanted = {p for t in game.get('teams', []) for p in t.get('playerIds', [])}
        out: dict[str, list[tuple[str, bytes]]] = {}
        metas = (self.db.collection(f'crews/{self.crew}/checkins')
                 .where(filter=FieldFilter('gameDayId', '==', game['gameDayId'])).stream())
        for m in metas:
            meta = m.to_dict()
            if meta.get('playerId') not in wanted:
                continue
            photo = self.db.document(f'crews/{self.crew}/checkinPhotos/{m.id}').get()
            if photo.exists and photo.get('data'):
                out.setdefault(meta['playerId'], []).append((meta.get('view', 'front'), base64.b64decode(photo.get('data'))))
        return out

    def names(self) -> dict[str, str]:
        players = (p.to_dict() for p in self.db.collection(f'crews/{self.crew}/players').stream())
        return {p['id']: p.get('nickname') or p['name'] for p in players}


@firestore.transactional
def _claim(tx, ref) -> dict | None:
    """Marks a queued job as running, once: events can arrive twice."""
    snap = ref.get(transaction=tx)
    if not snap.exists or snap.get('state') != 'queued':
        return None
    tx.update(ref, {'state': 'running', 'updatedAt': firestore.SERVER_TIMESTAMP})
    return snap.to_dict()


@firestore_fn.on_document_written(
    document='crews/{crewId}/aiJobs/{gameId}',
    region=DB_REGION,
    timeout_sec=540,
    memory=options.MemoryOption.GB_1,
    max_instances=3,
    secrets=[GEMINI_API_KEY],
)
def run_ai_job(event: firestore_fn.Event[firestore_fn.Change[firestore_fn.DocumentSnapshot | None]]) -> None:
    after = event.data.after
    if after is None or not after.exists or (after.to_dict() or {}).get('state') != 'queued':
        return
    db = firestore.client()
    ref = after.reference
    job = _claim(db.transaction(), ref)
    if job is None:
        return
    crew_id, game_id = event.params['crewId'], event.params['gameId']
    step = job.get('step') or 'roster'
    try:
        result = jobs.run_step(job, FirestoreStorage(db, crew_id, game_id), GeminiClient(GEMINI_API_KEY.value),
                               _now().isoformat())
    except OutOfQuota:
        ref.update({'state': 'waiting', 'retryAt': _next_quota_reset().isoformat(), 'updatedAt': firestore.SERVER_TIMESTAMP,
                    'message': "Gemini's free daily allowance is used up. This continues by itself after it resets "
                               '(midnight Pacific time).'})
        return
    except Busy as e:
        waits = int(job.get('busyWaits') or 0) + 1
        retry = _now() + timedelta(minutes=15 if waits < 4 else 60)
        logging.warning('Gemini busy on %s/%s (%s): %s', crew_id, game_id, step, e)
        ref.update({'state': 'waiting', 'retryAt': retry.isoformat(), 'busyWaits': waits,
                    'updatedAt': firestore.SERVER_TIMESTAMP,
                    'message': 'Gemini is busy right now. This tries again by itself in a few minutes.'})
        return
    except JobError as e:
        ref.update({'state': 'failed', 'message': str(e), 'updatedAt': firestore.SERVER_TIMESTAMP})
        return
    except Exception as e:  # noqa: BLE001 - anything else: tell the app, keep the details in the logs
        logging.exception('AI job %s/%s failed at %s', crew_id, game_id, step)
        ref.update({'state': 'failed', 'error': repr(e)[:500], 'updatedAt': firestore.SERVER_TIMESTAMP,
                    'message': 'Something went wrong while making the stats. Try again; if it keeps happening, '
                               'the details are in the server logs.'})
        return

    usage = result.pop('usage', [])
    cost = {'requests': Increment(len(usage)),
            'tokens': Increment(sum(int(u.get('totalTokenCount', 0)) for u in usage)),
            'busyWaits': 0, 'updatedAt': firestore.SERVER_TIMESTAMP}
    draft = result.pop('draft', None)
    if draft is not None:
        db.document(f'crews/{crew_id}/games/{game_id}').update(
            {'status': 'draft', 'aiDraft': draft, 'updatedAt': firestore.SERVER_TIMESTAMP})
        # Keeps the full play-by-play and the close-up answers for grading; the roster is copied into the draft.
        ref.update({**cost, 'state': 'done', 'step': 'done', 'message': None, 'roster': None})
        return
    # Queues the next step (a finished game's list has no draft step: it's done after the plays).
    ref.update({**cost, **result, 'state': 'done' if result['step'] == 'done' else 'queued', 'message': None})


@scheduler_fn.on_schedule(schedule='every 15 minutes', region='us-central1', timeout_sec=120)
def resume_ai_jobs(event: scheduler_fn.ScheduledEvent) -> None:
    """Puts jobs that were waiting on Gemini back in the queue once their time has come."""
    db = firestore.client()
    now = _now()
    for crew in db.collection('crews').list_documents():
        for snap in crew.collection('aiJobs').where(filter=FieldFilter('state', '==', 'waiting')).stream():
            retry_at = snap.get('retryAt')
            if not retry_at or datetime.fromisoformat(retry_at) <= now:
                snap.reference.update({'state': 'queued', 'updatedAt': firestore.SERVER_TIMESTAMP})
