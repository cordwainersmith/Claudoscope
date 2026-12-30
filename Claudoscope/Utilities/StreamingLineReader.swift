import Foundation

/// Reads lines from a FileHandle without loading the entire file into memory.
/// Yields one line at a time, stripping the newline delimiter.
///
/// Implemented as a class to avoid copy-hazard: the mutable buffer and FileHandle
/// seek position must not diverge across independent copies.
final class StreamingLineReader: Sequence, IteratorProtocol {
    private let fileHandle: FileHandle
    private let chunkSize: Int
    private var buffer = Data()
    /// Start of the next line in `buffer`. The bytes before it are dropped once per chunk,
    /// because dropping them after every line would copy the rest of the buffer each time.
    private var lineStart = 0
    /// Where the search for the next newline continues, so that a line longer than one chunk
    /// is searched only once.
    private var searchStart = 0
    private var isEOF = false

    init(fileHandle: FileHandle, chunkSize: Int = 256 * 1024) {
        self.fileHandle = fileHandle
        self.chunkSize = chunkSize
    }

    func next() -> String? {
        while true {
            // Check if buffer contains a newline
            if let newlineIndex = nextNewline() {
                let lineData = buffer[lineStart..<newlineIndex]
                lineStart = newlineIndex + 1
                searchStart = lineStart
                guard let line = String(data: lineData, encoding: .utf8) else { continue }
                return line
            }
            searchStart = buffer.count

            // No newline in buffer — read more data
            if isEOF {
                // Return remaining buffer as last line
                guard lineStart < buffer.count else { return nil }
                let remaining = buffer[lineStart...]
                lineStart = buffer.count
                return String(data: remaining, encoding: .utf8)
            }

            let chunk = fileHandle.readData(ofLength: chunkSize)
            if chunk.isEmpty {
                isEOF = true
            } else {
                buffer.removeSubrange(..<lineStart)
                searchStart -= lineStart
                lineStart = 0
                buffer.append(chunk)
            }
        }
    }

    /// Uses `memchr`, because `firstIndex(of:)` on `Data` takes about ten times as long.
    private func nextNewline() -> Int? {
        buffer.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress, searchStart < bytes.count,
                  let newline = memchr(base + searchStart, 0x0A, bytes.count - searchStart)
            else { return nil }
            return base.distance(to: newline)
        }
    }
}
