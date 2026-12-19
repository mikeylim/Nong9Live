"""Retries: busy answers use up the free daily allowance, so there must be only as many as asked for."""
import io
import json
import os
import sys
import urllib.error

import pytest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

import gemini_client  # noqa: E402
from gemini_client import Busy, GeminiClient, OutOfQuota  # noqa: E402

ANSWER = {'candidates': [{'content': {'parts': [{'text': '{"ok": 1}'}]}}]}


@pytest.fixture
def gemini(monkeypatch):
    """Answers each request with the next of `replies` (an HTTP error code, or a body)."""
    log = {'requests': 0, 'slept': [], 'replies': []}

    def urlopen(req, timeout):
        reply = log['replies'][log['requests']]
        log['requests'] += 1
        if isinstance(reply, tuple):
            raise urllib.error.HTTPError(req.full_url, reply[0], 'error', None, io.BytesIO(reply[1].encode()))
        return io.BytesIO(json.dumps(reply).encode())

    monkeypatch.setattr(gemini_client.urllib.request, 'urlopen', urlopen)
    monkeypatch.setattr(gemini_client.time, 'sleep', log['slept'].append)
    return log


def test_busy_retries_only_as_often_as_asked(gemini):
    gemini['replies'] = [(503, 'overloaded')] * 5
    with pytest.raises(Busy):
        GeminiClient('key', budget=3000, reserve=600, waits=(600,)).ask([])
    assert gemini['requests'] == 2 and gemini['slept'] == [600]


def test_a_retry_can_succeed(gemini):
    gemini['replies'] = [(503, 'overloaded'), ANSWER]
    text, _ = GeminiClient('key').ask([])
    assert text == '{"ok": 1}' and gemini['slept'] == [15]


def test_no_retry_once_the_daily_allowance_is_gone(gemini):
    gemini['replies'] = [(429, 'GenerateRequestsPerDayPerProjectPerModel')] * 3
    with pytest.raises(OutOfQuota):
        GeminiClient('key').ask([])
    assert gemini['requests'] == 1 and gemini['slept'] == []
