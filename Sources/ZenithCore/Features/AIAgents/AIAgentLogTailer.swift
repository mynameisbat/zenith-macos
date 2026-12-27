import Foundation

/// Reads only what was appended to log files since the last read, a bounded number of bytes at a time, and hands over
/// whole lines one by one. A line still being written stays buffered until its newline arrives. A file that shrank or
/// was replaced is read again from the start.
///
/// A day of logs can be hundreds of megabytes and is read when the app starts, so only one small piece of a file is in
/// memory at a time, and what a line's decoding leaves behind is freed after each piece.
final class AIAgentLogTailer {
    private struct FileState {
        var offset: UInt64 = 0
        var fileNumber: UInt64 = 0
        var pending = Data()
        /// The line being read is longer than `maxPendingBytes`: everything up to its newline is passed over.
        var isSkippingLine = false
    }

    /// A line longer than this is passed over rather than buffered for ever.
    static let maxPendingBytes = AIAgentJSON.maxDecodedLineBytes + 1
    /// How much of a file is read at once.
    static let chunkBytes = 256 * 1_024

    private var files: [String: FileState] = [:]

    /// Calls `body` with each line appended to `path`, reading at most `budget` bytes (which is reduced by what was
    /// read). The line is only valid during the call. Returns true when the file holds more than the budget allowed.
    func readNewLines(path: String, budget: inout Int, body: (Data) throws -> Void) rethrows -> Bool {
        var info = stat()
        guard stat(path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else {
            files[path] = nil
            return false
        }
        let size = UInt64(max(0, info.st_size))
        let fileNumber = UInt64(info.st_ino)
        // Taken out of the dictionary while reading, so that appending to `pending` does not copy it.
        var state = files.removeValue(forKey: path) ?? FileState()
        defer { files[path] = state }
        if state.fileNumber != fileNumber || size < state.offset {
            state = FileState(fileNumber: fileNumber)
        }
        guard size > state.offset else { return false }
        guard budget > 0 else { return true }

        guard let handle = FileHandle(forReadingAtPath: path) else { return false }
        defer { try? handle.close() }
        guard (try? handle.seek(toOffset: state.offset)) != nil else { return false }

        var isReadable = true
        while isReadable, budget > 0, state.offset < size {
            let wanted = min(Self.chunkBytes, budget, Int(clamping: size - state.offset))
            try autoreleasepool {
                guard let chunk = try? handle.read(upToCount: wanted), !chunk.isEmpty else {
                    isReadable = false
                    return
                }
                budget -= chunk.count
                state.offset += UInt64(chunk.count)
                try Self.split(chunk, into: &state, body: body)
            }
        }
        return isReadable && state.offset < size
    }

    /// Hands over the lines that end in `chunk` and keeps what is left of the last one.
    private static func split(_ chunk: Data, into state: inout FileState, body: (Data) throws -> Void) rethrows {
        try chunk.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            var start = 0
            while start < bytes.count {
                let newline = memchr(base + start, 0x0A, bytes.count - start).map { base.distance(to: UnsafeRawPointer($0)) }
                if !state.isSkippingLine {
                    state.pending.append(contentsOf: bytes[start..<(newline ?? bytes.count)])
                    if state.pending.count > maxPendingBytes {
                        state.pending = Data()
                        state.isSkippingLine = true
                    }
                }
                guard let newline else { return }
                start = newline + 1
                if state.isSkippingLine {
                    state.isSkippingLine = false
                    continue
                }
                let line = state.pending
                state.pending = Data()
                if !line.isEmpty { try body(line) }
            }
        }
    }

    func forget(_ path: String) {
        files[path] = nil
    }

    var trackedPaths: [String] { Array(files.keys) }
}
