"""Tiny Gemini REST helper (no SDK): reads GEMINI_API_KEY from .env."""
import json
import pathlib
import time
import urllib.error
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parents[2]
API = 'https://generativelanguage.googleapis.com/v1beta/models/{model}:generateContent'


def api_key() -> str:
    for line in (ROOT / '.env').read_text().splitlines():
        if line.startswith('GEMINI_API_KEY='):
            return line.split('=', 1)[1].strip().strip('"').strip("'")
    raise SystemExit('GEMINI_API_KEY missing from .env')


def youtube_url(url: str) -> str:
    """Canonical watch URL (drops tracking parameters like ?si=)."""
    if 'youtu.be/' in url:
        vid = url.split('youtu.be/')[1].split('?')[0]
    elif 'v=' in url:
        vid = url.split('v=')[1].split('&')[0]
    else:
        raise SystemExit(f'Not a YouTube link: {url}')
    return f'https://www.youtube.com/watch?v={vid}'


def ask_about_video(
    url: str, prompt: str, model: str, fps: float | None = None, json_out: bool = True, high_res: bool = False
) -> tuple[str, dict]:
    """Returns (text, usageMetadata)."""
    video = {'file_data': {'file_uri': youtube_url(url)}}
    if fps:
        video['video_metadata'] = {'fps': fps}
    body = {
        'contents': [{'parts': [video, {'text': prompt}]}],
        'generationConfig': {
            'temperature': 0.2,
            **({'responseMimeType': 'application/json'} if json_out else {}),
            **({'mediaResolution': 'MEDIA_RESOLUTION_HIGH'} if high_res else {}),
        },
    }
    req = urllib.request.Request(
        API.format(model=model),
        data=json.dumps(body).encode(),
        headers={'x-goog-api-key': api_key(), 'Content-Type': 'application/json'},
    )
    t = time.time()
    try:
        with urllib.request.urlopen(req, timeout=900) as r:
            res = json.load(r)
    except urllib.error.HTTPError as e:
        raise SystemExit(f'Gemini error {e.code}: {e.read().decode()[:600]}')
    parts = res['candidates'][0]['content']['parts']
    text = ''.join(p.get('text', '') for p in parts if not p.get('thought'))
    usage = res.get('usageMetadata', {})
    usage['seconds'] = round(time.time() - t, 1)
    return text, usage
