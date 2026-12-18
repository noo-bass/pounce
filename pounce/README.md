# Pounce

The Mac app. It talks to Google's `gemini-live-duplex-1` directly, with no Python: it streams your microphone and one frame of the screen per second, prints both sides of the conversation in the terminal, has a cat on a cloud bed at the top of the screen say the model's words in a cloud bubble, with its mouth moving as the words arrive, and moves a paw to carry out the model's function calls on your Mac without asking. After 5 quiet seconds the cat lies down.

## Run

Put your key in `.env` at the repo root (`cp .env.example .env`, then paste the key), then:

```bash
pounce/run.sh
```

That builds `Pounce.app`, signs it with your Apple Development certificate and opens it, with the transcript in your terminal. Hang up from the paw in the menu bar, or press Ctrl+C in the terminal. `pounce/run.sh --check-devices` captures one second of screen and microphone without connecting.

On first launch a setup window asks for three permissions for **Pounce** itself (not your terminal), ticks each one off as you allow it, and starts once all three are on. Screen Recording takes effect only after a restart, so the window has a Restart button:

- **Microphone**, to hear you.
- **Screen Recording**, to see the screen. The cat, bubble and paw are left out of what the model sees.
- **Accessibility**, to read, press and fill in controls, and to click and type.

Because the app is signed, macOS keeps these permissions across rebuilds.

## What the model can do

Every reply starts with `ok` or `error` and ends with the app and window now in front, so the model knows what happened without waiting for the next frame.

Direct actions, tried first:

| Function | What it does |
|---|---|
| `switch_to_app` | Opens an app or brings it to the front, then checks that it really is in front |
| `open` | Opens a web address or a file path |
| `menu` | Chooses a menu bar command by its titles, like `File > Export > PDF` |
| `press` | Presses a button, tab, checkbox or link by its visible text. If the app hides its controls from Accessibility (Blender, games, canvases), it reads the text off the screen and clicks it. `near` picks between repeats |
| `set_value` | Replaces the text in a field, then reads it back |
| `run_applescript` | Runs AppleScript and returns its result |
| `point_at` | Moves the paw to an element by its visible text, with the same screen-reading fallback |

Mouse and keyboard, for apps that draw their own controls (Blender, games, canvases): Claude's computer use actions `left_click`, `right_click`, `middle_click`, `double_click`, `triple_click`, `left_click_drag`, `mouse_move`, `left_mouse_down`, `left_mouse_up`, `cursor_position`, `scroll`, `type`, `key`, `hold_key` and `wait`. `hold_key` and `wait` stop at 10 seconds, and quitting the app lets go of any held key or mouse button.

**The cat is the agent's pointer; yours stays yours.** Clicks go straight to the window under the target, stamped with that window and the position inside it, so your pointer never moves (an undocumented macOS function, the recipe Warp's computer-use code uses). The clicked app comes to the front, as with a real click. Menus, the Dock, the menu bar and Blender get a real click instead: your pointer is borrowed for about a tenth of a second and put back, after waiting for you to stop moving the mouse. Drags and scrolls at a spot always borrow it. The model can ask for a real click with `real_pointer: true` when a background click does nothing.

**Stop:** press Escape twice anywhere, or choose Stop in the paw menu. AppleScript refuses `do shell script`, "saving no" and emptying the Trash.

Reading the screen uses Apple's on-device text recognition (Vision). Its first use in a process takes about 26 seconds to load, then about 0.2 seconds a time, so the app loads it in the background at launch.

## Artwork

The images in `Sources/Pounce/Resources` and `AppIcon.icns` are made from the original artwork by `uv run pounce/scripts/prepare_assets.py <artwork folder>`. It paints out the sitting cat's mouth so the animated mouths can replace it, cuts the 4 by 4 mouth sheet into frames, and prints the positions `PounceView.swift` uses.

## Test mode

`.build/debug/Pounce --stdin` reads one command per line and answers each with one line, without connecting to Gemini. Coordinates here are screen points.

```
point_at Send
press {"label": "Save"}
left_click {"coordinate": [400, 300]}
point 400 300
say Hello
```

## Limits and cost

- The docs list the free tier at 5 sessions per day, so do not start sessions casually. Google's example repo says Live Interactions need a paid-tier key; if the free key is refused, that is why.
- Duplex is billed by the minute while connected (from about $0.105 per minute for audio plus video). Hang up when you are done.
