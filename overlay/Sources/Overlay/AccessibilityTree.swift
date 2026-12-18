import AppKit
import ApplicationServices

/// An on-screen element with a readable label. `frame` is in screen points from the top-left of the primary screen.
struct LabelledElement {
    let role: String
    let label: String
    let frame: CGRect
}

/// Reads the frontmost app's buttons, fields, menus and text through the macOS Accessibility API.
enum AccessibilityTree {
    static func isTrusted(promptIfNot: Bool) -> Bool {
        let options = ["AXTrustedCheckOptionPrompt": promptIfNot] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    /// Labelled, visible elements of the frontmost app, in reading order.
    static func labelledElements(maximumVisited: Int = 3000) -> [LabelledElement] {
        guard let frontmostApp = NSWorkspace.shared.frontmostApplication else { return [] }
        let appElement = AXUIElementCreateApplication(frontmostApp.processIdentifier)
        AXUIElementSetMessagingTimeout(appElement, 0.5) // a hung app must not freeze the dot
        // Chrome and Electron apps hide web page contents from Accessibility unless asked; other apps ignore this.
        AXUIElementSetAttributeValue(appElement, "AXManualAccessibility" as CFString, kCFBooleanTrue)

        var found: [LabelledElement] = []
        var toVisit = [appElement]
        var visitedCount = 0
        // shortcut: caps the walk at 3000 elements, so huge web pages may be cut off; filter by visible window region if that bites
        while let element = toVisit.popLast(), visitedCount < maximumVisited {
            visitedCount += 1
            if let label = label(of: element), let frame = frame(of: element), frame.width > 0, frame.height > 0 {
                found.append(LabelledElement(role: stringAttribute(element, kAXRoleAttribute) ?? "unknown", label: label, frame: frame))
            }
            toVisit.append(contentsOf: children(of: element).reversed()) // reversed so popLast walks in reading order
        }
        return found
    }

    /// An exact label match first, then the first label that contains the query. Case is ignored.
    static func bestMatch(for query: String, in elements: [LabelledElement]) -> LabelledElement? {
        let wanted = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !wanted.isEmpty else { return nil }
        return elements.first { $0.label.lowercased() == wanted }
            ?? elements.first { $0.label.lowercased().contains(wanted) }
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    private static func stringAttribute(_ element: AXUIElement, _ name: String) -> String? {
        guard let text = attribute(element, name) as? String else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func label(of element: AXUIElement) -> String? {
        stringAttribute(element, kAXTitleAttribute)
            ?? stringAttribute(element, kAXDescriptionAttribute)
            ?? stringAttribute(element, kAXValueAttribute)
    }

    private static func children(of element: AXUIElement) -> [AXUIElement] {
        attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
    }

    private static func frame(of element: AXUIElement) -> CGRect? {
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
