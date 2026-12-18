import AppKit

/// The user's stop: pressing Escape twice anywhere, or Stop in the menu bar, cancels the running action
/// and every action asked for before the stop. Actions asked for afterwards run normally.
enum StopRequest {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var stopCount = 0
    nonisolated(unsafe) private static var stopCountWhenRunningActionWasAsked = 0
    /// Marks key events this app sends, so the model pressing Escape never counts as the user's stop.
    static let ownEventMarker: Int64 = 0x504F554E4345 // "POUNCE"

    /// Take this when a call arrives, and hand it to `begin` when the call starts running.
    static func ticket() -> Int { lock.withLock { stopCount } }

    /// Call on the action queue before running an action. Returns false if the user stopped since it was asked for.
    static func begin(ticket: Int) -> Bool {
        lock.withLock {
            stopCountWhenRunningActionWasAsked = ticket
            return stopCount == ticket
        }
    }

    /// Long-running actions check this in their loops and give up when it turns true.
    static var shouldStopRunningAction: Bool { lock.withLock { stopCount != stopCountWhenRunningActionWasAsked } }

    static func stop() {
        lock.withLock { stopCount += 1 }
        // stderr, not the transcript: in --stdin mode stdout carries only replies. run.sh shows both in the terminal.
        FileHandle.standardError.write(Data("\nstopped by you: cancelling the running action and everything queued\n".utf8))
    }

    /// Sleeps, waking early if the user stops. Returns false if stopped.
    static func sleep(seconds: Double) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if shouldStopRunningAction { return false }
            Thread.sleep(forTimeInterval: min(0.05, max(0, deadline.timeIntervalSinceNow)))
        }
        return !shouldStopRunningAction
    }

    /// Watches for Escape pressed twice within half a second, in any app.
    @MainActor static func listenForDoubleEscape() -> Any? {
        var lastEscape = Date.distantPast
        return NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { event in
            guard event.keyCode == 53, !event.isARepeat,
                  event.cgEvent?.getIntegerValueField(.eventSourceUserData) != ownEventMarker
            else { return }
            if Date().timeIntervalSince(lastEscape) < 0.5 {
                stop()
                lastEscape = .distantPast
            } else {
                lastEscape = Date()
            }
        }
    }
}
