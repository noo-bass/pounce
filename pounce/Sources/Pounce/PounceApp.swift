import AppKit
import ScreenCaptureKit
import Observation
import SwiftUI

/// What the cat and paw are doing. Positions are screen points from the top-left of the primary screen,
/// the same space the Accessibility API reports element positions in.
@MainActor @Observable
final class PointerState {
    static let secondsBeforeResting = 5.0
    private static let secondsPerLetter = 0.07 // about the pace of speech, so the mouth keeps up with the words
    private static let mostLettersBehind = 30 // drop older letters rather than mouth words long after they were said

    /// Where the paw points. Moving it wakes the cat and makes the paw open briefly where it lands.
    var position: CGPoint {
        didSet { wake(); flashOpenPaw() }
    }
    private(set) var bubbleText: String?
    private(set) var mouthShape = PointerState.restingMouth
    private(set) var isResting = false
    private(set) var isPawOpen = false
    private var lettersToMouth: [Character] = []
    private var lastActivity = Date()
    private var pawFlash: Task<Void, Never>?

    init(position: CGPoint) {
        self.position = position
        Timer.scheduledTimer(withTimeInterval: Self.secondsPerLetter, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    /// Shows the model's words so far in this turn; the mouth then shapes each new letter.
    func say(_ fullText: String) {
        let alreadyShown = bubbleText ?? ""
        lettersToMouth += fullText.hasPrefix(alreadyShown) ? Array(fullText.dropFirst(alreadyShown.count)) : Array(fullText)
        lettersToMouth = Array(lettersToMouth.suffix(Self.mostLettersBehind))
        bubbleText = fullText
        wake()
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
            say(argument)
        case "hide":
            bubbleText = nil
        default:
            reportError("unknown command: \(verb). Use point, say or hide.")
        }
    }

    private func tick() {
        if lettersToMouth.isEmpty {
            mouthShape = Self.restingMouth
            if !isResting, Date().timeIntervalSince(lastActivity) > Self.secondsBeforeResting {
                isResting = true
                bubbleText = nil
            }
        } else {
            mouthShape = Self.mouthShape(for: lettersToMouth.removeFirst())
        }
    }

    private func wake() {
        lastActivity = Date()
        isResting = false
    }

    private func flashOpenPaw() {
        pawFlash?.cancel()
        pawFlash = Task {
            try? await Task.sleep(for: .seconds(0.3)) // as the paw's glide to the target finishes
            guard !Task.isCancelled else { return }
            isPawOpen = true
            try? await Task.sleep(for: .seconds(0.3))
            isPawOpen = false
        }
    }

    // MARK: Mouth shapes

    /// Index into the 4 by 4 mouth sheet, read left to right, top to bottom.
    static let restingMouth = 0

    /// A rough mouth shape for a letter. We only have the text, not the sound, so this is spelling, not phonetics.
    static func mouthShape(for letter: Character) -> Int {
        switch letter.lowercased().first ?? " " {
        case "m", "b", "p": 1 // lips together
        case "l": 3 // tongue
        case "f", "v": 6 // teeth on lip
        case "s", "z", "c", "x", "j": 7 // teeth showing, wide
        case "t", "d", "n", "k", "g", "h", "r", "y": 2
        case "a": 10 // wide open
        case "e": 11
        case "i": 12
        case "o": 13 // tall round
        case "u", "w", "q": 14 // small round
        case let other where other.isLetter: 5
        default: restingMouth // spaces and punctuation close the mouth
        }
    }

    private func reportError(_ message: String) {
        FileHandle.standardError.write(Data((message + "\n").utf8))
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

/// The Gemini key saved from the launch screen; for development, GEMINI_API_KEY from the environment or the nearest
/// .env above the app (the repo root when run from a checkout).
func geminiApiKey() -> String? {
    if let key = KeychainKey.read() { return key }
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

    @objc func stopActions() {
        StopRequest.stop()
    }

    func applicationWillTerminate(_ notification: Notification) {
        conversation?.stop()
        ComputerActions.releaseHeldInputs()
    }
}

@main
struct PounceApp {
    @MainActor static let delegate = AppDelegate()

    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory) // no Dock icon, never steals focus
        app.delegate = delegate

        // shortcut: covers the primary screen only, add one panel per NSScreen when we need multiple displays
        guard let screen = NSScreen.screens.first else { fatalError("No screen found") }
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
        panel.contentView = NSHostingView(rootView: PounceView(state: state))
        let goodbye = KibbyGoodbye(state: state)
        delegate.keepAlive.append(goodbye)
        // Floating Kibby and her goodbye button appear once the conversation starts, not over the launch screen.
        let pawPanels = PawPanels.forOtherScreens(state: state)
        let showFloatingKibby = {
            panel.orderFrontRegardless()
            pawPanels.forEach { $0.orderFrontRegardless() }
            goodbye.start()
        }

        for signalNumber in [SIGINT, SIGTERM] {
            signal(signalNumber, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: signalNumber, queue: .main)
            source.setEventHandler { NSApplication.shared.terminate(nil) }
            source.resume()
            delegate.keepAlive.append(source)
        }

        if !CommandLine.arguments.contains("--check-devices") { ScreenText.warmUp() }
        if let escapeWatcher = StopRequest.listenForDoubleEscape() { delegate.keepAlive.append(escapeWatcher as AnyObject) }
        if CommandLine.arguments.contains("--stdin") {
            showFloatingKibby()
            readCommandsFromStandardInput(state: state)
        } else if CommandLine.arguments.contains("--check-devices") {
            Task { await checkDevices() }
        } else {
            startConversation(state: state, showFloatingKibby: showFloatingKibby)
        }
        app.run()
    }

    @MainActor private static func startConversation(state: PointerState, showFloatingKibby: @escaping () -> Void) {
        // A .env or GEMINI_API_KEY from development counts as a saved key, so it shows as ready on the launch screen.
        if KeychainKey.read() == nil, let developmentKey = geminiApiKey() { KeychainKey.save(developmentKey) }
        Console.log("waiting on the launch screen")
        SetupWindow.show(permissions: Permissions()) { apiKey in
            showFloatingKibby()
            beginConversation(apiKey: apiKey, state: state)
        }
    }

    @MainActor private static func beginConversation(apiKey: String, state: PointerState) {
        let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "pawprint.fill", accessibilityDescription: "Pounce")
        let menu = NSMenu()
        let stopItem = menu.addItem(withTitle: "Stop what it's doing (Esc Esc)", action: #selector(AppDelegate.stopActions), keyEquivalent: "")
        stopItem.target = delegate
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

    /// Captures the watched screen as the model's frame, with element tags drawn on, and saves it as a PNG.
    private static func saveMarkedFrame(to path: String) -> String {
        let display = ActiveDisplay.current()
        let done = DispatchSemaphore(value: 0)
        var reply = "error capture timed out"
        Task.detached {
            do {
                let plan = try await ScreenFrames.capturePlan(for: display)
                let captured = try await SCScreenshotManager.captureImage(contentFilter: plan.filter, configuration: plan.configuration)
                let started = Date()
                let marks = ElementMarks.collect(on: display.bounds)
                let image = ElementMarks.draw(marks, on: captured, display: display.bounds)
                let seconds = Date().timeIntervalSince(started)
                let destination = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, "public.png" as CFString, 1, nil)!
                CGImageDestinationAddImage(destination, image, nil)
                CGImageDestinationFinalize(destination)
                reply = "ok \(marks.count) tags in \(String(format: "%.2f", seconds))s on \(display.name), saved to \(path)"
            } catch {
                reply = "error \(error.localizedDescription)"
            }
            done.signal()
        }
        _ = done.wait(timeout: .now() + 10)
        return reply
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
                let ticket = StopRequest.ticket()
                if verb == "point_at" {
                    actionQueue.async { reply(ModelFunctions.run(verb, arguments: ["label": argument], positionsOnGrid: false, ticket: ticket, showTarget: showTarget)) }
                } else if verb == "marked_frame" { // test: save the tagged frame the model would see, e.g. marked_frame /tmp/f.png
                    actionQueue.async { reply(saveMarkedFrame(to: argument)) }
                } else if verb == "stop" {
                    StopRequest.stop() // straight away, not queued: the same as pressing Escape twice
                } else if ["point", "say", "hide"].contains(verb) {
                    Task { @MainActor in state.apply(command: line) }
                } else {
                    let arguments = (try? JSONSerialization.jsonObject(with: Data(argument.utf8))) as? [String: Any]
                    actionQueue.async {
                        guard argument.isEmpty || arguments != nil else { return reply("error \(verb) input is not a JSON object") }
                        reply(ModelFunctions.run(verb, arguments: arguments ?? [:], positionsOnGrid: false, ticket: ticket, showTarget: showTarget))
                    }
                }
            }
            actionQueue.sync {} // let queued actions finish and reply before quitting
            Task { @MainActor in NSApplication.shared.terminate(nil) }
        }
    }
}
