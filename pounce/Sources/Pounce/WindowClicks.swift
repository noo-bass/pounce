import AppKit

/// Clicks delivered straight to the window under a point, so the user's real pointer never moves.
///
/// A click sent to an app with `postToPid` arrives with no window and a whole-screen position, and AppKit drops it.
/// A real click gets both from the window server. Here they are stamped on by hand: the window number (fields 51,
/// 58, 91, 92) and the position inside the window (`CGEventSetWindowLocation`, an undocumented SkyLight function).
/// Recipe from Warp's computer-use code: github.com/warpdotdev/warp/blob/main/crates/computer_use/src/mac/mouse.rs
enum WindowClicks {
    private typealias SetWindowLocation = @convention(c) (CGEvent, CGPoint) -> Void
    /// Nil if a macOS update removes the function; clicks then fall back to borrowing the real pointer.
    private static let setWindowLocation: SetWindowLocation? = {
        guard let skyLight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
              let symbol = dlsym(skyLight, "CGEventSetWindowLocation") else { return nil }
        return unsafeBitCast(symbol, to: SetWindowLocation.self)
    }()

    // shortcut: a hand-kept list of apps known to ignore clicks sent this way; detect it instead if the list grows
    private static let appsThatNeedTheRealPointer: Set<String> = ["org.blenderfoundation.blender"]

    struct Target {
        let windowNumber: Int64
        let windowOrigin: CGPoint // top-left of the window, title bar included, in screen points
        let processId: pid_t
        let appName: String
    }

    /// The window a real click at `point` would land on, if a background click can reach it.
    /// Nil means: use the real pointer (menus, the Dock, the menu bar, apps on the list above).
    static func target(at point: CGPoint) -> Target? {
        guard setWindowLocation != nil,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        else { return nil }
        for window in windows { // front to back
            guard let processId = window[kCGWindowOwnerPID as String] as? pid_t, processId != getpid(), // never our own cat
                  (window[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let boundsDictionary = window[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDictionary), bounds.contains(point)
            else { continue }
            // The topmost window at the point decides. Menus, the Dock and the menu bar sit at higher levels than
            // ordinary and floating windows, and get a real click.
            let layer = window[kCGWindowLayer as String] as? Int ?? Int.max
            guard layer >= 0, layer < Int(CGWindowLevelForKey(.dockWindow)),
                  let app = NSRunningApplication(processIdentifier: processId),
                  !appsThatNeedTheRealPointer.contains(app.bundleIdentifier ?? ""),
                  let windowNumber = window[kCGWindowNumber as String] as? Int64
            else { return nil }
            return Target(windowNumber: windowNumber, windowOrigin: bounds.origin, processId: processId,
                          appName: app.localizedName ?? "the app")
        }
        return nil
    }

    static func click(_ button: CGMouseButton, at point: CGPoint, count: Int, modifiers: CGEventFlags, in target: Target) {
        guard let setWindowLocation else { return }
        let (down, up): (CGEventType, CGEventType) = switch button {
        case .right: (.rightMouseDown, .rightMouseUp)
        case .center: (.otherMouseDown, .otherMouseUp)
        default: (.leftMouseDown, .leftMouseUp)
        }
        let source = CGEventSource(stateID: .combinedSessionState)
        for clickNumber in 1...count {
            for type in [down, up] {
                guard let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: button) else { continue }
                event.flags = modifiers
                event.setIntegerValueField(.mouseEventClickState, value: Int64(clickNumber))
                event.setDoubleValueField(.mouseEventPressure, value: type == down ? 1 : 0)
                event.setIntegerValueField(.eventTargetUnixProcessID, value: Int64(target.processId))
                event.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: target.windowNumber)
                event.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: target.windowNumber)
                event.setIntegerValueField(CGEventField(rawValue: 51)!, value: target.windowNumber) // the event's window
                event.setIntegerValueField(CGEventField(rawValue: 58)!, value: 1) // "the window number is valid"
                setWindowLocation(event, CGPoint(x: point.x - target.windowOrigin.x, y: point.y - target.windowOrigin.y))
                event.postToPid(target.processId)
                Thread.sleep(forTimeInterval: 0.015)
            }
        }
        // A real click brings the clicked app forward, so the next typing goes there. Do the same, minus the pointer:
        // otherwise clicking a search box in a background app and then typing would type into whatever was in front.
        if AccessibilityTree.frontmostApp()?.processIdentifier != target.processId {
            AXUIElementSetAttributeValue(AXUIElementCreateApplication(target.processId), kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        }
    }
}
