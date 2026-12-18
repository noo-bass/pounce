import AppKit
import ApplicationServices

/// Which screen Kibby watches when there is more than one: the one holding the window you're working in, else the
/// one your pointer is on, else the main screen. Bounds are whole-desktop points from the top-left of the main screen,
/// so a screen above or left of it has negative x or y.
enum ActiveDisplay {
    struct Display: Equatable {
        let id: CGDirectDisplayID
        let bounds: CGRect
        var name: String { CGDisplayIsBuiltin(id) != 0 ? "the built-in screen" : "the \(Int(bounds.width))x\(Int(bounds.height)) screen" }
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var lastStreamed: Display?

    /// The screen in the frame the model saw last. Its positions on the 0 to 1000 grid refer to this screen.
    static var watched: Display {
        get { lock.withLock { lastStreamed } ?? current() }
        set { lock.withLock { lastStreamed = newValue } }
    }

    static func current() -> Display {
        let displays = all()
        if let window = focusedWindowFrame(),
           let holding = displays.max(by: { overlap($0.bounds, window) < overlap($1.bounds, window) }),
           overlap(holding.bounds, window) > 0 {
            return holding
        }
        if let pointer = CGEvent(source: nil)?.location, let under = displays.first(where: { $0.bounds.contains(pointer) }) {
            return under
        }
        return displays.first { CGDisplayIsMain($0.id) != 0 } ?? Display(id: CGMainDisplayID(), bounds: CGDisplayBounds(CGMainDisplayID()))
    }

    static func all() -> [Display] {
        var count: UInt32 = 0
        CGGetActiveDisplayList(0, nil, &count)
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        CGGetActiveDisplayList(count, &ids, &count)
        return ids.map { Display(id: $0, bounds: CGDisplayBounds($0)) }
    }

    private static func focusedWindowFrame() -> CGRect? {
        guard let app = AccessibilityTree.frontmostApp(), app.processIdentifier != getpid(),
              let window = AccessibilityTree.attribute(AccessibilityTree.appElement(app), kAXFocusedWindowAttribute)
        else { return nil }
        return AccessibilityTree.frame(of: window as! AXUIElement)
    }

    private static func overlap(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let shared = a.intersection(b)
        return shared.isNull ? 0 : shared.width * shared.height
    }
}
