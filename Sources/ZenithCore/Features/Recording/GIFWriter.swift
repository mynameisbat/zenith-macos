import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Writes a looping GIF a few frames at a time.
///
/// ImageIO keeps every frame of a GIF until it is finished and then needs almost three times their size: 600 frames of
/// 640 × 400 took 1.7 GB. So the frames are encoded in small GIFs, and the encoded frames of each are copied into the
/// file. ImageIO stores only what changed since the frame before. To keep that across two small GIFs, each one starts
/// with the last frame of the one before, which is left out of the file.
///
/// Not thread-safe (and not `Sendable`): it stays in one isolation domain.
final class GIFWriter {
    /// More frames at once only cost more memory: the file does not get smaller.
    static let framesPerBatch = 5

    private let file: FileHandle
    private let frameProperties: CFDictionary
    private var waiting: [CGImage] = []
    /// The last frame in the file, once there is one.
    private var previous: CGImage?

    /// - Parameter url: where to write; a file already there is overwritten.
    init(url: URL, frameDelay: Double) throws {
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else { throw Self.failure }
        file = try FileHandle(forWritingTo: url)
        frameProperties = [kCGImagePropertyGIFDictionary as String: [
            kCGImagePropertyGIFDelayTime as String: frameDelay,
            kCGImagePropertyGIFUnclampedDelayTime as String: frameDelay
        ]] as CFDictionary
    }

    func add(_ image: CGImage) throws {
        waiting.append(image)
        if waiting.count == Self.framesPerBatch { try writeWaiting() }
    }

    /// Writes what is left and closes the file. Without a single frame there is no GIF.
    func finish() throws {
        try writeWaiting()
        guard previous != nil else { throw Self.failure }
        try file.write(contentsOf: [GIFBlocks.trailer])
        try file.close()
    }

    static var failure: RecordingExportError {
        .exportFailed(String(localized: "The GIF file could not be written."))
    }

    private func writeWaiting() throws {
        guard let last = waiting.last else { return }
        try autoreleasepool {
            let images = (previous.map { [$0] } ?? []) + waiting
            let encoded = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(encoded, UTType.gif.identifier as CFString, images.count, nil) else {
                throw Self.failure
            }
            for image in images { CGImageDestinationAddImage(destination, image, frameProperties) }
            guard CGImageDestinationFinalize(destination), let blocks = GIFBlocks([UInt8](encoded as Data)),
                  blocks.frames.count == images.count else { throw Self.failure }
            if previous == nil { try file.write(contentsOf: blocks.loopingHeader) }
            for frame in blocks.frames.dropFirst(previous == nil ? 0 : 1) { try file.write(contentsOf: frame) }
        }
        previous = last
        waiting.removeAll(keepingCapacity: true)
    }
}

/// The parts of an encoded GIF (GIF89a), taken apart so that its frames can go into another one.
struct GIFBlocks {
    static let trailer: UInt8 = 0x3B
    private static let extensionBlock: UInt8 = 0x21
    private static let graphicControl: UInt8 = 0xF9
    private static let imageDescriptor: UInt8 = 0x2C

    /// The start of a file for these frames: their size, no shared palette, and "repeat for ever".
    let loopingHeader: [UInt8]
    /// Each frame complete: its delay, its position, a palette of its own and its pixels.
    let frames: [[UInt8]]

    /// `nil` when `bytes` is not a whole GIF.
    init?(_ bytes: [UInt8]) {
        guard bytes.count > 13, bytes.starts(with: Array("GIF".utf8)) else { return nil }
        var header = Array("GIF89a".utf8)
        header += bytes[6..<10]
        header += [0x70, 0, 0]
        header += [Self.extensionBlock, 0xFF, 11]
        header += Array("NETSCAPE2.0".utf8)
        header += [3, 1, 0, 0, 0]
        loopingHeader = header

        var position = 13
        /// The next `count` bytes, or `nil` when the data ends before.
        func take(_ count: Int) -> ArraySlice<UInt8>? {
            guard position + count <= bytes.count else { return nil }
            defer { position += count }
            return bytes[position..<position + count]
        }
        /// Blocks of up to 255 bytes, each behind its length, until an empty one.
        func takeSubBlocks() -> ArraySlice<UInt8>? {
            let start = position
            while let length = take(1)?.first {
                if length == 0 { return bytes[start..<position] }
                guard take(Int(length)) != nil else { return nil }
            }
            return nil
        }
        /// The low three bits of a flags byte give the number of colours, the high bit says that they follow.
        func takePalette(flags: UInt8) -> ArraySlice<UInt8>? {
            flags & 0x80 == 0 ? [] : take(3 << (Int(flags & 7) + 1))
        }

        guard let shared = takePalette(flags: bytes[10]) else { return nil }
        let sharedSize = bytes[10] & 7
        var frames: [[UInt8]] = []
        var control: [UInt8] = []
        while let kind = take(1)?.first, kind != Self.trailer {
            switch kind {
            case Self.extensionBlock:
                guard let label = take(1)?.first, let content = takeSubBlocks() else { return nil }
                if label == Self.graphicControl { control = [kind, label] + content }
            case Self.imageDescriptor:
                guard let place = take(8), let flags = take(1)?.first, let own = takePalette(flags: flags) else { return nil }
                let palette = own.isEmpty ? shared : own
                guard !palette.isEmpty, let codeSize = take(1), let pixels = takeSubBlocks() else { return nil }
                let newFlags = own.isEmpty ? (flags & 0x40) | 0x80 | sharedSize : flags
                var frame = control
                frame.append(kind)
                frame += place
                frame.append(newFlags)
                frame += palette
                frame += codeSize
                frame += pixels
                frames.append(frame)
                control = []
            default:
                return nil
            }
        }
        guard position <= bytes.count, bytes[position - 1] == Self.trailer else { return nil }
        self.frames = frames
    }
}
