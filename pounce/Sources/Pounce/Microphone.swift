import AVFoundation

/// Streams the microphone as 16 kHz, 16-bit mono PCM in 100 ms chunks: the format the model listens to.
final class Microphone {
    static let sampleRate = 16_000.0
    private static let chunkBytes = 3_200 // 100 ms: 1,600 samples of 2 bytes

    private let engine = AVAudioEngine()
    private var configurationWatcher: Any?

    func start(onChunk: @escaping (Data) -> Void) async throws {
        guard await AVCaptureDevice.requestAccess(for: .audio) else {
            throw NSError(domain: "Microphone", code: 1, userInfo: [NSLocalizedDescriptionKey:
                "microphone permission denied: allow this app in System Settings > Privacy & Security > Microphone"])
        }
        try listen(onChunk: onChunk)
        // When the input changes (AirPods connect, a display's microphone appears), macOS stops the engine and says
        // nothing else: Kibby would silently stop hearing you. Start listening again on the new input.
        configurationWatcher = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] _ in
            guard let self else { return }
            self.engine.inputNode.removeTap(onBus: 0)
            self.engine.stop()
            do {
                try self.listen(onChunk: onChunk)
                Console.log("microphone changed; listening again")
            } catch {
                Console.log("microphone changed and could not restart: \(error.localizedDescription)")
            }
        }
    }

    private func listen(onChunk: @escaping (Data) -> Void) throws {
        let input = engine.inputNode
        let inputFormat = input.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0,
              let targetFormat = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Self.sampleRate, channels: 1, interleaved: true),
              let converter = AVAudioConverter(from: inputFormat, to: targetFormat)
        else {
            throw NSError(domain: "Microphone", code: 2, userInfo: [NSLocalizedDescriptionKey: "no usable microphone found"])
        }
        converter.downmix = true

        var pending = Data() // only touched on the audio tap's thread
        input.installTap(onBus: 0, bufferSize: 4_096, format: inputFormat) { buffer, _ in
            let capacity = AVAudioFrameCount(Double(buffer.frameLength) * Self.sampleRate / inputFormat.sampleRate) + 32
            guard let converted = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity) else { return }
            var handedOver = false
            var error: NSError?
            converter.convert(to: converted, error: &error) { _, status in
                if handedOver {
                    status.pointee = .noDataNow
                    return nil
                }
                handedOver = true
                status.pointee = .haveData
                return buffer
            }
            guard error == nil, let samples = converted.int16ChannelData else { return }
            pending.append(Data(bytes: samples[0], count: Int(converted.frameLength) * 2))
            while pending.count >= Self.chunkBytes {
                onChunk(Data(pending.prefix(Self.chunkBytes)))
                pending.removeFirst(Self.chunkBytes)
            }
        }
        engine.prepare()
        try engine.start()
    }

    func stop() {
        if let configurationWatcher { NotificationCenter.default.removeObserver(configurationWatcher) }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }
}
