import AppKit
import ApplicationServices
import CoreText

/// Numbered tags on everything clickable in the focused window, drawn onto the video frames the model sees (never on
/// the real screen). The model then names a number with click_element instead of guessing a position.
///
/// Many sites (Instagram especially) give thumbnails, story circles and icons no name, so they can't be pressed by name,
/// and position guesses on a 1-frame-per-second video miss. Every element gets a number whether or not it has a name.
enum ElementMarks {
    struct Mark {
        let number: Int
        let element: AXUIElement
        let role: String
        let label: String?
        let frame: CGRect // whole-desktop points
    }

    /// Roles worth a tag: things you click, type into or choose. Images are included because thumbnails often are links
    /// in all but name.
    private static let clickableRoles: Set<String> = [
        "AXButton", "AXLink", "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXMenuButton", "AXComboBox",
        "AXTextField", "AXTextArea", "AXSearchField", "AXSecureTextField", "AXMenuItem", "AXMenuBarItem", "AXTab",
        "AXDisclosureTriangle", "AXSlider", "AXIncrementor", "AXImage", "AXCell", "AXSwitch", "AXToggle",
    ]
    private static let mostMarks = 150 // beyond this the tags cover the picture they're meant to explain
    private static let smallestSide: CGFloat = 6

    private static let lock = NSLock()
    nonisolated(unsafe) private static var latest: [Int: Mark] = [:]
    /// Set by every action, cleared by the next frame. A click usually changes the page, so the numbers on the frame
    /// before it may now point at something else: the model once pressed the same number twice in a row, and the second
    /// press opened the wrong search result.
    nonisolated(unsafe) private static var actedSinceLastFrame = false

    static func noteAction() { lock.withLock { actedSinceLastFrame = true } }

    /// The marks on the frame the model saw last, or nil with the reason they can't be used.
    static func mark(numbered number: Int) -> Result<Mark, ElementMarksError> {
        lock.withLock {
            if actedSinceLastFrame { return .failure(.staleAfterAction) }
            guard let mark = latest[number] else { return .failure(.noSuchTag) }
            return .success(mark)
        }
    }

    enum ElementMarksError: Error { case staleAfterAction, noSuchTag }

    /// Finds the clickable elements of the focused window that are visible on `display`, numbered in reading order.
    static func collect(on display: CGRect, maximumVisited: Int = 5000) -> [Mark] {
        guard let app = AccessibilityTree.frontmostApp(), app.processIdentifier != getpid(),
              let window = AccessibilityTree.attribute(AccessibilityTree.appElement(app), kAXFocusedWindowAttribute)
        else { return [] }
        let windowElement = window as! AXUIElement
        guard let windowFrame = AccessibilityTree.frame(of: windowElement) else { return [] }
        let visible = windowFrame.intersection(display)
        guard !visible.isNull else { return [] }

        var found: [(element: AXUIElement, role: String, label: String?, frame: CGRect)] = []
        // Each entry carries the frame of the nearest marked ancestor: a link wrapping an image and a caption gets
        // one tag, not three.
        var toVisit: [(AXUIElement, CGRect?)] = [(windowElement, nil)]
        var visitedCount = 0
        while let (element, markedAncestor) = toVisit.popLast(), visitedCount < maximumVisited {
            visitedCount += 1
            // Skip whatever is scrolled out of sight, children included: a long comment thread below the fold
            // otherwise uses up the whole budget before the walk reaches the sidebar on screen.
            if let frame = AccessibilityTree.frame(of: element), frame.width > 0, frame.height > 0, !frame.intersects(visible) { continue }
            var ancestorForChildren = markedAncestor
            if let role = AccessibilityTree.stringAttribute(element, kAXRoleAttribute), clickableRoles.contains(role),
               let frame = AccessibilityTree.frame(of: element)?.intersection(visible), !frame.isNull,
               frame.width >= smallestSide, frame.height >= smallestSide,
               !(markedAncestor.map { $0.insetBy(dx: -2, dy: -2).contains(frame) } ?? false) {
                found.append((element, role, AccessibilityTree.label(of: element), frame))
                ancestorForChildren = frame
            }
            for child in AccessibilityTree.children(of: element).reversed() { toVisit.append((child, ancestorForChildren)) }
        }
        // Reading order: rows from the top, left to right within a row.
        let ordered = found.sorted { a, b in
            abs(a.frame.minY - b.frame.minY) > 8 ? a.frame.minY < b.frame.minY : a.frame.minX < b.frame.minX
        }
        return ordered.prefix(mostMarks).enumerated().map { index, item in
            Mark(number: index + 1, element: item.element, role: item.role, label: item.label, frame: item.frame)
        }
    }

    /// Draws the tags on a frame of `display` and makes these marks the ones click_element refers to.
    static func draw(_ marks: [Mark], on image: CGImage, display: CGRect) -> CGImage {
        lock.withLock {
            latest = Dictionary(uniqueKeysWithValues: marks.map { ($0.number, $0) })
            actedSinceLastFrame = false
        }
        guard !marks.isEmpty,
              let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return image }
        let size = CGSize(width: image.width, height: image.height)
        context.draw(image, in: CGRect(origin: .zero, size: size))
        let scale = CGFloat(image.width) / display.width
        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, 11, nil)
        for mark in marks {
            // Frame pixels from the top-left; CGContext counts up from the bottom.
            let box = CGRect(x: (mark.frame.minX - display.minX) * scale, y: (mark.frame.minY - display.minY) * scale,
                             width: mark.frame.width * scale, height: mark.frame.height * scale)
            let text = NSAttributedString(string: "\(mark.number)", attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(red: 1, green: 1, blue: 1, alpha: 1),
            ])
            let line = CTLineCreateWithAttributedString(text)
            let textWidth = CTLineGetTypographicBounds(line, nil, nil, nil)
            let tag = CGRect(x: box.minX, y: size.height - box.minY - 13, width: textWidth + 5, height: 13)
            context.setStrokeColor(CGColor(red: 0.85, green: 0.1, blue: 0.45, alpha: 0.7))
            context.setLineWidth(1)
            context.stroke(CGRect(x: box.minX, y: size.height - box.maxY, width: box.width, height: box.height))
            context.setFillColor(CGColor(red: 0.85, green: 0.1, blue: 0.45, alpha: 0.9))
            context.fill(tag)
            context.textPosition = CGPoint(x: tag.minX + 2.5, y: tag.minY + 3)
            CTLineDraw(line, context)
        }
        return context.makeImage() ?? image
    }
}
