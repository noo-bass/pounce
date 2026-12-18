import AppKit

/// Streams the microphone and screen to the model, shows its words in the bubble, and carries out its function calls.
final class Conversation {
    private let state: PointerState
    private let screen = ScreenFrames()
    private let microphone = Microphone()
    private let actionQueue = DispatchQueue(label: "computer-actions") // one action at a time, in the order asked
    private var session: LiveSession!
    private let lock = NSLock()
    private var latestFrameSize: CGSize? // the frame the model is looking at, so its coordinates can be mapped to the screen
    // Only touched from the session's event queue.
    private var speakerByTranscript: [String: String] = [:]
    private var modelTurnText = ""

    init(apiKey: String, state: PointerState) {
        self.state = state
        session = LiveSession(apiKey: apiKey, onEvent: { [weak self] in self?.handle($0) }, onClosed: { reason in
            Console.log(reason)
            DispatchQueue.main.async { NSApplication.shared.terminate(nil) }
        })
    }

    func start() async {
        do {
            // Check permissions before creating the interaction: each one created counts towards the daily limit.
            guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
                throw NSError(domain: "Conversation", code: 1, userInfo: [NSLocalizedDescriptionKey:
                    "Screen Recording is not allowed yet: turn on Overlay in System Settings > Privacy & Security > Screen & System Audio Recording, then run again"])
            }
            // Mic and screen start first; what they produce before the connection opens is dropped.
            try await microphone.start { [session] chunk in
                // Never stop sending audio: on a WebSocket, continuous audio is what keeps the session alive.
                session?.send(["event_type": "input.audio.append", "data": chunk.base64EncodedString()])
            }
            try await screen.start { [weak self] jpeg, frameSize in
                guard let self else { return }
                self.lock.withLock { self.latestFrameSize = frameSize }
                self.session.send(["event_type": "input.video.append", "mime_type": "image/jpeg", "data": jpeg.base64EncodedString()])
            }
            let id = try await session.create(systemInstruction: ModelFunctions.systemInstruction,
                                              functions: ModelFunctions.declarations,
                                              microphoneRate: Int(Microphone.sampleRate))
            Console.log("interaction created: \(id)")
            session.connect()
            Console.log("connected, start talking (quit from the menu bar dot to hang up)")
        } catch {
            Console.log("could not start: \(error.localizedDescription)")
            await MainActor.run { NSApplication.shared.terminate(nil) }
        }
    }

    func stop() {
        microphone.stop()
        screen.stop()
        session.hangUp()
        ComputerActions.releaseHeldInputs()
        Console.log("hung up\n")
    }

    private func handle(_ event: [String: Any]) {
        switch event["event_type"] as? String {
        case "output.transcript.start":
            let source = event["source"] as? String ?? "model"
            if let id = event["transcript_id"] as? String { speakerByTranscript[id] = source }
            if source != "user" { modelTurnText = "" }
        case "output.transcript.delta":
            // The model always speaks too; its audio is ignored and only this transcript is used.
            guard event["transcription_type"] as? String != "interim", let text = event["text"] as? String, !text.isEmpty else { return }
            let speaker = speakerByTranscript[event["transcript_id"] as? String ?? ""] ?? "?"
            Console.say(text, speaker: speaker)
            if speaker == "model" {
                modelTurnText += text
                let shown = modelTurnText
                Task { @MainActor in self.state.bubbleText = shown }
            }
        case "function_call":
            answer(event)
        case "interaction.requires_reconnection":
            Console.log("server asked us to reconnect")
            session.connect()
        case "interaction.completed":
            Console.log("interaction completed")
            DispatchQueue.main.async { NSApplication.shared.terminate(nil) }
        case "error":
            Console.log("server error: \(event)")
        default:
            break
        }
    }

    private func answer(_ call: [String: Any]) {
        let name = call["name"] as? String ?? ""
        let callId = call["call_id"] as? String ?? ""
        var arguments = call["arguments"] as? [String: Any] ?? [:]
        if let text = call["arguments"] as? String, let parsed = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] {
            arguments = parsed
        }
        let argumentsText = (try? JSONSerialization.data(withJSONObject: arguments)).map { String(decoding: $0, as: UTF8.self) } ?? ""
        Console.log("call: \(name) \(argumentsText)")
        let frameSize = lock.withLock { latestFrameSize }
            ?? ScreenFrames.frameSize(forScreen: CGDisplayBounds(CGMainDisplayID()).size)
        actionQueue.async { [state, session] in
            let result = ModelFunctions.run(name, arguments: arguments, frameSize: frameSize) { target in
                Task { @MainActor in state.position = target }
            }
            Console.log("result: \(result)")
            session?.send(["event_type": "function_result", "call_id": callId, "name": name,
                           "is_error": result.hasPrefix("error"), "result": result])
        }
    }
}
