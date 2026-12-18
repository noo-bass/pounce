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
        let display = ActiveDisplay.watched // the screen the model is looking at
        switch capture(display) {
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
            let screen = display.bounds
            var exact: [Match] = []
            var partial: [Match] = []
            for observation in request.results ?? [] {
                guard let candidate = observation.topCandidates(1).first,
                      let range = candidate.string.range(of: wanted, options: .caseInsensitive),
                      let box = try? candidate.boundingBox(for: range)?.boundingBox
                else { continue }
                // Vision boxes are 0...1 from the bottom-left; the screen is points from the top-left.
                let frame = CGRect(x: screen.minX + box.minX * screen.width, y: screen.minY + (1 - box.maxY) * screen.height,
                                   width: box.width * screen.width, height: box.height * screen.height)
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

    /// One screen at full resolution, without this app's windows. Blocks until captured, so call it off the main thread.
    private static func capture(_ display: ActiveDisplay.Display) -> Result<CGImage, Error> {
        let done = DispatchSemaphore(value: 0)
        var outcome: Result<CGImage, Error> = .failure(NSError(domain: "ScreenText", code: 1,
            userInfo: [NSLocalizedDescriptionKey: "screen capture timed out"]))
        Task.detached {
            do {
                // The screen's own resolution: 2 for a Retina screen, 1 for most external ones. Doubling a 1x ultrawide
                // made a 6880x2880 image, on which Vision found no text at all.
                let pixelWidth = CGDisplayCopyDisplayMode(display.id)?.pixelWidth ?? Int(display.bounds.width)
                let pixelsPerPoint = max(1, Int((Double(pixelWidth) / display.bounds.width).rounded()))
                let plan = try await ScreenFrames.capturePlan(for: display, pixelsPerPoint: pixelsPerPoint)
                outcome = .success(try await SCScreenshotManager.captureImage(contentFilter: plan.filter, configuration: plan.configuration))
            } catch {
                outcome = .failure(error)
            }
            done.signal()
        }
        _ = done.wait(timeout: .now() + 5)
        return outcome
    }
}
