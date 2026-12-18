# duplex

`live.py` opens a live session with Google's `gemini-live-duplex-1` model. It streams your microphone and one screenshot per second to the model, and prints both sides of the conversation with millisecond timestamps. The model always replies with audio too, but we don't play it: the text is all we need, and silence means the mic never hears the model's own voice.

## Run

Put your key in `.env` at the repo root (git ignores it):

```sh
swift build --package-path overlay   # the dot and the hands, see overlay/README.md
cp .env.example .env   # then paste your key into .env
uv run duplex/live.py
```

The model can point the dot at things (`point_at`) and use Claude's 17 computer use actions (click, type, key, scroll, drag and so on), which the overlay carries out on your real Mac. Actions run straight away, without asking; press Ctrl+C in the terminal to hang up and stop them. Every call and reply is logged with a timestamp.

The model has no `screenshot` or `zoom` function: it sees the screen through the 1 frame per second stream, and offering those made it act like a screenshot-loop agent instead. The overlay still supports both.

Press Ctrl+C to hang up. To test the microphone and screen capture without connecting, run `uv run duplex/live.py --check-devices`.

## macOS permissions

The first run makes macOS ask for two permissions for your terminal app. Grant both in System Settings > Privacy & Security:

- **Microphone**, so it can hear you.
- **Screen Recording**, so it can see the screen. Without it you only get the desktop wallpaper.
- **Accessibility**, so the overlay can find buttons, click and type.

## Limits and cost

- The docs list the free tier at 5 sessions per day, so do not start sessions casually. Google's example repo says Live Interactions need a paid-tier key; if the free key is refused, that is why.
- Duplex is billed by the minute while connected (from about $0.105 per minute for audio plus video). Hang up with Ctrl+C when you are done.
