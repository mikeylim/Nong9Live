"""The worker's step runner: results and every kind of failure come back as JSON."""
import base64
import json
import os
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

import step_cli  # noqa: E402
from gemini_client import Busy, OutOfQuota  # noqa: E402
from test_jobs import PLAYS, VIDEO_ROSTER, Model, game  # noqa: E402

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def test_a_step_and_its_failures():
    out = step_cli.run({'job': {'videoId': 'v1', 'step': 'roster'}, 'game': game(), 'photos': {}}, Model(VIDEO_ROSTER))
    assert out['ok']['step'] == 'plays' and out['ok']['roster']['teams'][0]['shirt'] == 'black'

    job = {'videoId': 'v1', 'step': 'plays', 'roster': out['ok']['roster']}
    assert step_cli.run({'job': job, 'game': game()}, Model(OutOfQuota('PerDay')))['error'] == 'quota'
    assert step_cli.run({'job': job, 'game': game()}, Model(Busy('503')))['error'] == 'busy'
    assert step_cli.run({'job': job, 'game': game(videos=[])}, Model(PLAYS)) == {
        'error': 'job', 'message': "This game has no video yet. Add its YouTube link on the game's page first."}
    for text in ('', 'Sorry, I cannot watch this video.', '{"events": ['):
        class Odd:
            def ask(self, parts):
                return text, {}

        out = step_cli.run({'job': job, 'game': game()}, Odd())
        assert out['error'] == 'unreadable' and repr(text) in out['message'], 'asked again, not given up on'
    crash = step_cli.run({'job': job, 'game': game()}, Model({'events': 'not a list'}))
    assert crash['error'] in ('crash', 'job')


def test_photos_arrive_as_base64():
    photos = {p: [['front', base64.b64encode(b'jpeg').decode()]] for p in ['pA1', 'pA2', 'pB1', 'pB2']}
    model = Model({'players': [{'id': 'BLACK-1'}]})
    out = step_cli.run({'job': {'videoId': 'v1', 'step': 'roster'}, 'game': game(), 'photos': photos}, model)
    assert out['ok']['roster']['photos'] is True
    assert any(p.get('inline_data', {}).get('data') == base64.b64encode(b'jpeg').decode() for p in model.asked[0])


def test_without_a_key_it_says_so_and_calls_nothing():
    r = subprocess.run([sys.executable, os.path.join(HERE, 'step_cli.py')], input=json.dumps({'job': {}, 'game': {}}),
                       capture_output=True, text=True, env={'PATH': os.environ['PATH']})
    assert json.loads(r.stdout) == {'error': 'job', 'message': 'The AI worker has no Gemini key set up.'}
