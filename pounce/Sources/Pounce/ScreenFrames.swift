import CoreGraphics
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers

/// Captures the main screen once a second as a JPEG, leaving out this app's own dot and bubble,
/// so the model never reads its own words back off the screen.
final class ScreenFrames {
    static let longestEdge: CGFloat = 1280 // the model's limit; larger frames are scaled down by the server anyway
    static let secondsBetweenFrames = 1.0 // the server silently drops frames sent faster than this

    /// The frame size for a screen of `screenSize` points: scaled down, never up, to fit the longest edge.
    static func frameSize(forScreen screenSize: CGSize) -> CGSize {
        let scale = min(1, longestEdge / max(screenSize.width, screenSize.height))
        return CGSize(width: (screenSize.width * scale).rounded(), height: (screenSize.height * scale).rounded())
    }

    private var loop: Task<Void, Never>?

    /// Calls `onFrame` with each JPEG and the frame size its pixels are in, until `stop`.
    func start(onFrame: @escaping (Data, CGSize) -> Void) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() }) else {
            throw NSError(domain: "ScreenFrames", code: 1, userInfo: [NSLocalizedDescriptionKey: "main display not found"])
        }
        let thisApp = content.applications.filter { $0.processID == getpid() }
        let filter = SCContentFilter(display: display, excludingApplications: thisApp, exceptingWindows: [])
        let size = Self.frameSize(forScreen: CGSize(width: display.width, height: display.height))
        let configuration = SCStreamConfiguration()
        configuration.width = Int(size.width)
        configuration.height = Int(size.height)
        configuration.showsCursor = true

        loop = Task.detached {
            while !Task.isCancelled {
                let started = Date()
                do {
                    let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
                    if let jpeg = Self.jpeg(image) { onFrame(jpeg, CGSize(width: image.width, height: image.height)) }
                } catch {
                    Console.log("screen capture failed: \(error.localizedDescription)")
                }
                let remaining = Self.secondsBetweenFrames - Date().timeIntervalSince(started)
                if remaining > 0 { try? await Task.sleep(for: .seconds(remaining)) }
            }
        }
    }

    func stop() {
        loop?.cancel()
    }

    private static func jpeg(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}
