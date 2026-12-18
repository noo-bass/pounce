import AppKit
import Observation
import SwiftUI

/// Where the dot is and what its bubble says. Positions are screen points from the top-left of the main screen.
@MainActor @Observable
final class PointerState {
    var position: CGPoint
    var bubbleText: String?

    init(position: CGPoint) {
        self.position = position
    }

    /// One command per line: `point <x> <y>`, `say <text>`, `hide`.
    func apply(command line: String) {
        let parts = line.split(separator: " ", maxSplits: 1).map(String.init)
        guard let verb = parts.first else { return }
        let argument = parts.count > 1 ? parts[1] : ""

        switch verb {
        case "point":
            let coordinates = argument.split(separator: " ").compactMap { Double($0) }
            guard coordinates.count == 2 else { return reportError("point needs an x and a y, e.g. point 400 300") }
            position = CGPoint(x: coordinates[0], y: coordinates[1])
        case "say":
            bubbleText = argument
        case "hide":
            bubbleText = nil
        default:
            reportError("unknown command: \(verb). Use point, say or hide.")
        }
    }

    private func reportError(_ message: String) {
        FileHandle.standardError.write(Data((message + "\n").utf8))
    }
}

struct PointerView: View {
    let state: PointerState
    private let dotSize: CGFloat = 18

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Circle()
                .fill(Color.accentColor)
                .overlay(Circle().stroke(.white, lineWidth: 2))
                .frame(width: dotSize, height: dotSize)
                .shadow(radius: 3)

            if let text = state.bubbleText {
                Text(text)
                    .font(.system(size: 14))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                    .frame(maxWidth: 320, alignment: .leading)
                    .transition(.opacity)
            }
        }
        // Centre the dot, not the whole row, on the target point.
        .offset(x: state.position.x - dotSize / 2, y: state.position.y - dotSize / 2)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .animation(.spring(duration: 0.35), value: state.position)
        .animation(.easeOut(duration: 0.15), value: state.bubbleText)
    }
}

@main
struct OverlayApp {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory) // no Dock icon, never steals focus

        // shortcut: covers the main screen only, add one panel per NSScreen when we need multiple displays
        guard let screen = NSScreen.main else { fatalError("No screen found") }
        let state = PointerState(position: CGPoint(x: screen.frame.width / 2, y: screen.frame.height / 2))

        let panel = NSPanel(
            contentRect: screen.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .screenSaver
        panel.ignoresMouseEvents = true // clicks pass through to the apps underneath
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.contentView = NSHostingView(rootView: PointerView(state: state))
        panel.orderFrontRegardless()

        // Read commands from standard input so any other program (the duplex connection, a terminal) can drive the dot.
        Thread.detachNewThread {
            while let line = readLine() {
                Task { @MainActor in state.apply(command: line) }
            }
            Task { @MainActor in NSApplication.shared.terminate(nil) }
        }

        app.run()
    }
}
