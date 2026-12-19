"""Gemini over REST, with the errors the job runner needs to tell apart."""
from __future__ import annotations

import json
import time
import urllib.error
import urllib.request

from jobs import BadRequest
from pipeline import MODEL

API = 'https://generativelanguage.googleapis.com/v1beta/models/{model}:generateContent'


class Busy(Exception):
    """Gemini is overloaded or rate-limited: try again in a few minutes."""


class OutOfQuota(Exception):
    """The free daily allowance is used up: try again after it resets (midnight Pacific)."""


class GeminiClient:
    def __init__(self, api_key: str, model: str = MODEL, timeout: int = 420, budget: int = 540, reserve: int = 240,
                 waits: tuple[int, ...] = (15, 45)):
        self.api_key = api_key
        self.model = model
        self.timeout = timeout  # seconds one request may take
        self.budget = budget  # seconds this function run has in total
        self.reserve = reserve  # seconds kept free for the request after a wait
        # Seconds before each retry. Busy answers count toward the free daily allowance (about 20 requests),
        # so keep these few, and far apart where the run has time.
        self.waits = waits
        self.started = time.time()

    def ask(self, parts: list[dict]) -> tuple[str, dict]:
        body = {
            'contents': [{'parts': parts}],
            'generationConfig': {
                'temperature': 0.2,
                'responseMimeType': 'application/json',
                'mediaResolution': 'MEDIA_RESOLUTION_HIGH',
            },
        }
        req = urllib.request.Request(
            API.format(model=self.model),
            data=json.dumps(body).encode(),
            headers={'x-goog-api-key': self.api_key, 'Content-Type': 'application/json'},
        )
        t = time.time()
        for wait in (*self.waits, None):
            try:
                with urllib.request.urlopen(req, timeout=self.timeout) as r:
                    res = json.load(r)
                break
            except urllib.error.HTTPError as e:
                detail = e.read().decode(errors='replace')
                if e.code == 429 and ('PerDay' in detail or 'per day' in detail.lower()):
                    raise OutOfQuota(detail[:300]) from e
                if e.code == 400:
                    raise BadRequest(detail[:300]) from e
                if e.code in (429, 500, 503) and self._can_wait(wait):
                    time.sleep(wait)
                    continue
                if e.code in (429, 500, 503):
                    raise Busy(f'{e.code}: {detail[:200]}') from e
                raise
            except (TimeoutError, urllib.error.URLError) as e:
                if self._can_wait(wait):
                    time.sleep(wait)
                    continue
                raise Busy(f'no answer: {e}') from e
        cands = res.get('candidates') or []
        if not cands or not cands[0].get('content'):
            raise Busy(f"empty answer ({res.get('promptFeedback') or cands[:1]})")
        text = ''.join(p.get('text', '') for p in cands[0]['content'].get('parts', []) if not p.get('thought'))
        usage = res.get('usageMetadata', {})
        usage['seconds'] = round(time.time() - t, 1)
        return text, usage

    def _can_wait(self, seconds: float | None) -> bool:
        """There is a retry left, and waiting for it still leaves time for the request before the run's time is up."""
        return seconds is not None and time.time() - self.started + seconds < self.budget - self.reserve
