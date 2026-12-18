import AppKit
import SwiftUI

/// The paw on every screen but the main one. Kibby sits on the main screen, in the main window; these see-through
/// windows only draw the paw, so it stays visible when it reaches across to another screen.
enum PawPanels {
    // shortcut: built once at launch, so a screen plugged in later gets no paw until Pounce restarts
    @MainActor static func forOtherScreens(state: PointerState) -> [NSPanel] {
        NSScreen.screens.dropFirst().compactMap { screen in
            guard let displayId = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else { return nil }
            let panel = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.level = .screenSaver
            panel.ignoresMouseEvents = true // clicks pass through to the apps underneath
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            panel.setFrame(screen.frame, display: false)
            // The paw's position is in whole-desktop points; this window's top-left is the screen's top-left.
            panel.contentView = NSHostingView(rootView: PawView(state: state, screenOrigin: CGDisplayBounds(displayId).origin))
            return panel
        }
    }
}

/// Mirrors the paw in PounceView: same images, size, fingertip and spring.
private struct PawView: View {
    let state: PointerState
    let screenOrigin: CGPoint
    private let pawSize: CGFloat = 44
    private let pawTip = CGPoint(x: 0.199, y: 0.097) // where the fingertip is in paw-pointing.png, from prepare_assets.py

    var body: some View {
        Artwork.image(state.isPawOpen ? "paw-open" : "paw-pointing")
            .resizable()
            .frame(width: pawSize, height: pawSize)
            .offset(x: state.position.x - screenOrigin.x - pawTip.x * pawSize,
                    y: state.position.y - screenOrigin.y - pawTip.y * pawSize)
            .animation(.spring(duration: 0.35), value: state.position)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
