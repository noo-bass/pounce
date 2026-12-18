import AppKit
import ApplicationServices

/// An on-screen element with a readable label. `frame` is in screen points from the top-left of the primary screen.
struct LabelledElement {
    let element: AXUIElement
    let role: String
    let label: String
    let frame: CGRect
    var isWebContent = false // inside a browser's page, rather than its toolbar, tabs or bookmarks
}

/// Reads the frontmost app's buttons, fields, menus and text through the macOS Accessibility API.
enum AccessibilityTree {
    static func isTrusted(promptIfNot: Bool) -> Bool {
        let options = ["AXTrustedCheckOptionPrompt": promptIfNot] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    /// The app that has keyboard focus right now. Asked of Accessibility, because NSWorkspace's answer
    /// only updates when the main thread gets round to it, which lags right after a switch.
    static func frontmostApp() -> NSRunningApplication? {
        let systemWide = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(systemWide, 0.5)
        var processId: pid_t = 0
        if let focused = attribute(systemWide, kAXFocusedApplicationAttribute),
           AXUIElementGetPid(focused as! AXUIElement, &processId) == .success,
           let app = NSRunningApplication(processIdentifier: processId) {
            return app
        }
        return NSWorkspace.shared.frontmostApplication
    }

    static func appElement(_ app: NSRunningApplication) -> AXUIElement {
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, 0.5) // a hung app must not freeze the dot
        // Chrome and Electron apps hide web page contents from Accessibility unless asked; other apps ignore this.
        AXUIElementSetAttributeValue(element, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        return element
    }

    /// Ends every action's reply, so the model knows where it stands without waiting for the next video frame.
    static func frontmostSummary() -> String {
        guard let app = frontmostApp() else { return "front: nothing" }
        let name = app.localizedName ?? "unknown app"
        if let window = attribute(appElement(app), kAXFocusedWindowAttribute),
           let title = stringAttribute(window as! AXUIElement, kAXTitleAttribute) {
            return "front: \(name), window \"\(oneLine(title))\""
        }
        return "front: \(name), no window focused"
    }

    /// Labelled, visible elements of the frontmost app, in reading order.
    /// Only the window you're looking at, then the menu bar: walking every window of the app used the whole budget on
    /// Chrome's other windows, tab strips and bookmarks, and never reached the web page itself.
    static func labelledElements(maximumVisited: Int = 5000) -> [LabelledElement] {
        guard let frontmostApp = frontmostApp() else { return [] }
        let appElement = appElement(frontmostApp)
        let focusedWindow = attribute(appElement, kAXFocusedWindowAttribute).map { $0 as! AXUIElement }
        let menuBar = attribute(appElement, kAXMenuBarAttribute).map { $0 as! AXUIElement }
        let roots = focusedWindow.map { [$0] + (menuBar.map { [$0] } ?? []) } ?? [appElement]

        var found: [LabelledElement] = []
        var toVisit = roots.reversed().map { ($0, false) } // reversed so popLast takes the window first
        var visitedCount = 0
        // shortcut: caps the walk at 5000 elements, so an enormous page may be cut off; filter by the visible region if that bites
        while let (element, insideWebPage) = toVisit.popLast(), visitedCount < maximumVisited {
            visitedCount += 1
            let role = stringAttribute(element, kAXRoleAttribute) ?? "unknown"
            if let label = label(of: element), let frame = frame(of: element), frame.width > 0, frame.height > 0 {
                found.append(LabelledElement(element: element, role: role, label: label, frame: frame, isWebContent: insideWebPage))
            }
            let childrenAreWeb = insideWebPage || role == "AXWebArea"
            toVisit.append(contentsOf: children(of: element).reversed().map { ($0, childrenAreWeb) }) // reversed: reading order
        }
        return found
    }

    /// Exact label matches first, then labels containing the query as whole words ("Go" no longer matches "Google").
    /// Within each, things on a web page come before the browser's own toolbar, tabs and bookmarks: "Play" once opened a
    /// bookmark called "Play Emulator" instead of pressing the video's play button. Case is ignored.
    static func matches(for query: String, in elements: [LabelledElement]) -> [LabelledElement] {
        let wanted = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !wanted.isEmpty else { return [] }
        let exact = elements.filter { $0.label.lowercased() == wanted }
        let wholeWord = elements.filter { $0.label.lowercased() != wanted && containsWholeWords(wanted, in: $0.label) }
        let pageFirst = { (items: [LabelledElement]) in items.filter(\.isWebContent) + items.filter { !$0.isWebContent } }
        return pageFirst(exact) + pageFirst(wholeWord)
    }

    static func containsWholeWords(_ wanted: String, in text: String) -> Bool {
        let pattern = "(?<![\\p{L}\\p{N}])" + NSRegularExpression.escapedPattern(for: wanted) + "(?![\\p{L}\\p{N}])"
        return text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Closest to `near` first when the model gave a rough position; otherwise the order is kept.
    static func closestFirst<Item>(_ items: [Item], near: CGPoint?, frame: (Item) -> CGRect) -> [Item] {
        guard let near else { return items }
        return items.sorted { hypot(frame($0).midX - near.x, frame($0).midY - near.y) < hypot(frame($1).midX - near.x, frame($1).midY - near.y) }
    }

    static func bestMatch(for query: String, in elements: [LabelledElement]) -> LabelledElement? {
        matches(for: query, in: elements).first
    }

    /// The reply when nothing matches: lists what is there, so the model can pick a real label next time.
    static func notFoundReply(_ query: String, elements: [LabelledElement]) -> String {
        var alreadyListed = Set<String>()
        let visibleLabels = elements.map { oneLine($0.label) }.filter { alreadyListed.insert($0).inserted }.prefix(40)
        return "not_found \"\(oneLine(query))\". Visible labels: \(visibleLabels.joined(separator: " | "))"
    }

    static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    static func stringAttribute(_ element: AXUIElement, _ name: String) -> String? {
        guard let text = attribute(element, name) as? String else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func label(of element: AXUIElement) -> String? {
        stringAttribute(element, kAXTitleAttribute)
            ?? stringAttribute(element, kAXDescriptionAttribute)
            ?? stringAttribute(element, kAXPlaceholderValueAttribute)
            ?? stringAttribute(element, kAXValueAttribute)
    }

    static func children(of element: AXUIElement) -> [AXUIElement] {
        attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
    }

    static func frame(of element: AXUIElement) -> CGRect? {
        guard let positionValue = attribute(element, kAXPositionAttribute), CFGetTypeID(positionValue) == AXValueGetTypeID(),
              let sizeValue = attribute(element, kAXSizeAttribute), CFGetTypeID(sizeValue) == AXValueGetTypeID()
        else { return nil }
        var position = CGPoint.zero
        var size = CGSize.zero
        AXValueGetValue(positionValue as! AXValue, .cgPoint, &position)
        AXValueGetValue(sizeValue as! AXValue, .cgSize, &size)
        return CGRect(origin: position, size: size)
    }
}
