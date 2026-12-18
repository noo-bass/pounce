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

    /// Opened from Finder there is no terminal, so the transcript also goes to ~/Library/Logs/Pounce/transcript.log.
    private static let logFile: FileHandle? = {
        let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Pounce")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("transcript.log")
        if !FileManager.default.fileExists(atPath: file.path) { FileManager.default.createFile(atPath: file.path, contents: nil) }
        let handle = try? FileHandle(forWritingTo: file)
        _ = try? handle?.seekToEnd()
        return handle
    }()

    /// Straight to the file handle: print() is buffered when output is not a terminal, so lines would arrive late.
    private static func write(_ text: String) {
        FileHandle.standardOutput.write(Data(text.utf8))
        logFile?.write(Data(text.utf8))
    }
}
