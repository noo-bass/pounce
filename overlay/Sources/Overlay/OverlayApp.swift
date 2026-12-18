import AppKit
import Observation
import SwiftUI

/// Where the dot is and what its bubble says. Positions are screen points from the top-left of the primary screen,
/// the same space the Accessibility API reports element positions in.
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

/// Handles `point_at <label>`: finds the element, moves the dot to its centre, and returns one reply line.
func pointAt(label query: String, near: CGPoint?, showTarget: (CGPoint) -> Void) -> String {
    guard AccessibilityTree.isTrusted(promptIfNot: false) else {
        return "error accessibility permission not granted: allow this app in System Settings > Privacy & Security > Accessibility"
    }
    let elements = AccessibilityTree.labelledElements()
    guard let match = AccessibilityTree.closestFirst(AccessibilityTree.matches(for: query, in: elements), near: near, frame: \.frame).first else {
        switch AppActions.findOnScreen(query, near: near, elements: elements) {
        case .failure(let reply): return reply.message
        case .success(let found):
            let centre = CGPoint(x: found.match.frame.midX, y: found.match.frame.midY)
            showTarget(centre)
            return "pointed at the text \"\(oneLine(found.match.text))\" read off the screen, at \(Int(centre.x)) \(Int(centre.y))\(found.note)"
        }
    }
    let centre = CGPoint(x: match.frame.midX, y: match.frame.midY)
    showTarget(centre)
    return "pointed \(match.role) \"\(oneLine(match.label))\" at \(Int(centre.x)) \(Int(centre.y))"
}

/// Labels can hold whole paragraphs; replies must stay one short line.
func oneLine(_ text: String) -> String {
    String(text.split(whereSeparator: \.isNewline).joined(separator: " ").prefix(80))
}

/// Written straight to the file handle: print() is buffered when stdout is a pipe, so replies would arrive late.
func reply(_ line: String) {
    FileHandle.standardOutput.write(Data((line + "\n").utf8))
}

/// GEMINI_API_KEY from the environment, or from the nearest .env above the app (the repo root when run from a checkout).
func geminiApiKey() -> String? {
    if let key = ProcessInfo.processInfo.environment["GEMINI_API_KEY"], !key.isEmpty { return key }
    var directory = Bundle.main.bundleURL
    while directory.path != "/" {
        if let text = try? String(contentsOf: directory.appendingPathComponent(".env"), encoding: .utf8) {
            for line in text.split(whereSeparator: \.isNewline) where line.hasPrefix("GEMINI_API_KEY=") {
                let key = line.dropFirst("GEMINI_API_KEY=".count).trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
                if !key.isEmpty { return key }
            }
        }
        directory.deleteLastPathComponent()
    }
    return nil
}

/// Hangs up and lets go of any held keys however the app is quit: the menu, Ctrl+C, or `kill`.
final class AppDelegate: NSObject, NSApplicationDelegate {
    var conversation: Conversation?
    var keepAlive: [AnyObject] = []

    func applicationWillTerminate(_ notification: Notification) {
        conversation?.stop()
        ComputerActions.releaseHeldInputs()
    }
}

@main
struct OverlayApp {
    @MainActor static let delegate = AppDelegate()

    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory) // no Dock icon, never steals focus
        app.delegate = delegate

        // shortcut: covers the primary screen only, add one panel per NSScreen when we need multiple displays
        guard let screen = NSScreen.screens.first else { fatalError("No screen found") }
        _ = AccessibilityTree.isTrusted(promptIfNot: true) // asks for the permission once, on first launch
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

        for signalNumber in [SIGINT, SIGTERM] {
            signal(signalNumber, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: signalNumber, queue: .main)
            source.setEventHandler { NSApplication.shared.terminate(nil) }
            source.resume()
            delegate.keepAlive.append(source)
        }

        if !CommandLine.arguments.contains("--check-devices") { ScreenText.warmUp() }
        if CommandLine.arguments.contains("--stdin") {
            readCommandsFromStandardInput(state: state)
        } else if CommandLine.arguments.contains("--check-devices") {
            Task { await checkDevices() }
        } else {
            startConversation(state: state)
        }
        app.run()
    }

    @MainActor private static func startConversation(state: PointerState) {
        guard let apiKey = geminiApiKey() else {
            Console.log("GEMINI_API_KEY is not set. Add GEMINI_API_KEY=your-key to .env at the repo root.\n")
            exit(1)
        }
        let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "circle.circle.fill", accessibilityDescription: "Overlay")
        let menu = NSMenu()
        menu.addItem(withTitle: "Hang up and quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
        delegate.keepAlive.append(statusItem)

        let conversation = Conversation(apiKey: apiKey, state: state)
        delegate.conversation = conversation
        Task { await conversation.start() }
    }

    /// Captures one second of screen and microphone without connecting, to check permissions and formats.
    private static func checkDevices() async {
        let screen = ScreenFrames()
        let microphone = Microphone()
        do {
            try await screen.start { jpeg, frameSize in
                Console.log("screen frame: \(Int(frameSize.width))x\(Int(frameSize.height)), \(jpeg.count) bytes of JPEG")
            }
            try await microphone.start { chunk in
                let loudest = chunk.withUnsafeBytes { $0.bindMemory(to: Int16.self).map { abs(Int($0)) }.max() ?? 0 }
                Console.log("microphone chunk: \(chunk.count) bytes, loudest sample \(loudest)")
            }
            try await Task.sleep(for: .seconds(1.05))
        } catch {
            Console.log("check failed: \(error.localizedDescription)")
        }
        screen.stop()
        microphone.stop()
        Console.log("done\n")
        exit(0)
    }

    /// Test mode: one command per line, `point_at <label>` or `<function> <json input>` with screen-point coordinates,
    /// each answered with one line. Quits when input ends.
    @MainActor private static func readCommandsFromStandardInput(state: PointerState) {
        let actionQueue = DispatchQueue(label: "computer-actions") // one at a time, in order, so replies match requests
        let showTarget: (CGPoint) -> Void = { target in Task { @MainActor in state.position = target } }
        Thread.detachNewThread {
            while let line = readLine() {
                let verb = String(line.prefix { $0 != " " })
                let argument = String(line.dropFirst(verb.count + 1))
                if verb == "point_at" {
                    actionQueue.async { reply(ModelFunctions.run(verb, arguments: ["label": argument], positionsOnGrid: false, showTarget: showTarget)) }
                } else if ["point", "say", "hide"].contains(verb) {
                    Task { @MainActor in state.apply(command: line) }
                } else {
                    let arguments = (try? JSONSerialization.jsonObject(with: Data(argument.utf8))) as? [String: Any]
                    actionQueue.async {
                        guard argument.isEmpty || arguments != nil else { return reply("error \(verb) input is not a JSON object") }
                        reply(ModelFunctions.run(verb, arguments: arguments ?? [:], positionsOnGrid: false, showTarget: showTarget))
                    }
                }
            }
            actionQueue.sync {} // let queued actions finish and reply before quitting
            Task { @MainActor in NSApplication.shared.terminate(nil) }
        }
    }
}
