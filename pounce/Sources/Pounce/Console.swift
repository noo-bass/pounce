import Foundation

/// The transcript in the terminal: one timestamped line per event, with each speaker's words streaming onto their line.
enum Console {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var speakerOnOpenLine: String?
    private static let clock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()

    static func log(_ text: String) {
        lock.withLock {
            speakerOnOpenLine = nil
            write("\n[\(clock.string(from: Date()))] \(text)")
        }
    }

    static func say(_ text: String, speaker: String) {
        lock.withLock {
            if speaker != speakerOnOpenLine {
                write("\n[\(clock.string(from: Date()))] \(speaker): ")
                speakerOnOpenLine = speaker
            }
            write(text)
        }
    }

    /// Straight to the file handle: print() is buffered when output is not a terminal, so lines would arrive late.
    private static func write(_ text: String) {
        FileHandle.standardOutput.write(Data(text.utf8))
    }
}
