import CoreGraphics
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers

/// Captures the screen you're working on once a second as a JPEG, following you when you move to another screen.
/// Pounce's own windows are left out, so the model never reads Kibby's words back off the screen.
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
        _ = try await Self.capturePlan(for: ActiveDisplay.current()) // fails here, before streaming, if capture isn't allowed
        loop = Task.detached {
            var streaming: ActiveDisplay.Display?
            var plan: (filter: SCContentFilter, configuration: SCStreamConfiguration)?
            while !Task.isCancelled {
                let started = Date()
                do {
                    let display = ActiveDisplay.current()
                    if display != streaming || plan == nil {
                        plan = try await Self.capturePlan(for: display)
                        if streaming != nil { Console.log("now watching \(display.name)") }
                        streaming = display
                    }
                    guard let plan else { continue }
                    let captured = try await SCScreenshotManager.captureImage(contentFilter: plan.filter, configuration: plan.configuration)
                    // Numbered tags on everything clickable, for click_element. Only on the model's copy of the frame.
                    let image = ElementMarks.draw(ElementMarks.collect(on: display.bounds), on: captured, display: display.bounds)
                    if let jpeg = Self.jpeg(image) {
                        ActiveDisplay.watched = display // the model's next positions refer to this screen
                        onFrame(jpeg, CGSize(width: image.width, height: image.height))
                    }
                } catch {
                    Console.log("screen capture failed: \(error.localizedDescription)")
                }
                let remaining = Self.secondsBetweenFrames - Date().timeIntervalSince(started)
                if remaining > 0 { try? await Task.sleep(for: .seconds(remaining)) }
            }
        }
    }

    /// What to capture for one screen: that display without Pounce's windows, at the model's frame size.
    static func capturePlan(for display: ActiveDisplay.Display, pixelsPerPoint: Int = 0) async throws
        -> (filter: SCContentFilter, configuration: SCStreamConfiguration) {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let shareable = content.displays.first(where: { $0.displayID == display.id }) else {
            throw NSError(domain: "ScreenFrames", code: 1, userInfo: [NSLocalizedDescriptionKey: "\(display.name) is not available to capture"])
        }
        let thisApp = content.applications.filter { $0.processID == getpid() }
        let configuration = SCStreamConfiguration()
        if pixelsPerPoint > 0 { // full resolution, for reading text
            configuration.width = shareable.width * pixelsPerPoint
            configuration.height = shareable.height * pixelsPerPoint
            configuration.showsCursor = false
        } else {
            let size = frameSize(forScreen: CGSize(width: shareable.width, height: shareable.height))
            configuration.width = Int(size.width)
            configuration.height = Int(size.height)
            configuration.showsCursor = true
        }
        return (SCContentFilter(display: shareable, excludingApplications: thisApp, exceptingWindows: []), configuration)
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
