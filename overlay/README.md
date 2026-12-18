# overlay

A floating dot above every window, with an optional text bubble, and the hands of the agent: it finds on-screen elements through the Accessibility API and performs Claude's 17 computer use actions with synthetic mouse and keyboard events. Clicks pass straight through the dot itself.

```bash
cd overlay && swift run
```

macOS asks for **Accessibility** permission for your terminal (to read buttons and to click and type) and **Screen Recording** (for `screenshot` and `zoom`).

Type commands, one per line. All positions are screen points from the top-left of the primary screen.

| Command | Reply on stdout |
|---|---|
| `point 400 300` | none |
| `say Hello` / `hide` | none |
| `point_at Send` | `pointed <role> "<label>" at <x> <y>`, or `not_found ...` listing visible labels |
| `<action> <json input>`, e.g. `left_click {"coordinate": [400, 300]}` | `ok ...` or `error ...` |

Actions use Claude's computer use names and inputs: `screenshot`, `zoom`, `left_click`, `right_click`, `middle_click`, `double_click`, `triple_click`, `left_click_drag`, `mouse_move`, `left_mouse_down`, `left_mouse_up`, `cursor_position`, `scroll`, `type`, `key`, `hold_key`, `wait`. Shortcuts use `cmd` for Command, e.g. `key {"text": "cmd+s"}`.

Every `point_at` and action gets exactly one reply line, in order. Any program can drive it through standard input; it quits when that input closes.
