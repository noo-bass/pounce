# duplex

`live.py` opens a live session with Google's `gemini-live-duplex-1` model. It streams your microphone and one screenshot per second to the model, plays its spoken replies, and prints both sides of the conversation with millisecond timestamps.

## Run

Put your key in `.env` at the repo root (git ignores it):

```sh
cp .env.example .env   # then paste your key into .env
uv run duplex/live.py
```

Press Ctrl+C to hang up. To test the microphone and screen capture without connecting, run `uv run duplex/live.py --check-devices`.

## macOS permissions

The first run makes macOS ask for two permissions for your terminal app. Grant both in System Settings > Privacy & Security:

- **Microphone**, so it can hear you.
- **Screen Recording**, so it can see the screen. Without it you only get the desktop wallpaper.

## Limits and cost

- The docs list the free tier at 5 sessions per day, so do not start sessions casually. Google's example repo says Live Interactions need a paid-tier key; if the free key is refused, that is why.
- Duplex is billed by the minute while connected (from about $0.105 per minute for audio plus video). Hang up with Ctrl+C when you are done.
- Wear headphones. There is no echo cancellation yet, so through speakers the model hears its own voice and may answer itself.
