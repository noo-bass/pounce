import AppKit
import SwiftUI

/// Hover over Kibby and a small × appears at the top-right of the bed; click it and Kibby says goodbye and Pounce quits.
///
/// The cat's own window lets every click through to the apps below, so the × lives in a tiny window of its own that is
/// only on screen while the pointer is over Kibby. The rest of the time nothing of Pounce can catch a click.
@MainActor
final class KibbyGoodbye {
    // shortcut: mirrors CatPerch in PounceView (36 pt under the top, bedSize 188 wide, plus bedDrop: 159 tall); expose the
    // perch frame from PounceView if the cat's size changes
    private static let perchTop: CGFloat = 36
    private static let perchSize = CGSize(width: 188, height: 159)
    private static let buttonSize: CGFloat = 26

    private let state: PointerState
    private let button: NSPanel
    private var watcher: Timer?
    private var isSayingGoodbye = false

    init(state: PointerState) {
        self.state = state
        button = NSPanel(contentRect: NSRect(x: 0, y: 0, width: Self.buttonSize, height: Self.buttonSize),
                         styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        button.isOpaque = false
        button.backgroundColor = .clear
        button.hasShadow = false
        button.level = .screenSaver + 1 // above the cat's own window
        button.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        button.contentView = NSHostingView(rootView: GoodbyeButton { [weak self] in self?.sayGoodbye() })
    }

    func start() {
        watcher = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.showButtonIfHovering() }
        }
    }

    private func showButtonIfHovering() {
        guard !isSayingGoodbye, let screen = NSScreen.screens.first else { return button.orderOut(nil) }
        // AppKit's window and pointer positions count up from the bottom of the screen.
        let perch = CGRect(x: screen.frame.midX - Self.perchSize.width / 2, y: screen.frame.maxY - Self.perchTop - Self.perchSize.height,
                           width: Self.perchSize.width, height: Self.perchSize.height)
        if perch.contains(NSEvent.mouseLocation) {
            button.setFrameOrigin(CGPoint(x: perch.maxX - Self.buttonSize, y: perch.maxY - Self.buttonSize))
            button.orderFrontRegardless()
        } else {
            button.orderOut(nil)
        }
    }

    private func sayGoodbye() {
        isSayingGoodbye = true
        button.orderOut(nil)
        Console.log("goodbye from Kibby")
        state.say("Bye bye! *meow*")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { NSApplication.shared.terminate(nil) } // time to read it
    }
}

private struct GoodbyeButton: View {
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 11, weight: .heavy))
                .foregroundStyle(Palette.cloud)
                .frame(width: 22, height: 22)
                .background(Palette.outline.opacity(isHovered ? 1 : 0.85), in: Circle())
                .overlay(Circle().stroke(Palette.cloud, lineWidth: 1.5))
                .scaleEffect(isHovered ? 1.12 : 1)
        }
        .buttonStyle(.plain)
        .frame(width: 26, height: 26)
        .onHover { isHovered = $0 }
        .animation(.spring(duration: 0.2), value: isHovered)
        .help("Say goodbye to Kibby")
        .accessibilityLabel("Say goodbye to Kibby and quit")
    }
}
