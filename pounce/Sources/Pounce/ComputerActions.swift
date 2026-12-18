import AppKit
import CoreGraphics

/// The 17 actions of Claude's computer use toolset, carried out with synthetic mouse and keyboard events.
/// Each takes Claude's own JSON input and returns exactly one reply line: `ok ...` or `error ...`.
/// Coordinates are screen points from the top-left of the primary screen.
enum ComputerActions {
    static let names: Set<String> = [
        "screenshot", "zoom", "left_click", "right_click", "middle_click", "double_click", "triple_click",
        "left_click_drag", "mouse_move", "left_mouse_down", "left_mouse_up", "cursor_position",
        "scroll", "type", "key", "hold_key", "wait",
    ]

    /// Only touched from the single serial action queue.
    nonisolated(unsafe) private static var isLeftButtonHeld = false
    nonisolated(unsafe) private static var heldKey: (CGKeyCode, CGEventFlags)?
    /// hold_key and wait block every later action, so they are capped well below the model's patience.
    private static let longestHoldOrWaitSeconds = 10.0

    /// Lets go of a held mouse button or key, so quitting mid-action never leaves the Mac stuck with one pressed.
    static func releaseHeldInputs() {
        if isLeftButtonHeld {
            postMouse(.leftMouseUp, at: cursorPosition(), button: .left)
            isLeftButtonHeld = false
        }
        if let (keyCode, flags) = heldKey {
            postKey(keyCode, isDown: false, flags: flags)
            heldKey = nil
        }
    }

    /// `showTarget` is called with the point an action aims at, so the dot can follow the action.
    static func perform(_ name: String, jsonInput: String, showTarget: (CGPoint) -> Void) -> String {
        let input: [String: Any]
        if jsonInput.trimmingCharacters(in: .whitespaces).isEmpty {
            input = [:]
        } else if let parsed = (try? JSONSerialization.jsonObject(with: Data(jsonInput.utf8))) as? [String: Any] {
            input = parsed
        } else {
            return "error \(name) input is not a JSON object: \(oneLine(jsonInput))"
        }
        let modifiers = modifierFlags(input["text"] as? String)
        let target = point(input["coordinate"])
        if let target { showTarget(target) }

        switch name {
        case "screenshot":
            return capture(region: nil, kind: "screenshot")
        case "zoom":
            guard let corners = input["region"] as? [NSNumber], corners.count == 4 else { return "error zoom needs region [x0, y0, x1, y1]" }
            let (x0, y0, x1, y1) = (corners[0].doubleValue, corners[1].doubleValue, corners[2].doubleValue, corners[3].doubleValue)
            showTarget(CGPoint(x: (x0 + x1) / 2, y: (y0 + y1) / 2))
            // shortcut: saves the region at full resolution without scaling it to screenshot size, scale it if the model needs that
            return capture(region: CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0), kind: "zoom")
        case "left_click", "double_click", "triple_click":
            let clickCount = ["left_click": 1, "double_click": 2, "triple_click": 3][name]!
            let at = target ?? cursorPosition()
            let how = clickPreferringBackground(.left, at: at, count: clickCount, modifiers: modifiers, input: input)
            return "ok \(name) at \(describe(at))\(how)"
        case "right_click":
            let at = target ?? cursorPosition()
            let how = clickPreferringBackground(.right, at: at, count: 1, modifiers: modifiers, input: input)
            return "ok right_click at \(describe(at))\(how)"
        case "middle_click":
            let at = target ?? cursorPosition()
            let how = clickPreferringBackground(.center, at: at, count: 1, modifiers: modifiers, input: input)
            return "ok middle_click at \(describe(at))\(how)"
        case "left_click_drag":
            guard let start = point(input["start_coordinate"]), let end = target else {
                return "error left_click_drag needs start_coordinate and coordinate"
            }
            withBorrowedPointer { drag(from: start, to: end, modifiers: modifiers) }
            return "ok dragged from \(describe(start)) to \(describe(end))"
        case "mouse_move":
            guard let target else { return "error mouse_move needs coordinate" }
            postMouse(isLeftButtonHeld ? .leftMouseDragged : .mouseMoved, at: target, button: .left)
            return "ok moved to \(describe(target))"
        case "left_mouse_down":
            postMouse(.leftMouseDown, at: cursorPosition(), button: .left)
            isLeftButtonHeld = true
            return "ok left button down at \(describe(cursorPosition()))"
        case "left_mouse_up":
            postMouse(.leftMouseUp, at: cursorPosition(), button: .left)
            isLeftButtonHeld = false
            return "ok left button up at \(describe(cursorPosition()))"
        case "cursor_position":
            return "ok cursor at \(describe(cursorPosition()))"
        case "scroll":
            guard let direction = input["scroll_direction"] as? String, ["up", "down", "left", "right"].contains(direction) else {
                return "error scroll needs scroll_direction up, down, left or right"
            }
            let amount = (input["scroll_amount"] as? NSNumber)?.int32Value ?? 3
            // Positive wheel values scroll up and left.
            let vertical: Int32 = direction == "up" ? amount : direction == "down" ? -amount : 0
            let horizontal: Int32 = direction == "left" ? amount : direction == "right" ? -amount : 0
            let scrollWheel = {
                let event = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 2, wheel1: vertical, wheel2: horizontal, wheel3: 0)
                event?.flags = modifiers
                event?.post(tap: .cghidEventTap)
            }
            // The wheel scrolls whatever is under the pointer, so aiming at a spot means borrowing the pointer.
            if let target {
                withBorrowedPointer {
                    postMouse(.mouseMoved, at: target, button: .left)
                    scrollWheel()
                    Thread.sleep(forTimeInterval: 0.05) // let the app take the scroll before the pointer leaves
                }
            } else {
                scrollWheel()
            }
            return "ok scrolled \(direction) \(amount)"
        case "type":
            guard let text = input["text"] as? String else { return "error type needs text" }
            let typed = typeText(text)
            return typed == text.count ? "ok typed \(typed) characters" : "error stopped by the user after typing \(typed) of \(text.count) characters"
        case "key":
            guard let combination = input["text"] as? String else { return "error key needs text" }
            let repeatCount = min(max((input["repeat"] as? NSNumber)?.intValue ?? 1, 1), 100)
            guard let (keyCode, flags) = keyCombination(combination) else { return "error unknown key: \(oneLine(combination))" }
            for pressNumber in 0..<repeatCount {
                if StopRequest.shouldStopRunningAction { return "error stopped by the user after \(pressNumber) presses" }
                postKey(keyCode, isDown: true, flags: flags)
                postKey(keyCode, isDown: false, flags: flags)
            }
            return "ok pressed \(combination) x\(repeatCount)"
        case "hold_key":
            guard let combination = input["text"] as? String, let (keyCode, flags) = keyCombination(combination) else {
                return "error hold_key needs a known key in text"
            }
            let seconds = min(max((input["duration"] as? NSNumber)?.doubleValue ?? 1, 0), longestHoldOrWaitSeconds)
            heldKey = (keyCode, flags)
            postKey(keyCode, isDown: true, flags: flags)
            let heldFully = StopRequest.sleep(seconds: seconds)
            postKey(keyCode, isDown: false, flags: flags)
            heldKey = nil
            if !heldFully { return "error stopped by the user" }
            return "ok held \(combination) for \(seconds)s"
        case "wait":
            let seconds = min(max((input["duration"] as? NSNumber)?.doubleValue ?? 1, 0), longestHoldOrWaitSeconds)
            guard StopRequest.sleep(seconds: seconds) else { return "error stopped by the user" }
            return "ok waited \(seconds)s"
        default:
            return "error unknown action: \(name)"
        }
    }

    // MARK: Mouse

    private static func cursorPosition() -> CGPoint {
        CGEvent(source: nil)?.location ?? .zero // already top-left origin, in points
    }

    private static func postMouse(_ type: CGEventType, at point: CGPoint, button: CGMouseButton, clickCount: Int = 1, modifiers: CGEventFlags = []) {
        let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: button)
        event?.setIntegerValueField(.mouseEventClickState, value: Int64(clickCount))
        event?.flags = modifiers
        event?.post(tap: .cghidEventTap)
        // Events land asynchronously; wait (max 50 ms) so the next action reads the cursor where we just put it.
        for _ in 0..<20 {
            let current = cursorPosition()
            if abs(current.x - point.x) < 1, abs(current.y - point.y) < 1 { break }
            Thread.sleep(forTimeInterval: 0.0025)
        }
    }

    private static func click(_ button: CGMouseButton, at point: CGPoint, count: Int, modifiers: CGEventFlags) {
        let (down, up): (CGEventType, CGEventType) = switch button {
        case .right: (.rightMouseDown, .rightMouseUp)
        case .center: (.otherMouseDown, .otherMouseUp)
        default: (.leftMouseDown, .leftMouseUp)
        }
        postMouse(.mouseMoved, at: point, button: button)
        settleHover()
        // A double click is two clicks whose second carries click state 2; apps read that field, not the timing.
        for clickNumber in 1...count {
            postMouse(down, at: point, button: button, clickCount: clickNumber, modifiers: modifiers)
            postMouse(up, at: point, button: button, clickCount: clickNumber, modifiers: modifiers)
        }
    }

    /// Clicks without touching the user's pointer when the window under the point accepts it, otherwise borrows the
    /// pointer. Returns a note for the reply saying which happened. `real_pointer: true` in the input forces a real click,
    /// for the apps that quietly ignore background clicks.
    private static func clickPreferringBackground(_ button: CGMouseButton, at point: CGPoint, count: Int, modifiers: CGEventFlags,
                                                  input: [String: Any]) -> String {
        if (input["real_pointer"] as? Bool) != true, let window = WindowClicks.target(at: point) {
            WindowClicks.click(button, at: point, count: count, modifiers: modifiers, in: window)
            return ", sent to \(window.appName) without moving the pointer; if nothing changed, click again with real_pointer true"
        }
        withBorrowedPointer { click(button, at: point, count: count, modifiers: modifiers) }
        return " with the real pointer"
    }

    /// The agent's pointer is the cat; the real pointer stays the user's. Clicks still need the real one, so it is
    /// borrowed for the click and put back where it was, about a tenth of a second later. Before borrowing it waits
    /// (up to a second) for the user to stop moving and let go of the buttons, so it never yanks the mouse away mid-use.
    private static func withBorrowedPointer(_ action: () -> Void) {
        let deadline = Date().addingTimeInterval(1)
        while Date() < deadline {
            let holdingAButton = [CGMouseButton.left, .right, .center].contains { CGEventSource.buttonState(.hidSystemState, button: $0) }
            let stillForSeconds = CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .mouseMoved)
            if !holdingAButton, stillForSeconds > 0.15 { break }
            Thread.sleep(forTimeInterval: 0.02)
        }
        let usersPosition = cursorPosition()
        action()
        postMouse(.mouseMoved, at: usersPosition, button: .left)
    }

    /// Apps that draw their own controls (Blender, many games) only act on a click once they have seen the pointer
    /// arrive and redrawn the button under it. A click straight after the move is ignored; the same click again works.
    private static func settleHover() {
        Thread.sleep(forTimeInterval: 0.08) // about five frames at 60 Hz
    }

    private static func drag(from start: CGPoint, to end: CGPoint, modifiers: CGEventFlags) {
        postMouse(.mouseMoved, at: start, button: .left)
        settleHover()
        postMouse(.leftMouseDown, at: start, button: .left, modifiers: modifiers)
        let steps = 20 // intermediate moves, because many apps ignore a drag that jumps straight to the end
        for step in 1...steps {
            let progress = Double(step) / Double(steps)
            let point = CGPoint(x: start.x + (end.x - start.x) * progress, y: start.y + (end.y - start.y) * progress)
            postMouse(.leftMouseDragged, at: point, button: .left, modifiers: modifiers)
            Thread.sleep(forTimeInterval: 0.01)
        }
        postMouse(.leftMouseUp, at: end, button: .left, modifiers: modifiers)
    }

    // MARK: Keyboard

    private static func postKey(_ keyCode: CGKeyCode, isDown: Bool, flags: CGEventFlags) {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: isDown)
        event?.flags = flags
        event?.setIntegerValueField(.eventSourceUserData, value: StopRequest.ownEventMarker) // so the model's Escape is not the user's stop
        event?.post(tap: .cghidEventTap)
    }

    /// Returns how many characters were typed: fewer than asked if the user stopped it.
    private static func typeText(_ text: String) -> Int {
        for (index, character) in text.enumerated() {
            if StopRequest.shouldStopRunningAction { return index }
            if character == "\n" {
                postKey(36, isDown: true, flags: [])
                postKey(36, isDown: false, flags: [])
                continue
            }
            // Sends the character itself rather than a key code, so any keyboard layout and any symbol works.
            let utf16 = Array(String(character).utf16)
            for isDown in [true, false] {
                let event = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: isDown)
                event?.keyboardSetUnicodeString(stringLength: utf16.count, unicodeString: utf16)
                event?.post(tap: .cghidEventTap)
            }
            Thread.sleep(forTimeInterval: 0.005) // some apps drop characters that arrive in the same instant
        }
        return text.count
    }

    private static func modifierFlags(_ text: String?) -> CGEventFlags {
        var flags: CGEventFlags = []
        for part in (text ?? "").lowercased().split(separator: "+") {
            switch part.trimmingCharacters(in: .whitespaces) {
            case "shift": flags.insert(.maskShift)
            case "ctrl", "control": flags.insert(.maskControl)
            case "alt", "option": flags.insert(.maskAlternate)
            case "super", "cmd", "command", "meta": flags.insert(.maskCommand)
            default: break
            }
        }
        return flags
    }

    /// Splits a combination like `cmd+shift+t` into the final key's code and the modifiers held with it.
    private static func keyCombination(_ combination: String) -> (CGKeyCode, CGEventFlags)? {
        let parts = combination.split(separator: "+").map { String($0).trimmingCharacters(in: .whitespaces) }
        guard let keyName = parts.last, let keyCode = keyCodes[keyName.lowercased()] else { return nil }
        return (keyCode, modifierFlags(parts.dropLast().joined(separator: "+")))
    }

    /// US keyboard key codes, under the xdotool key names Claude uses plus the plain characters.
    private static let keyCodes: [String: CGKeyCode] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12,
        "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23,
        "=": 24, "equal": 24, "9": 25, "7": 26, "-": 27, "minus": 27, "8": 28, "0": 29, "]": 30, "bracketright": 30,
        "o": 31, "u": 32, "[": 33, "bracketleft": 33, "i": 34, "p": 35, "l": 37, "j": 38, "'": 39, "apostrophe": 39,
        "k": 40, ";": 41, "semicolon": 41, "\\": 42, "backslash": 42, ",": 43, "comma": 43, "/": 44, "slash": 44,
        "n": 45, "m": 46, ".": 47, "period": 47, "`": 50, "grave": 50,
        "return": 36, "enter": 36, "kp_enter": 76, "tab": 48, "space": 49, "backspace": 51, "delete": 117,
        "escape": 53, "esc": 53, "home": 115, "end": 119, "page_up": 116, "prior": 116, "page_down": 121, "next": 121,
        "left": 123, "right": 124, "down": 125, "up": 126,
        "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97, "f7": 98, "f8": 100, "f9": 101,
        "f10": 109, "f11": 103, "f12": 111,
    ]

    // MARK: Screen and input parsing

    private static func capture(region: CGRect?, kind: String) -> String {
        let path = NSTemporaryDirectory() + "pounce-\(kind)-\(Int(Date().timeIntervalSince1970 * 1000)).png"
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        var arguments = ["-x"] // no camera sound
        if let region {
            arguments += ["-R", "\(Int(region.minX)),\(Int(region.minY)),\(Int(region.width)),\(Int(region.height))"]
        }
        process.arguments = arguments + [path]
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            return "error \(kind) failed: \(error.localizedDescription)"
        }
        guard process.terminationStatus == 0, FileManager.default.fileExists(atPath: path) else {
            return "error \(kind) failed: is Screen Recording allowed for your terminal?"
        }
        return "ok \(kind) saved to \(path)"
    }

    private static func point(_ value: Any?) -> CGPoint? {
        guard let numbers = value as? [NSNumber], numbers.count == 2 else { return nil }
        return CGPoint(x: numbers[0].doubleValue, y: numbers[1].doubleValue)
    }

    private static func describe(_ point: CGPoint) -> String {
        "\(Int(point.x)) \(Int(point.y))"
    }
}
