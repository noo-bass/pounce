import AppKit
import AVFoundation
import ScreenCaptureKit
import SwiftUI

/// The three macOS permissions Pounce needs, read live so the setup window can tick them off as they are granted.
@MainActor @Observable
final class Permissions {
    private(set) var microphone = false
    private(set) var screenRecording = false
    private(set) var accessibility = false
    var allGranted: Bool { microphone && screenRecording && accessibility }

    init() { refresh() }

    func refresh() {
        microphone = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        screenRecording = CGPreflightScreenCaptureAccess()
        accessibility = AXIsProcessTrusted()
    }

    /// Each asks macOS once with its own prompt; after a refusal macOS only allows changing it in System Settings.
    func requestMicrophone() {
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined else { return openSettings("Privacy_Microphone") }
        AVCaptureDevice.requestAccess(for: .audio) { _ in Task { @MainActor in self.refresh() } }
    }

    // macOS ties these two permissions to the exact signature. A "Pounce" switched on in System Settings may belong to
    // another copy (an older download, or one signed with a different certificate), and then this copy stays blocked.
    // So Allow first forgets whatever macOS holds for this app's name, then asks fresh: macOS shows its own prompt,
    // which leads to the switch that belongs to this copy.

    func requestScreenRecording() {
        forgetPermissionOnce("ScreenCapture")
        // On recent macOS this call registers the app but shows nothing, and the real prompt only comes from an actual
        // capture attempt. Open the settings page too, where Pounce is now listed, so there's always a switch to flip.
        _ = CGRequestScreenCaptureAccess()
        Task.detached { _ = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) }
        openSettings("Privacy_ScreenCapture")
    }

    func requestAccessibility() {
        forgetPermissionOnce("Accessibility")
        _ = AccessibilityTree.isTrusted(promptIfNot: true)
    }

    /// Once per launch only. Screen Recording reads as off until Pounce restarts even after it's switched on, so
    /// forgetting on every press would wipe the switch the user just turned on.
    private var forgottenThisLaunch: Set<String> = []

    private func forgetPermissionOnce(_ service: String) {
        guard forgottenThisLaunch.insert(service).inserted, let bundleId = Bundle.main.bundleIdentifier,
              let reset = try? Process.run(URL(fileURLWithPath: "/usr/bin/tccutil"), arguments: ["reset", service, bundleId])
        else { return }
        reset.waitUntilExit()
    }

    private func openSettings(_ pane: String) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
    }
}

/// The launch screen, shown every time Pounce opens: the three permissions, the Gemini key, and a Launch button
/// that unlocks once everything is ready. `onStart` gets the key to connect with.
enum SetupWindow {
    @MainActor private static var window: NSWindow?
    @MainActor private static var closeObserver: Any?

    @MainActor static func show(permissions: Permissions, onStart: @escaping (String) -> Void) {
        // While this screen is up Pounce is an ordinary app: a Dock icon, Quit Pounce with cmd+Q, and closing the window
        // quits. Otherwise there is no way to quit it here (no Dock icon, and the menu bar paw only appears after Launch).
        NSApp.setActivationPolicy(.regular)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit \(Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Pounce")",
                        action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let appMenuItem = NSMenuItem()
        appMenuItem.submenu = appMenu
        // cmd+V, cmd+C, cmd+X and cmd+A reach a text field only through an Edit menu that has them: without it,
        // pasting the Gemini key does nothing.
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let editMenuItem = NSMenuItem()
        editMenuItem.submenu = editMenu
        NSApp.mainMenu = NSMenu()
        NSApp.mainMenu?.addItem(appMenuItem)
        NSApp.mainMenu?.addItem(editMenuItem)
        var launched = false

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 440, height: 600),
                              styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.level = .normal // macOS's permission prompts and System Settings must be able to come in front of it
        window.isReleasedWhenClosed = false
        let content = NSHostingView(rootView: SetupView(permissions: permissions) { key in
            launched = true
            window.close()
            NSApp.setActivationPolicy(.accessory) // from here Kibby and the menu bar paw are the way back in and out
            onStart(key)
        })
        closeObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { _ in
            if !launched { NSApp.terminate(nil) } // closing the launch screen without launching means "not now"
        }
        window.contentView = content
        window.setContentSize(content.fittingSize)
        window.center()
        self.window = window
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    /// Screen Recording only takes effect in a fresh process. A small shell script waits until this copy has fully quit,
    /// then opens it again (opening it while it is still running would just bring the old one forward).
    @MainActor static func restart() {
        var openArguments = "\"$1\""
        if let terminal = ttyname(STDOUT_FILENO) { // keep the transcript in the same terminal during development
            openArguments = "--stdout \"$2\" --stderr \"$2\" \"$1\""
        }
        let script = "while kill -0 \(getpid()) 2>/dev/null; do sleep 0.1; done; open \(openArguments)"
        let terminalPath = ttyname(STDOUT_FILENO).map { String(cString: $0) } ?? ""
        _ = try? Process.run(URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", script, "relaunch", Bundle.main.bundlePath, terminalPath])
        NSApp.terminate(nil)
    }
}

private struct SetupView: View {
    let permissions: Permissions
    let onStart: (String) -> Void
    @State private var savedKey = KeychainKey.read()
    @State private var typedKey = ""
    @State private var isChangingKey = false
    @State private var keyProblem: String?
    private var keyReady: Bool { savedKey != nil && !isChangingKey }
    private let checkEverySecond = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 16) {
            // Kibby sitting in her bed, laid out like CatPerch in PounceView.
            ZStack(alignment: .topLeading) {
                Artwork.image("bed").resizable().frame(width: 188, height: 125).offset(y: 34)
                Artwork.image("cat-sitting").resizable().frame(width: 100, height: 104)
                    .overlay(alignment: .topLeading) {
                        // Her resting mouth, placed with the same shares of the cat as CatPerch.sittingCat uses.
                        let size = 0.137 * 100.0
                        Artwork.mouth(PointerState.restingMouth).resizable()
                            .frame(width: size, height: size)
                            .offset(x: 0.468 * 100 - size / 2, y: 0.409 * 104 - 0.1 * size)
                    }
                    .offset(x: 39)
            }
            .frame(width: 188, height: 159, alignment: .topLeading)
            .accessibilityLabel("Kibby sitting in her bed")
            VStack(spacing: 4) {
                Text("Hi, I'm Kibby!").font(.system(size: 22, weight: .bold, design: .rounded))
                Text("Let me hear you, see your screen and use your Mac, give me your Gemini key, and I'll pounce.")
                    .font(.system(size: 13, design: .rounded)).multilineTextAlignment(.center)
            }
            .foregroundStyle(Palette.outline)

            VStack(spacing: 10) {
                row("Microphone", why: "To hear what you ask", symbol: "mic.fill",
                    granted: permissions.microphone, allow: permissions.requestMicrophone)
                row("Screen Recording", why: "To see your screen, once a second", symbol: "rectangle.dashed",
                    granted: permissions.screenRecording, allow: permissions.requestScreenRecording)
                row("Accessibility", why: "To press buttons, click and type", symbol: "hand.point.up.left.fill",
                    granted: permissions.accessibility, allow: permissions.requestAccessibility)
            }

            if !permissions.screenRecording || !permissions.accessibility {
                Text("Already switched on in System Settings? That switch may belong to another copy of Pounce. Press Allow, then switch Pounce on again.")
                    .font(.system(size: 12, design: .rounded)).foregroundStyle(Palette.outline).multilineTextAlignment(.center)
            }

            if !permissions.screenRecording {
                HStack {
                    Text("After turning on Screen Recording, restart Pounce so it takes effect.")
                        .font(.system(size: 12, design: .rounded)).foregroundStyle(Palette.outline)
                    Button("Restart Pounce") { SetupWindow.restart() }
                }
            }

            keySection

            Button { if let savedKey { onStart(savedKey) } } label: {
                Text("Launch Kibby").font(.system(size: 14, weight: .semibold, design: .rounded)).frame(maxWidth: .infinity)
            }
            .controlSize(.large)
            .buttonStyle(.borderedProminent)
            .tint(Palette.outline)
            .disabled(!permissions.allGranted || !keyReady)
            .keyboardShortcut(.defaultAction)
        }
        .padding(28)
        .frame(width: 440)
        .background(Palette.cloud)
        .onReceive(checkEverySecond) { _ in permissions.refresh() }
    }

    private var keySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Image(systemName: "key.fill").font(.system(size: 16)).frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Gemini API key").font(.system(size: 14, weight: .semibold, design: .rounded))
                    Text(keyReady ? "Saved in your Keychain" : "Kept in your Keychain, never in a file")
                        .font(.system(size: 12, design: .rounded)).opacity(0.8)
                }
                Spacer()
                if keyReady {
                    Button("Change") { isChangingKey = true; typedKey = "" }
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 20)).accessibilityLabel("Saved")
                }
            }
            if !keyReady {
                HStack {
                    SecureField("Paste your key", text: $typedKey).textFieldStyle(.roundedBorder).onSubmit(saveKey)
                    Button("Save", action: saveKey).disabled(typedKey.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                HStack(spacing: 4) {
                    Text("No key yet?").opacity(0.8)
                    Link("Get one from Google AI Studio", destination: URL(string: "https://aistudio.google.com/apikey")!)
                }
                .font(.system(size: 12, design: .rounded))
                if let keyProblem { Text(keyProblem).font(.system(size: 12, design: .rounded)).foregroundStyle(.red) }
            }
        }
        .foregroundStyle(Palette.outline)
        .padding(12)
        .background(.white.opacity(0.6), in: RoundedRectangle(cornerRadius: 12))
    }

    private func saveKey() {
        let key = typedKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        guard KeychainKey.save(key) else { keyProblem = "The Keychain refused to save it. Try again?"; return }
        savedKey = key
        typedKey = ""
        isChangingKey = false
        keyProblem = nil
    }

    private func row(_ name: String, why: String, symbol: String, granted: Bool, allow: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 16)).frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.system(size: 14, weight: .semibold, design: .rounded))
                Text(why).font(.system(size: 12, design: .rounded)).opacity(0.8)
            }
            Spacer()
            if granted {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 20)).accessibilityLabel("Allowed")
            } else {
                Button("Allow", action: allow)
            }
        }
        .foregroundStyle(Palette.outline)
        .padding(12)
        .background(.white.opacity(0.6), in: RoundedRectangle(cornerRadius: 12))
    }
}
