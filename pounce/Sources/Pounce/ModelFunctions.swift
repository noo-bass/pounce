import AppKit

/// What the model is told, the functions it may call, and how each call is carried out.
enum ModelFunctions {
    static let systemInstruction = """
    You are a cute cat called Kibby helping your owner navigate their computer and take actions. *meow*
    
    You are watching a live video of your owner's Mac screen, one frame per second, and hearing them speak. \
    There are no screenshots and nothing to request or wait for: the newest frame is always what is on screen now, \
    and anything you do shows up in the video within about a second. Keep replies short.

    When you mention something on screen, or the user asks where something is, call point_at with its visible text.

    Never close, quit or delete anything that may hold unsaved work unless the user names that exact thing.

    If the user has more than one screen, the video only shows the screen with their focused window. When they ask about \
    another screen, tell them to click into a window on that screen so you can see it.

    The video shows small pink numbered tags on everything you can click in the focused window. To click one, \
    call click_element with its number: this is the most reliable way to click, so use it rather than guessing a position.

    To act, prefer the direct functions, because they are faster and say whether they worked: \
    switch_to_app to open an app or bring it to the front, open for web addresses and files, \
    menu for menu bar commands, press for buttons, tabs, checkboxes and links by their visible text, \
    set_value to fill in a text field, and run_applescript for apps that support AppleScript. \
    press works on any visible text in any app, so use it for menus and buttons everywhere, Blender included. \
    Use mouse coordinates only for things with no text, like icons or a spot on a canvas. \
    Positions are on a 0 to 1000 grid over the whole screen: [0, 0] is the top-left corner, [1000, 1000] the bottom-right. Shortcuts on this Mac use cmd, like cmd+c.

    Every function result starts with ok or error, and ends with the app and window that are now in front. \
    Trust it: after ok, carry on with the next step. After error, try another way, for example click when press fails. \
    Never say something happened before its result says ok. *prrr*
    """

    private static let point: [String: Any] = ["type": "array", "items": ["type": "number"], "description": "[x, y] on the 0 to 1000 screen grid; [0, 0] is the top-left."]
    private static let modifiers: [String: Any] = [
        "type": "string",
        "description": "Optional modifier keys to hold: shift, ctrl, alt, cmd, or a +-joined combo like cmd+shift.",
    ]
    private static let string: [String: Any] = ["type": "string"]
    private static let near: [String: Any] = [
        "type": "array", "items": ["type": "number"],
        "description": "Optional rough [x, y] on the 0 to 1000 screen grid, to choose between several matches.",
    ]

    /// (name, description, properties, required). Mouse and keyboard names and inputs match Claude's computer use toolset.
    private static let table: [(String, String, [String: Any], [String])] = {
        let clickNote = "Defaults to the current mouse position when coordinate is left out."
        let click: [String: Any] = [
            "coordinate": point, "text": modifiers,
            "real_pointer": ["type": "boolean", "description": "Click with the user's real mouse pointer. Only use it when a click did nothing: a few apps ignore clicks sent without it."],
        ]
        return [
            ("point_at", "Point the on-screen dot at a visible element (button, menu, field, link) by its text exactly as shown.",
             ["label": ["type": "string", "description": "The element's visible text."], "near": near], ["label"]),
            ("click_element", "Click the thing with this numbered tag in the video. Works for buttons, links, pictures, fields and icons, named or not.",
             ["number": ["type": "integer", "description": "The number on the pink tag."]], ["number"]),
            ("switch_to_app", "Open an app, or bring it to the front if it is already open. Checks that it really is in front.",
             ["name": ["type": "string", "description": "The app's name, like Safari or Blender."]], ["name"]),
            ("open", "Open a web address in the default browser, or a file or folder by its path.",
             ["target": ["type": "string", "description": "A web address like https://example.com, or a path like ~/Desktop/notes.txt."]], ["target"]),
            ("menu", "Choose a menu bar command in the front app.",
             ["path": ["type": "string", "description": "Menu titles joined by >, like \"File > Export > PDF\"."]], ["path"]),
            ("press", "Press a button, tab, checkbox, link, menu or other control by its visible text. Works in any app, "
                + "including ones that draw their own controls like Blender: if the app hides its controls, the text is found on screen and clicked.",
             ["label": ["type": "string", "description": "The control's visible text."], "near": near], ["label"]),
            ("set_value", "Replace the text in a text field of the front app, then read it back to check.",
             ["text": string, "label": ["type": "string", "description": "The field's visible text or placeholder. Leave out to use the field that has keyboard focus."]],
             ["text"]),
            ("run_applescript", "Run an AppleScript and get its result. Good for apps that support scripting: Finder, Safari, Mail, Music, Notes, System Events.",
             ["script": string], ["script"]),
            ("left_click", "Left click. " + clickNote, click, []),
            ("right_click", "Right click. " + clickNote, click, []),
            ("middle_click", "Middle click. " + clickNote, click, []),
            ("double_click", "Double click. " + clickNote, click, []),
            ("triple_click", "Triple click, for example to select a line. " + clickNote, click, []),
            ("left_click_drag", "Press the left button at start_coordinate, drag to coordinate, and release.",
             ["start_coordinate": point, "coordinate": point, "text": modifiers], ["start_coordinate", "coordinate"]),
            ("mouse_move", "Move the mouse.", ["coordinate": point], ["coordinate"]),
            ("left_mouse_down", "Press and hold the left mouse button.", [:], []),
            ("left_mouse_up", "Release the left mouse button.", [:], []),
            ("cursor_position", "Report where the mouse is.", [:], []),
            ("scroll", "Scroll with the mouse wheel.",
             ["scroll_direction": ["type": "string", "enum": ["up", "down", "left", "right"]],
              "scroll_amount": ["type": "integer", "description": "Number of wheel clicks."],
              "coordinate": point, "text": modifiers],
             ["scroll_direction", "scroll_amount"]),
            ("type", "Type text where the keyboard focus is.", ["text": string], ["text"]),
            ("key", "Press a key or combo.",
             ["text": ["type": "string", "description": "A key or +-joined combo, like \"Return\", \"cmd+s\" or \"alt+Tab\"."],
              "repeat": ["type": "integer", "description": "How many times to press it, 1 to 100. Default 1."]],
             ["text"]),
            ("hold_key", "Hold a key or combo down for a while.",
             ["text": string, "duration": ["type": "number", "description": "Seconds, up to 10."]], ["text", "duration"]),
            ("wait", "Pause before the next action, up to 10 seconds.",
             ["duration": ["type": "number", "description": "Seconds, up to 10."]], ["duration"]),
        ]
    }()

    static let declarations: [[String: Any]] = table.map { name, description, properties, required in
        ["type": "function", "name": name, "description": description,
         "parameters": ["type": "object", "properties": properties, "required": required]]
    }

    private static let names = Set(table.map(\.0))

    /// The model's positions are on a 0...1000 grid in each direction, Google's usual convention; the screen is in points.
    static let gridSize = 1000.0

    /// Runs one call and returns its reply line. Set `positionsOnGrid` for the model's calls;
    /// leave it off when positions are already screen points (test mode).
    /// `ticket` comes from `StopRequest.ticket()` when the call arrived: a call the user stopped before it ran is skipped.
    static func run(_ name: String, arguments: [String: Any], positionsOnGrid: Bool, ticket: Int, showTarget: (CGPoint) -> Void) -> String {
        guard StopRequest.begin(ticket: ticket) else { return "error stopped by the user before it ran" }
        guard names.contains(name) || ComputerActions.names.contains(name) else { return "error unknown function \(name)" }
        var arguments = arguments
        if positionsOnGrid {
            let screen = ActiveDisplay.watched.bounds // the screen in the frame the model saw last
            for field in ["coordinate", "start_coordinate", "near"] {
                guard let values = arguments[field] as? [NSNumber], values.count == 2 else { continue }
                arguments[field] = [screen.minX + values[0].doubleValue * screen.width / gridSize,
                                    screen.minY + values[1].doubleValue * screen.height / gridSize]
            }
        }
        let result: String
        if name == "point_at" {
            let near = (arguments["near"] as? [NSNumber]).flatMap { $0.count == 2 ? CGPoint(x: $0[0].doubleValue, y: $0[1].doubleValue) : nil }
            result = pointAt(label: arguments["label"] as? String ?? "", near: near, showTarget: showTarget)
        } else if name == "click_element" {
            result = AppActions.clickElement((arguments["number"] as? NSNumber)?.intValue ?? 0, showTarget: showTarget)
        } else if AppActions.names.contains(name) {
            result = AppActions.perform(name, input: arguments, showTarget: showTarget)
        } else {
            let json = (try? JSONSerialization.data(withJSONObject: arguments)).map { String(decoding: $0, as: UTF8.self) } ?? ""
            result = ComputerActions.perform(name, jsonInput: json, showTarget: showTarget)
        }
        if !["point_at", "cursor_position", "wait"].contains(name) { ElementMarks.noteAction() }
        return "\(result); \(AccessibilityTree.frontmostSummary())"
    }
}
