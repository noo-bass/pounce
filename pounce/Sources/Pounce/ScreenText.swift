import AppKit
import ScreenCaptureKit
import Vision

/// Finds text on screen with Apple's on-device text recognition, for apps that hide their controls from Accessibility
/// (Blender, games, canvases). Boxes are exact screen points, so the model only has to name what it wants.
enum ScreenText {
    struct Match {
        let text: String
        let frame: CGRect // screen points from the top-left of the primary screen
    }

    /// The first recognition in a process takes about 26 s while Vision loads its model; later ones take about 0.2 s.
    /// So this runs one at launch, in the background, before the model ever asks.
    static func warmUp() {
        DispatchQueue.global(qos: .utility).async {
            let started = Date()
            _ = find("warm up")
            // stderr, not the transcript: in --stdin mode stdout carries only replies.
            FileHandle.standardError.write(Data("screen text reader ready after \(Int(Date().timeIntervalSince(started))) s\n".utf8))
        }
    }

    /// Every on-screen occurrence of `query`: whole-line matches first, then lines that contain it. Case is ignored.
    /// Pounce's own windows are left out, so the bubble's own words never match.
    static func find(_ query: String) -> Result<[Match], Error> {
        let wanted = query.trimmingCharacters(in: .whitespaces)
        guard !wanted.isEmpty else { return .success([]) }
        switch captureMainScreen() {
        case .failure(let error):
            return .failure(error)
        case .success(let image):
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = false // control labels are not sentences
            do {
                try VNImageRequestHandler(cgImage: image).perform([request])
            } catch {
                return .failure(error)
            }
            let screenSize = CGDisplayBounds(CGMainDisplayID()).size
            var exact: [Match] = []
            var partial: [Match] = []
            for observation in request.results ?? [] {
                guard let candidate = observation.topCandidates(1).first,
                      let range = candidate.string.range(of: wanted, options: .caseInsensitive),
                      let box = try? candidate.boundingBox(for: range)?.boundingBox
                else { continue }
                // Vision boxes are 0...1 from the bottom-left; the screen is points from the top-left.
                let frame = CGRect(x: box.minX * screenSize.width, y: (1 - box.maxY) * screenSize.height,
                                   width: box.width * screenSize.width, height: box.height * screenSize.height)
                let match = Match(text: candidate.string, frame: frame)
                if candidate.string.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(wanted) == .orderedSame {
                    exact.append(match)
                } else {
                    partial.append(match)
                }
            }
            return .success(exact + partial)
        }
    }

    /// The main screen at full resolution, without this app's windows. Blocks until captured, so call it off the main thread.
    private static func captureMainScreen() -> Result<CGImage, Error> {
        let done = DispatchSemaphore(value: 0)
        var outcome: Result<CGImage, Error> = .failure(NSError(domain: "ScreenText", code: 1,
            userInfo: [NSLocalizedDescriptionKey: "screen capture timed out"]))
        Task.detached {
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                guard let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() }) else {
                    throw NSError(domain: "ScreenText", code: 2, userInfo: [NSLocalizedDescriptionKey: "main display not found"])
                }
                let thisApp = content.applications.filter { $0.processID == getpid() }
                let configuration = SCStreamConfiguration()
                let pixelsPerPoint = Int(NSScreen.screens.first?.backingScaleFactor ?? 2) // full resolution reads small text best
                configuration.width = display.width * pixelsPerPoint
                configuration.height = display.height * pixelsPerPoint
                configuration.showsCursor = false
                let filter = SCContentFilter(display: display, excludingApplications: thisApp, exceptingWindows: [])
                outcome = .success(try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration))
            } catch {
                outcome = .failure(error)
            }
            done.signal()
        }
        _ = done.wait(timeout: .now() + 5)
        return outcome
    }
}
