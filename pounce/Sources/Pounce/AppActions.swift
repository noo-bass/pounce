import AppKit
import ApplicationServices

/// Actions that go through apps' own controls (Accessibility, Launch Services, AppleScript) instead of the mouse.
/// They name things the way a person would ("the Save button", "File > Export") and check that they worked.
/// Each returns one reply line starting with ok or error.
enum AppActions {
    static let names: Set<String> = ["switch_to_app", "press", "set_value", "menu", "open", "run_applescript"]

    static func perform(_ name: String, input: [String: Any], showTarget: (CGPoint) -> Void) -> String {
        guard AccessibilityTree.isTrusted(promptIfNot: false) else {
            return "error accessibility permission not granted: allow this app in System Settings > Privacy & Security > Accessibility"
        }
        switch name {
        case "switch_to_app":
            guard let app = input["name"] as? String, !app.isEmpty else { return "error switch_to_app needs name" }
            return switchToApp(named: app)
        case "press":
            guard let label = input["label"] as? String else { return "error press needs label" }
            return press(label: label, near: point(input["near"]), showTarget: showTarget)
        case "set_value":
            guard let text = input["text"] as? String else { return "error set_value needs text" }
            return setValue(text, fieldLabel: input["label"] as? String, showTarget: showTarget)
        case "menu":
            guard let path = input["path"] as? String else { return "error menu needs path" }
            return chooseMenuItem(path: path)
        case "open":
            guard let target = input["target"] as? String else { return "error open needs target" }
            return open(target)
        case "run_applescript":
            guard let script = input["script"] as? String else { return "error run_applescript needs script" }
            return runAppleScript(script)
        default:
            return "error unknown action: \(name)"
        }
    }

    // MARK: Apps

    private static func switchToApp(named name: String) -> String {
        let wanted = name.lowercased()
        let runningApps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        let alreadyRunning = runningApps.first { $0.localizedName?.lowercased() == wanted }
            ?? runningApps.first { $0.localizedName?.lowercased().contains(wanted) == true }

        // `open -a` finds apps by name, launches them if needed, and reopens a window if all were closed.
        // Launch Services is used because macOS 14 may ignore activate() from an app that is not itself in front.
        let opener = runProcess("/usr/bin/open", ["-a", alreadyRunning?.bundleURL?.path ?? name], timeoutSeconds: 10)
        if alreadyRunning == nil, opener.status != 0 {
            let names = runningApps.compactMap(\.localizedName).joined(separator: ", ")
            return "error no app called \"\(oneLine(name))\" found. Running apps: \(names)"
        }
        // Launching can take a while (Blender takes several seconds), so wait for it to come to the front.
        if waitUntilFrontmost(wanted, seconds: 10) { return "ok switched to \(name)" }

        // Fallback: ask the app itself, through Accessibility, to come to the front.
        if let app = alreadyRunning ?? NSWorkspace.shared.runningApplications.first(where: { $0.localizedName?.lowercased().contains(wanted) == true }) {
            AXUIElementSetAttributeValue(AccessibilityTree.appElement(app), kAXFrontmostAttribute as CFString, kCFBooleanTrue)
            app.activate()
            if waitUntilFrontmost(wanted, seconds: 2) { return "ok switched to \(name)" }
        }
        return "error \(name) did not come to the front"
    }

    private static func waitUntilFrontmost(_ lowercasedName: String, seconds: Double) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline, !StopRequest.shouldStopRunningAction {
            if AccessibilityTree.frontmostApp()?.localizedName?.lowercased().contains(lowercasedName) == true { return true }
            Thread.sleep(forTimeInterval: 0.05)
        }
        return false
    }

    // MARK: Controls

    private static func press(label: String, near: CGPoint?, showTarget: (CGPoint) -> Void) -> String {
        let elements = AccessibilityTree.labelledElements()
        let candidates = AccessibilityTree.closestFirst(AccessibilityTree.matches(for: label, in: elements), near: near, frame: \.frame)
        guard let first = candidates.first else {
            // Nothing in Accessibility (Blender, games, canvases): find the words on screen and click them.
            switch findOnScreen(label, near: near, elements: elements) {
            case .failure(let reply): return reply.message
            case .success(let found):
                let point = centre(found.match.frame)
                let click = ComputerActions.perform("left_click", jsonInput: "{\"coordinate\": [\(point.x), \(point.y)]}", showTarget: showTarget)
                guard click.hasPrefix("ok") else { return click }
                return "ok clicked the text \"\(oneLine(found.match.text))\" read off the screen\(found.note)"
            }
        }
        // Text labels often come before the button they describe, so try the next few matches when one cannot be pressed.
        for candidate in candidates.prefix(5) where AXUIElementPerformAction(candidate.element, kAXPressAction as CFString) == .success {
            showTarget(centre(candidate.frame))
            return "ok pressed \(candidate.role) \"\(oneLine(candidate.label))\""
        }
        // Nothing pressable through Accessibility (some web pages and custom views): click its centre instead.
        let point = centre(first.frame)
        let click = ComputerActions.perform("left_click", jsonInput: "{\"coordinate\": [\(point.x), \(point.y)]}", showTarget: showTarget)
        guard click.hasPrefix("ok") else { return click }
        return "ok clicked the centre of \(first.role) \"\(oneLine(first.label))\" because it could not be pressed directly"
    }

    /// Clicks the element with this number in the frame the model saw last: pressed through Accessibility when it can be,
    /// otherwise clicked at its centre. Refuses if the page has moved since, rather than click whatever is there now.
    static func clickElement(_ number: Int, showTarget: (CGPoint) -> Void) -> String {
        let mark: ElementMarks.Mark
        switch ElementMarks.mark(numbered: number) {
        case .success(let found): mark = found
        case .failure(.staleAfterAction):
            return "error the screen may have changed since your last action, so the old numbers can't be trusted; wait for the next frame and pick again"
        case .failure(.noSuchTag):
            return "error there's no tag \(number) in the latest frame; look again and pick a number you can see"
        }
        let name = "\(mark.role) \(mark.label.map { "\"\(oneLine($0))\"" } ?? "(no name)")"
        guard let now = AccessibilityTree.frame(of: mark.element), now.intersects(mark.frame) else {
            return "error tag \(number) (\(name)) has moved or gone since that frame; look at the next frame and try again"
        }
        let point = centre(mark.frame)
        showTarget(point)
        let isTextEntry = ["AXTextField", "AXTextArea", "AXSearchField", "AXSecureTextField", "AXComboBox"].contains(mark.role)
        if !isTextEntry, AXUIElementPerformAction(mark.element, kAXPressAction as CFString) == .success {
            return "ok pressed tag \(number), \(name)"
        }
        // Text fields need focus from a real click; images and plain boxes often have no press action at all.
        let click = ComputerActions.perform("left_click", jsonInput: "{\"coordinate\": [\(point.x), \(point.y)]}", showTarget: showTarget)
        guard click.hasPrefix("ok") else { return click }
        return "ok clicked tag \(number), \(name)" + (isTextEntry ? "; you can type into it now" : "")
    }

    struct NotFound: Error { let message: String }

    /// The reply-ready result of reading the screen for `label`: the best match, plus a note when there were several.
    static func findOnScreen(_ label: String, near: CGPoint?, elements: [LabelledElement]) -> Result<(match: ScreenText.Match, note: String), NotFound> {
        let notFound = AccessibilityTree.notFoundReply(label, elements: elements)
        switch ScreenText.find(label) {
        case .failure(let error):
            return .failure(NotFound(message: "\(notFound). Reading the screen failed: \(error.localizedDescription)"))
        case .success(let matches):
            let ordered = AccessibilityTree.closestFirst(matches, near: near, frame: \.frame)
            guard let best = ordered.first else {
                return .failure(NotFound(message: "\(notFound). No text \"\(oneLine(label))\" on screen either"))
            }
            let note = ordered.count > 1 && near == nil ? " (1 of \(ordered.count) on screen; give near to pick another)" : ""
            return .success((best, note))
        }
    }

    private static func point(_ value: Any?) -> CGPoint? {
        guard let numbers = value as? [NSNumber], numbers.count == 2 else { return nil }
        return CGPoint(x: numbers[0].doubleValue, y: numbers[1].doubleValue)
    }

    private static func setValue(_ text: String, fieldLabel: String?, showTarget: (CGPoint) -> Void) -> String {
        let field: AXUIElement
        let fieldName: String
        if let fieldLabel, !fieldLabel.isEmpty {
            let elements = AccessibilityTree.labelledElements()
            let matches = AccessibilityTree.matches(for: fieldLabel, in: elements)
            guard !matches.isEmpty else { return AccessibilityTree.notFoundReply(fieldLabel, elements: elements) }
            guard let editable = matches.first(where: { isValueSettable($0.element) }) else {
                return "error \"\(oneLine(fieldLabel))\" is not an editable field; click it and use type instead"
            }
            showTarget(centre(editable.frame))
            field = editable.element
            fieldName = "\(editable.role) \"\(oneLine(editable.label))\""
        } else {
            guard let app = AccessibilityTree.frontmostApp(),
                  let focused = AccessibilityTree.attribute(AccessibilityTree.appElement(app), kAXFocusedUIElementAttribute)
            else { return "error no field has keyboard focus; give a label" }
            field = focused as! AXUIElement
            // Only text: a file list or slider can also accept a value, and setting one of those by accident does damage.
            let role = AccessibilityTree.stringAttribute(field, kAXRoleAttribute) ?? "unknown"
            guard textRoles.contains(role), isValueSettable(field) else {
                return "error the focused element is a \(role), not a text field; give a label or click the field first"
            }
            fieldName = "the focused \(role)"
        }
        AXUIElementSetAttributeValue(field, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        let outcome = AXUIElementSetAttributeValue(field, kAXValueAttribute as CFString, text as CFString)
        guard outcome == .success else {
            return "error could not set \(fieldName) (Accessibility error \(outcome.rawValue)); click it and use type instead"
        }
        // Read it back: some fields accept the call and then ignore it.
        let now = AccessibilityTree.stringAttribute(field, kAXValueAttribute) ?? ""
        guard now == text.trimmingCharacters(in: .whitespacesAndNewlines) else {
            return "error set \(fieldName) but it now reads \"\(oneLine(now))\"; click it and use type instead"
        }
        return "ok set \(fieldName) to \"\(oneLine(text))\""
    }

    private static let textRoles: Set<String> = ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"]

    private static func isValueSettable(_ element: AXUIElement) -> Bool {
        var settable: DarwinBoolean = false
        return AXUIElementIsAttributeSettable(element, kAXValueAttribute as CFString, &settable) == .success && settable.boolValue
    }

    // MARK: Menus

    /// Walks the front app's menu bar by title, e.g. "File > Export > PDF", and presses the last item.
    private static func chooseMenuItem(path: String) -> String {
        let titles = path.split(separator: ">").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !titles.isEmpty else { return "error menu needs a path like \"File > Save\"" }
        guard let app = AccessibilityTree.frontmostApp(),
              let menuBar = AccessibilityTree.attribute(AccessibilityTree.appElement(app), kAXMenuBarAttribute)
        else { return "error the front app has no menu bar" }

        var container = menuBar as! AXUIElement
        for (depth, title) in titles.enumerated() {
            var items = AccessibilityTree.children(of: container)
            guard let item = menuItem(titled: title, in: items) else {
                let available = items.compactMap { AccessibilityTree.stringAttribute($0, kAXTitleAttribute) }
                return "error no menu item \"\(oneLine(title))\". Items here: \(available.joined(separator: " | "))"
            }
            if (AccessibilityTree.attribute(item, kAXEnabledAttribute) as? Bool) == false {
                return "error \"\(oneLine(title))\" is greyed out"
            }
            if depth == titles.count - 1 {
                let outcome = AXUIElementPerformAction(item, kAXPressAction as CFString)
                return outcome == .success ? "ok chose \(titles.joined(separator: " > "))" : "error could not choose \(oneLine(title)) (Accessibility error \(outcome.rawValue))"
            }
            // A menu's items sit inside one AXMenu child. Some apps only fill it in once the menu is opened.
            items = AccessibilityTree.children(of: item)
            if items.isEmpty || AccessibilityTree.children(of: items[0]).isEmpty {
                AXUIElementPerformAction(item, kAXPressAction as CFString)
                Thread.sleep(forTimeInterval: 0.2)
                items = AccessibilityTree.children(of: item)
            }
            guard let submenu = items.first else { return "error \"\(oneLine(title))\" has no submenu" }
            container = submenu
        }
        return "error menu path was empty"
    }

    private static func menuItem(titled wanted: String, in items: [AXUIElement]) -> AXUIElement? {
        // "Save As…" on screen is often typed "Save As..." by the model, so compare without the dots.
        func normalised(_ text: String) -> String {
            text.lowercased().replacingOccurrences(of: "…", with: "").replacingOccurrences(of: "...", with: "")
                .trimmingCharacters(in: .whitespaces)
        }
        let target = normalised(wanted)
        let titled = items.map { ($0, normalised(AccessibilityTree.stringAttribute($0, kAXTitleAttribute) ?? "")) }
        return (titled.first { $0.1 == target } ?? titled.first { !$0.1.isEmpty && $0.1.hasPrefix(target) })?.0
    }

    // MARK: Links, files and scripts

    private static func open(_ target: String) -> String {
        let trimmed = target.trimmingCharacters(in: .whitespaces)
        let url: URL
        if trimmed.hasPrefix("/") || trimmed.hasPrefix("~") {
            let path = (trimmed as NSString).expandingTildeInPath
            guard FileManager.default.fileExists(atPath: path) else { return "error no file at \(path)" }
            url = URL(fileURLWithPath: path)
        } else if let parsed = URL(string: trimmed), parsed.scheme != nil {
            url = parsed
        } else if let parsed = URL(string: "https://" + trimmed) { // "example.com" with no scheme
            url = parsed
        } else {
            return "error not a web address or file path: \(oneLine(trimmed))"
        }
        guard NSWorkspace.shared.open(url) else { return "error nothing could open \(url.absoluteString)" }
        Thread.sleep(forTimeInterval: 0.5) // so the reply's "front:" shows the app that opened it
        return "ok opened \(url.absoluteString)"
    }

    /// AppleScript can do things that cannot be undone. A model once closed every TextEdit document "saving no"
    /// and force-quit TextEdit through `do shell script`, losing unsaved work. These are refused outright.
    private static let refusedInScripts: [(phrase: String, reason: String)] = [
        ("do shell script", "runs shell commands"),
        ("saving no", "throws away unsaved work"),
        ("empty trash", "deletes files for good"),
        ("empty the trash", "deletes files for good"),
    ]

    private static func runAppleScript(_ script: String) -> String {
        // Lower case with single spaces, so "Saving   No" or a line break between the words is still caught.
        let normalised = script.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if let refused = refusedInScripts.first(where: { normalised.contains($0.phrase) }) {
            return "error refused: this script \(refused.reason) (\"\(refused.phrase)\"). Find another way, or ask the user to do it"
        }
        let run = runProcess("/usr/bin/osascript", ["-e", script], timeoutSeconds: 30)
        guard run.status == 0 else { return "error \(oneLine(run.errorOutput.isEmpty ? "osascript failed" : run.errorOutput))" }
        let output = run.output.trimmingCharacters(in: .whitespacesAndNewlines)
        return output.isEmpty ? "ok script ran" : "ok script returned: \(String(output.prefix(500)))"
    }

    // shortcut: reads output only after the process ends, so one that prints over 64 KB stalls until the timeout; stream it if that bites
    private static func runProcess(_ path: String, _ arguments: [String], timeoutSeconds: Double) -> (status: Int32, output: String, errorOutput: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let output = Pipe()
        let errorOutput = Pipe()
        process.standardOutput = output
        process.standardError = errorOutput
        do { try process.run() } catch { return (-1, "", error.localizedDescription) }
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while process.isRunning, Date() < deadline, !StopRequest.shouldStopRunningAction { Thread.sleep(forTimeInterval: 0.02) }
        if process.isRunning, StopRequest.shouldStopRunningAction {
            process.terminate()
            return (-1, "", "stopped by the user")
        }
        if process.isRunning {
            process.terminate()
            return (-1, "", "timed out after \(Int(timeoutSeconds)) seconds")
        }
        let text = { (pipe: Pipe) in String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self) }
        return (process.terminationStatus, text(output), text(errorOutput))
    }

    private static func centre(_ frame: CGRect) -> CGPoint {
        CGPoint(x: frame.midX, y: frame.midY)
    }
}
