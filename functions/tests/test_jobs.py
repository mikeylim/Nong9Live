"""The AI job end to end with a fake Gemini and fake storage (no network, no Firebase)."""
import json
import os
import sys

import pytest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

import jobs  # noqa: E402
from pipeline import (JobError, apply_recheck, called_score, parse_json, score_gaps, shirt_name, team_key,  # noqa: E402
                      youtube_id)

BLACK, WHITE = 0xFF2B2B2B, 0xFFF1F1F1


def game(**kw):
    g = {
        'gameDayId': 'day1',
        'status': 'draft',
        'events': [],
        'rules': {'scoring': 'standard', 'targetScore': 11},
        'teams': [{'name': 'Team A', 'colorValue': BLACK, 'playerIds': ['pA1', 'pA2']},
                  {'name': 'Team B', 'colorValue': WHITE, 'playerIds': ['pB1', 'pB2']}],
        'videos': [{'id': 'v1', 'url': 'https://youtu.be/GMlXdpZMYOk?si=x'}],
    }
    g.update(kw)
    return g


class Storage:
    def __init__(self, g, photos=None):
        self.g, self.p = g, photos or {}

    def game(self):
        return self.g

    def photos(self, g):
        return self.p


class Model:
    """Answers each request from a script and remembers what it was asked."""

    def __init__(self, *answers):
        self.answers, self.asked = list(answers), []

    def ask(self, parts):
        self.asked.append(parts)
        a = self.answers.pop(0)
        if isinstance(a, Exception):
            raise a
        return json.dumps(a), {'totalTokenCount': 1000}


def text_of(parts):
    return ' '.join(p.get('text', '') for p in parts)


VIDEO_ROSTER = {'players': [
    {'id': 'BLACK-1', 'height': 'tall', 'clothing': 'leggings', 'clear_view': '00:21'},
    {'id': 'BLACK-2', 'height': 'short', 'clothing': 'red shorts', 'clear_view': '00:30'},
    {'id': 'WHITE-1', 'height': 'average', 'clothing': 'raptors tee', 'clear_view': '01:02'},
    {'id': 'WHITE-2', 'height': 'tall', 'clothing': 'navy sleeves', 'moments': [
        {'t': '00:12', 'box_2d': [300, 100, 700, 200], 'where': 'far left'},
        {'t': '03:20', 'box_2d': [300, 200, 700, 100]},  # right of its own left edge
        {'t': 'late', 'box_2d': [1, 2, 3, 4]}, {'t': '04:00'}, 'huh',
        {'t': '05:10', 'box_2d': [250, 900, 1010, 1000]}]},
    # Came on for someone: one more code than the line-up has players.
    {'id': 'WHITE-3', 'height': 'tall', 'clothing': 'black headband', 'moments': []},
]}
PLAYS = {'events': [
    {'t': '00:40', 'team': 'black', 'player': 'BLACK-1', 'type': 'insideMade', 'confidence': 'high', 'what': 'layup'},
    {'t': '00:41', 'team': 'black', 'player': 'BLACK-2', 'type': 'assist', 'confidence': 'high'},
    {'t': '01:42', 'team': 'white', 'player': 'WHITE-2', 'type': 'insideMade', 'confidence': 'high', 'what': 'layup'},
    {'t': '02:30', 'team': 'white', 'player': 'WHITE-1', 'type': 'outsideMade', 'confidence': 'medium', 'what': 'three'},
], 'score_calls_heard': [{'t': '00:45', 'call': '2-0'}, {'t': '05:00', 'call': 'five-five'}]}
RECHECK = {'clips': [
    {'clip': 1, 'went_in': True, 'shooter': 'BLACK-1', 'shooter_confidence': 'high', 'passer': 'BLACK-2', 'points': 2},
    {'clip': 2, 'went_in': False, 'rim_evidence': 'rolled off the rim, BLACK-2 rebounds', 'shooter': 'WHITE-2'},
    {'clip': 3, 'went_in': True, 'shooter': 'WHITE-2', 'shooter_confidence': 'high', 'passer': None, 'points': 3},
]}


def run_all(storage, model):
    job, steps = {'videoId': 'v1', 'step': 'roster'}, []
    while True:
        out = jobs.run_step(job, storage, model, '2026-12-17T20:00:00+00:00')
        steps.append(out['step'])
        if 'draft' in out:
            return out['draft'], steps
        job.update({k: v for k, v in out.items() if k != 'usage'})


def test_a_whole_job_without_photos():
    model = Model(VIDEO_ROSTER, PLAYS, RECHECK)
    draft, steps = run_all(Storage(game()), model)
    assert steps == ['plays', 'recheck', 'draft', 'done']
    assert len(model.asked) == 3, 'players, play-by-play, and ONE request for all close-ups'

    # The miss the play-by-play called a make is gone; the three's shooter is corrected.
    plays = draft['plays']
    assert [(p['videoSec'], p['team'], p['type'], p['code']) for p in plays] == [
        (40, 0, 'insideMade', 'BLACK-1'), (150, 1, 'outsideMade', 'WHITE-2')]
    assert plays[0]['assistCode'] == 'BLACK-2'
    # Both looks named BLACK-1 for the first basket; they disagreed on the three, so it's flagged to check.
    assert [p['confidence'] for p in plays] == ['high', 'low']
    assert 'a different scorer' in plays[1]['note']
    assert plays[0]['playerId'] is None, 'without photos a person matches codes to names in the app'
    assert all(p['state'] == 'pending' for p in plays)

    # "five-five" is 5 points more than the 2-3 logged: a basket missing from the video.
    assert [(g['fromSec'], g['toSec'], g['points']) for g in draft['gaps']] == [(45, 300, 5)]
    assert {(r['code'], r['team']) for r in draft['roster']} == {('BLACK-1', 0), ('BLACK-2', 0), ('WHITE-1', 1),
                                                                 ('WHITE-2', 1), ('WHITE-3', 1)}
    people = {r['code']: r for r in draft['roster']}
    assert people['WHITE-1']['clearSec'] == 62 and 'moments' not in people['WHITE-1']
    assert people['WHITE-2']['moments'] == [{'sec': 12, 'box': [0.1, 0.3, 0.2, 0.7], 'where': 'far left'},
                                            {'sec': 310, 'box': [0.9, 0.25, 1, 1]}], 'the unusable ones are left out'
    assert people['WHITE-2']['clearSec'] == 12
    assert people['WHITE-3']['clearSec'] is None

    # Gemini sees codes and rules, never the app's player ids.
    prompts = ' '.join(text_of(p) for p in model.asked)
    assert 'pA1' not in prompts and 'Team A' not in prompts
    assert 'DOWN THROUGH the hoop' in prompts
    assert 'e.g. BLACK-3' in prompts, 'a sub gets the next free code'


def test_with_photos_everyone_is_known_from_the_start():
    photos = {p: [('front', b'jpeg')] for p in ['pA1', 'pA2', 'pB1', 'pB2']}
    described = {'players': [{'id': c, 'clothing': 'x'} for c in ['BLACK-1', 'BLACK-2', 'WHITE-1', 'WHITE-2']]}
    model = Model(described, {'events': PLAYS['events'][:2], 'score_calls_heard': []},
                  {'clips': [{'clip': 1, 'went_in': True, 'shooter': 'BLACK-2', 'passer': 'BLACK-1', 'points': 2}]})
    draft, _ = run_all(Storage(game(), photos), model)
    p = draft['plays'][0]
    assert (p['playerId'], p['assistId']) == ('pA2', 'pA1')
    labels = text_of(model.asked[0])
    assert 'Reference photo of BLACK-1 (front)' in labels and 'pA1' not in labels


def test_pictures_from_the_game_video_beat_other_photos():
    photos = {'pA1': [('back', b'old'), ('front', b'old'), ('video', b'new')], 'pA2': [('front', b'x'), ('back', b'y')]}
    best = jobs._best_photos(photos)
    assert best['pA1'] == [('video', b'new')]
    assert best['pA2'] == photos['pA2'], 'without one, the check-in photos are used as before'


def test_one_clip_at_a_time_when_gemini_refuses_a_batch():
    one = {'clips': [{'clip': 1, 'went_in': True, 'shooter': 'BLACK-1', 'points': 2}]}
    model = Model(VIDEO_ROSTER, {'events': PLAYS['events'][:1], 'score_calls_heard': []},
                  jobs.BadRequest('one video per request'), one)
    draft, _ = run_all(Storage(game()), model)
    assert len(draft['plays']) == 1 and draft['plays'][0]['code'] == 'BLACK-1'


def test_problems_the_scorekeeper_can_fix():
    with pytest.raises(JobError, match='same shirt colour'):
        jobs.run_step({'videoId': 'v1'}, Storage(game(teams=[
            {'colorValue': BLACK, 'playerIds': ['a']}, {'colorValue': BLACK, 'playerIds': ['b']}])), Model(), 'now')
    with pytest.raises(JobError, match='no video'):
        jobs.run_step({}, Storage(game(videos=[])), Model(), 'now')
    with pytest.raises(JobError, match='already has plays'):
        jobs.run_step({'videoId': 'v1'}, Storage(game(status='finished', events=[{'id': 'e'}])), Model(), 'now')


def test_small_pieces():
    assert youtube_id('https://youtu.be/GMlXdpZMYOk?si=abc') == 'GMlXdpZMYOk'
    assert youtube_id('https://www.youtube.com/watch?v=IzQ7lXN0Wjc&t=3') == 'IzQ7lXN0Wjc'
    assert [shirt_name(BLACK), shirt_name(WHITE), shirt_name(0xFF000000)] == ['black', 'white', 'black']
    assert [team_key('dark (black, navy)'), team_key('white / light grey'), team_key('Black')] == ['black', 'white',
                                                                                                    'black']
    assert called_score('Eight-two, eight-two') == [8, 2] and called_score('Game!') is None
    ev = [{'t': '00:10', 'team': 'w', 'type': 'outsideMade', 'player': 'W-1'},
          {'t': '00:11', 'team': 'w', 'type': 'assist', 'player': 'W-2'}]
    assert [e['type'] for e in apply_recheck(ev, {0: {'went_in': False}}, 2, 3)] == ['outsideMiss']
    assert score_gaps(ev, [{'t': '00:20', 'call': '3-0'}], 2, 3) == []


def test_off_camera_baskets_get_no_close_up():
    plays = {'events': [*PLAYS['events'],
                        {'t': '03:10', 'team': 'black', 'player': 'unknown', 'type': 'insideMade', 'off_camera': True},
                        {'t': '03:50', 'team': 'white', 'player': 'WHITE-1', 'type': 'insideMade', 'off_camera': 'false'}],
             'score_calls_heard': []}
    recheck = {'clips': [*RECHECK['clips'], {'clip': 4, 'went_in': True, 'shooter': 'WHITE-1', 'points': 2}]}
    model = Model(VIDEO_ROSTER, plays, recheck)
    draft, _ = run_all(Storage(game()), model)
    asked = text_of(model.asked[2])
    assert 'Clip 4:' in asked and 'Clip 5:' not in asked
    assert sum(1 for p in model.asked[2] if 'file_data' in p) == 4
    off = next(p for p in draft['plays'] if p['videoSec'] == 190.0)  # still in the draft, for a person to name
    assert off['offCamera'] is True and off['type'] == 'insideMade' and off['code'] is None


def test_answers_with_something_after_the_json():
    one = {'players': [{'id': 'BLACK-1'}], 'camera': 'fixed'}
    text = json.dumps(one)
    for extra in ('', '\n}', '\n]', '\n```', '\nThat is everyone.', '\n{"players": [', '\n' + text):
        assert parse_json(text + extra) == one
    assert parse_json(f'```json\n{text}\n```') == one
    more = json.dumps({'players': [{'id': 'BLACK-1', 'head': 'cap'}, {'id': 'WHITE-1'}], 'game_start': '00:05'})
    assert parse_json(f'{text}\n{more}') == {
        'players': [{'id': 'BLACK-1'}, {'id': 'WHITE-1'}], 'camera': 'fixed', 'game_start': '00:05'}
    with pytest.raises(json.JSONDecodeError):
        parse_json('{"players": [')  # cut off: nothing to use
