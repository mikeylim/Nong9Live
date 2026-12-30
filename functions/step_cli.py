"""Runs one AI job step from JSON on stdin: the same code a Cloud Function would run, for the worker
(worker/run_ai_jobs.cjs) that runs jobs on the free Firebase plan.

stdin:  {"job": {...}, "game": {...}, "photos": {"<playerId>": [["front", "<base64 jpeg>"], ...]},
         "names": {"<playerId>": "<name>"}}   (names only for a 'listOnly' job)
stdout: {"ok": {...the step's result...}}
        or {"error": "quota" | "busy" | "unreadable" | "job" | "crash", "message": "..."}

Needs GEMINI_API_KEY in the environment. Uses only the standard library. Prints nothing but the result:
the worker's logs can be public.
"""
import base64
import json
import os
import sys
import traceback
from datetime import datetime, timezone

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import jobs  # noqa: E402
from gemini_client import Busy, GeminiClient, OutOfQuota  # noqa: E402
from pipeline import JobError  # noqa: E402


class JsonStorage:
    def __init__(self, game: dict, photos: dict, names: dict):
        self._game, self._photos, self._names = game, photos, names

    def game(self) -> dict:
        return self._game

    def photos(self, game: dict) -> dict[str, list[tuple[str, bytes]]]:
        return {pid: [(view, base64.b64decode(data)) for view, data in shots] for pid, shots in self._photos.items()}

    def names(self) -> dict[str, str]:
        return self._names


def run(data: dict, model) -> dict:
    try:
        storage = JsonStorage(data['game'], data.get('photos') or {}, data.get('names') or {})
        out = jobs.run_step(data['job'], storage, model, datetime.now(timezone.utc).isoformat())
        return {'ok': out}
    except OutOfQuota as e:
        return {'error': 'quota', 'message': str(e)[:300]}
    except Busy as e:
        return {'error': 'busy', 'message': str(e)[:300]}
    except jobs.Unreadable as e:
        return {'error': 'unreadable', 'message': str(e)[:500]}
    except JobError as e:
        return {'error': 'job', 'message': str(e)}
    except Exception:  # noqa: BLE001 - reported to the worker, which stores it with the job
        return {'error': 'crash', 'message': traceback.format_exc()[-1500:]}


def main():
    data = json.load(sys.stdin)
    key = os.environ.get('GEMINI_API_KEY', '').strip()
    if not key:
        print(json.dumps({'error': 'job', 'message': 'The AI worker has no Gemini key set up.'}))
        return
    # No 9-minute limit outside Cloud Functions: one retry, after long enough for Gemini to free up.
    print(json.dumps(run(data, GeminiClient(key, budget=3000, reserve=600, waits=(600,)))))


if __name__ == '__main__':
    main()
