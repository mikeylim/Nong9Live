"""Tiny Gemini REST helper (no SDK): reads GEMINI_API_KEY from .env."""
import base64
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


def image_parts(images: list[dict] | None) -> list[dict]:
    """[{'label': 'Reference photo of BLACK-1 (back)', 'path': 'x.jpg'}] -> request parts."""
    parts = []
    for im in images or []:
        data = pathlib.Path(im['path']).read_bytes()
        parts.append({'text': im['label']})
        parts.append({'inline_data': {'mime_type': 'image/jpeg', 'data': base64.b64encode(data).decode()}})
    return parts


def generate(parts: list, model: str, json_out: bool = True, high_res: bool = False) -> tuple[str, dict]:
    """Returns (text, usageMetadata)."""
    body = {
        'contents': [{'parts': parts}],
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
    for attempt in range(6):
        try:
            with urllib.request.urlopen(req, timeout=900) as r:
                res = json.load(r)
            break
        except urllib.error.HTTPError as e:
            if e.code in (429, 500, 503) and attempt < 5:
                time.sleep(10 * 2**attempt)  # busy or rate-limited: back off and retry
                continue
            raise SystemExit(f'Gemini error {e.code}: {e.read().decode()[:600]}')
        except (TimeoutError, urllib.error.URLError) as e:
            if attempt < 5:  # a hung or dropped connection: try again
                time.sleep(10 * 2**attempt)
                continue
            raise SystemExit(f'Gemini did not answer: {e}')
    parts_out = res['candidates'][0]['content']['parts']
    text = ''.join(p.get('text', '') for p in parts_out if not p.get('thought'))
    usage = res.get('usageMetadata', {})
    usage['seconds'] = round(time.time() - t, 1)
    return text, usage


def ask_about_video(
    url: str,
    prompt: str,
    model: str,
    fps: float | None = None,
    json_out: bool = True,
    high_res: bool = False,
    clip: tuple[int, int] | None = None,
    images: list[dict] | None = None,
) -> tuple[str, dict]:
    """Returns (text, usageMetadata). [clip] = (start, end) seconds; [images] = reference photos."""
    video = {'file_data': {'file_uri': youtube_url(url)}}
    meta = {}
    if fps:
        meta['fps'] = fps
    if clip:
        meta['start_offset'] = f'{clip[0]}s'
        meta['end_offset'] = f'{clip[1]}s'
    if meta:
        video['video_metadata'] = meta
    return generate([*image_parts(images), video, {'text': prompt}], model, json_out, high_res)
