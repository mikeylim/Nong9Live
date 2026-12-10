"""Step 1 of the AI stats test: who's in the video?

Gemini watches a game video and lists every player it can tell apart, with
a description and timestamps where they're clearly visible, so a human can
put names to them.

  python3 tool/ai/roster.py <youtube link> [model]
"""
import json
import pathlib
import sys

from gemini import ROOT, ask_about_video, youtube_url

PROMPT = """You are watching a recreational pickup basketball game filmed by the players.
There are no jersey numbers: teams are told apart by shirt colour. Your job is to
build a roster so a human can label each player with their name.

Watch the whole video, then return JSON exactly in this shape:
{
  "video": {
    "duration": "mm:ss",
    "camera": "fixed or moving, angle, how much of the court is visible",
    "is_single_game": true,
    "game_start": "mm:ss", "game_end": "mm:ss",
    "scoreboard_visible": false,
    "audio": "what can be heard (score calls, commentary, music, nothing useful)",
    "format": "e.g. 5v5 full court, 4v4 half court"
  },
  "teams": [
    {
      "shirt": "colour",
      "players": [
        {
          "id": "short id like DARK-1",
          "height": "relative to the others on court: tallest / tall / average / short / shortest",
          "build": "slim / average / stocky / big",
          "head": "hair style or colour, headband, cap, bald, etc.",
          "face": "beard, moustache, glasses, or none visible",
          "skin_tone": "light / medium / dark (only to tell people apart)",
          "clothing": "shirt details, shorts colour, sleeves, knee pads, socks",
          "shoes": "colour",
          "style_of_play": "what they mostly do (ball handler, big man near the rim, shooter...)",
          "clear_views": ["mm:ss", "mm:ss", "mm:ss"],
          "confidence": "high / medium / low that this is one distinct person",
          "notes": "anything else useful, e.g. could be confused with X"
        }
      ]
    }
  ],
  "substitutions": "players who enter or leave partway, with times",
  "hard_parts": "what makes tracking players or plays difficult in this video"
}
Be precise and honest; if you are unsure, say so in notes. Do not invent names."""


def main():
    if len(sys.argv) < 2:
        raise SystemExit(__doc__)
    url = sys.argv[1]
    model = sys.argv[2] if len(sys.argv) > 2 else 'gemini-4-hydrogen'
    text, usage = ask_about_video(url, PROMPT, model)
    out = ROOT / 'tool/ai/out'
    out.mkdir(parents=True, exist_ok=True)
    vid = youtube_url(url).split('v=')[1]
    path = out / f'{vid}_roster_{model}.json'
    try:
        data = json.loads(text)
        path.write_text(json.dumps(data, indent=2))
    except json.JSONDecodeError:
        path.write_text(text)
    print(f'saved {path.relative_to(ROOT)}')
    print('usage:', json.dumps(usage))


if __name__ == '__main__':
    main()
