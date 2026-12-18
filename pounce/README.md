# Pounce

The Mac app. It talks to Google's `gemini-live-1` directly, with no Python: it streams your microphone and one frame of the screen per second, has Kibby, a cat on a cloud bed at the top of the screen, say the model's words in a cloud bubble with its mouth moving as the words arrive, and moves a paw to carry out the model's function calls on your Mac without asking. After 5 quiet seconds Kibby lies down.

## Install

Download the latest `Pounce.dmg` from [Releases](https://github.com/noo-bass/pounce/releases), open it and drag Pounce to Applications. It's signed with a Developer ID and notarized by Apple, so it opens without a warning.

Every launch shows Kibby's launch screen:

- **Three permissions**, each with an Allow button that turns into a tick: **Microphone** to hear you, **Screen Recording** to see the screen (Kibby, the bubble and the paw are left out of what the model sees), and **Accessibility** to press, click and type. Screen Recording only takes effect after a restart, so the screen has a Restart button for it. macOS ties these permissions to the app's exact signature, so a switch left on for an older or differently signed copy doesn't count: Allow clears it and asks again.
- **Your Gemini API key**, saved in your login Keychain, never in a file. Each copy of the app keeps its own, and reading it never shows a password prompt.
- **Launch Kibby**, which unlocks once everything is ticked. No Gemini session is used before you press it.

**More than one screen:** Kibby sits on your main screen and watches the one you're working on, the screen holding your focused window, switching as you move. Her paw reaches every screen.

**To say goodbye**, hover over Kibby and click the × at the top-right of the bed: Kibby waves you off and Pounce hangs up and quits. The paw in the menu bar has Stop and Quit too.

The transcript is written to `~/Library/Logs/Pounce/transcript.log`.

## Develop

Builds from this checkout are called **Pounce Dev** (`com.noo-bass.pounce.dev`), with their own permissions and saved key, so they never take the released app's.

```bash
pounce/run.sh       # debug build in pounce/.build, transcript in this terminal
pounce/install.sh   # optimised Pounce Dev in your Applications folder
```

`pounce/run.sh --check-devices` captures one second of screen and microphone without connecting. A key in `.env` or `GEMINI_API_KEY` is saved to Pounce Dev's Keychain entry the first time.

To release: `pounce/release.sh 0.2` builds the optimised app, signs it with your Developer ID, wraps it in a disk image, and has Apple notarize it. It needs a Developer ID Application certificate and notarization login saved with `xcrun notarytool store-credentials pounce`.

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
