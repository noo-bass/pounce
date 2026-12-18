import Foundation

/// One conversation with Gemini's Live Interactions API: created over HTTPS, then streamed over a WebSocket.
/// Written straight against the wire protocol the google-genai Python SDK speaks, so no SDK is needed.
final class LiveSession: NSObject, URLSessionWebSocketDelegate {
    static let model = "gemini-3.8-live" // named in the google-genai SDK tests; not yet confirmed for this key
    private static let host = "generativelanguage.googleapis.com"
    private static let apiRevision = "2026-05-20"

    private let apiKey: String
    private let onEvent: ([String: Any]) -> Void
    private let onClosed: (String) -> Void
    private let lock = NSLock()
    private var socket: URLSessionWebSocketTask?
    private var interactionId: String?
    private var urlSession: URLSession!

    /// `onEvent` and `onClosed` are called one at a time, in order, on a background queue.
    init(apiKey: String, onEvent: @escaping ([String: Any]) -> Void, onClosed: @escaping (String) -> Void) {
        self.apiKey = apiKey
        self.onEvent = onEvent
        self.onClosed = onClosed
        super.init()
        let serialQueue = OperationQueue()
        serialQueue.maxConcurrentOperationCount = 1
        urlSession = URLSession(configuration: .default, delegate: self, delegateQueue: serialQueue)
    }

    private func request(_ url: String) -> URLRequest {
        var request = URLRequest(url: URL(string: url)!)
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        request.setValue(Self.apiRevision, forHTTPHeaderField: "api-revision")
        return request
    }

    /// Creates the interaction (its model, instructions and functions) and returns its id.
    func create(systemInstruction: String, functions: [[String: Any]], microphoneRate: Int) async throws -> String {
        var request = request("https://\(Self.host)/v1beta/interactions")
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": Self.model,
            "store": false, // required by the duplex model
            "system_instruction": systemInstruction,
            "tools": functions,
            "generation_config": [
                "audio_config": ["input_stream": "audio/pcm;rate=\(microphoneRate)"],
                "thinking_level": "low", // the lowest this model accepts: it refuses "minimal", and there is no "off"
            ] as [String: Any],
        ] as [String: Any])
        let (data, response) = try await urlSession.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status),
              let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = body["id"] as? String
        else {
            throw NSError(domain: "LiveSession", code: status, userInfo: [NSLocalizedDescriptionKey:
                "creating the interaction failed with HTTP \(status): \(String(decoding: data.prefix(1_000), as: UTF8.self))"])
        }
        lock.withLock { interactionId = id }
        return id
    }

    /// Opens the stream. Call again after `interaction.requires_reconnection` to continue the same conversation.
    func connect() {
        let task = urlSession.webSocketTask(with: request("wss://\(Self.host)/v1beta/interactions/live"))
        task.maximumMessageSize = 16 << 20
        let (previous, id) = lock.withLock { () -> (URLSessionWebSocketTask?, String?) in
            defer { socket = task }
            return (socket, interactionId)
        }
        previous?.cancel(with: .goingAway, reason: nil)
        task.resume()
        send(["event_type": "interaction.connect", "id": id ?? ""])
        receive(on: task)
    }

    func send(_ event: [String: Any], completion: (() -> Void)? = nil) {
        guard let task = lock.withLock({ socket }),
              let data = try? JSONSerialization.data(withJSONObject: event)
        else { completion?(); return }
        task.send(.string(String(decoding: data, as: UTF8.self))) { _ in completion?() } // a failed send shows up as a closed socket
    }

    /// Ends the conversation. Duplex is billed per connected minute, so this does not wait for the idle timeout.
    func hangUp() {
        let sent = DispatchSemaphore(value: 0)
        send(["event_type": "interaction.complete"]) { sent.signal() }
        _ = sent.wait(timeout: .now() + 1)
        let task = lock.withLock { () -> URLSessionWebSocketTask? in
            defer { socket = nil }
            return socket
        }
        task?.cancel(with: .normalClosure, reason: nil)
    }

    private func receive(on task: URLSessionWebSocketTask) {
        task.receive { [weak self] result in
            guard let self, self.lock.withLock({ self.socket === task }) else { return } // a replaced or hung-up socket
            switch result {
            case .failure(let error):
                self.onClosed("connection closed: \(error.localizedDescription)")
            case .success(let message):
                let data: Data
                switch message {
                case .string(let text): data = Data(text.utf8)
                case .data(let bytes): data = bytes
                @unknown default: data = Data()
                }
                if let frame = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    // The server may batch several events into one frame.
                    for event in frame["events"] as? [[String: Any]] ?? [frame] { self.onEvent(event) }
                }
                self.receive(on: task)
            }
        }
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask,
                    didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        guard lock.withLock({ socket === webSocketTask }) else { return }
        let reasonText = reason.map { String(decoding: $0, as: UTF8.self) } ?? ""
        onClosed("server closed the connection (code \(closeCode.rawValue)) \(reasonText)")
    }
}
