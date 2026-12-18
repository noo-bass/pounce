import AppKit
import AVFoundation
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

    func requestScreenRecording() {
        if !CGRequestScreenCaptureAccess() { openSettings("Privacy_ScreenCapture") }
    }

    func requestAccessibility() {
        if !AccessibilityTree.isTrusted(promptIfNot: true) { openSettings("Privacy_Accessibility") }
    }

    private func openSettings(_ pane: String) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
    }
}

/// A floating "set up Pounce" window, shown at launch until every permission is granted.
enum SetupWindow {
    @MainActor private static var window: NSWindow?

    @MainActor static func show(permissions: Permissions, onStart: @escaping () -> Void) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 440, height: 470),
                              styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.level = .floating
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: SetupView(permissions: permissions) {
            window.close()
            onStart()
        })
        window.center()
        self.window = window
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    /// Screen Recording only takes effect in a fresh process. Reopens the app, keeping its output in the same terminal.
    @MainActor static func restart() {
        var arguments = ["-n", Bundle.main.bundlePath]
        if let terminal = ttyname(STDOUT_FILENO) {
            let path = String(cString: terminal)
            arguments = ["-n", "--stdout", path, "--stderr", path, Bundle.main.bundlePath]
        }
        _ = try? Process.run(URL(fileURLWithPath: "/usr/bin/open"), arguments: arguments)
        NSApp.terminate(nil)
    }
}

private struct SetupView: View {
    let permissions: Permissions
    let onStart: () -> Void
    private let checkEverySecond = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 16) {
            Artwork.image("cat-sitting").resizable().frame(width: 96, height: 100)
            VStack(spacing: 4) {
                Text("Let's set up Pounce").font(.system(size: 22, weight: .bold, design: .rounded))
                Text("Pounce needs three permissions to hear you, see your screen and use your Mac.")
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

            if !permissions.screenRecording {
                HStack {
                    Text("After turning on Screen Recording, restart Pounce so it takes effect.")
                        .font(.system(size: 12, design: .rounded)).foregroundStyle(Palette.outline)
                    Button("Restart Pounce") { SetupWindow.restart() }
                }
            }

            Button(action: onStart) {
                Text("Start Pounce").font(.system(size: 14, weight: .semibold, design: .rounded)).frame(maxWidth: .infinity)
            }
            .controlSize(.large)
            .buttonStyle(.borderedProminent)
            .tint(Palette.outline)
            .disabled(!permissions.allGranted)
        }
        .padding(28)
        .frame(width: 440)
        .background(Palette.cloud)
        .onReceive(checkEverySecond) { _ in permissions.refresh() }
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
