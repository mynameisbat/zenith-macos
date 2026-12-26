import Foundation
import CoreGraphics
import ZenithCore
import Synchronization

/// In-memory screen capture backend generating deterministic pixel matrices for headless testing.
public final class SimulatedScreenCaptureBackend: ScreenCaptureBackendProtocol, Sendable {
    private struct State {
        var hasScreenRecordingPermission = true
        var stubbedError: Error?
        var displayImages: [CGDirectDisplayID: CGImage] = [:]
        var defaultDisplaySize = CGSize(width: 1920, height: 1080)
        var defaultScale: CGFloat = 2.0
        var captureDisplayCalls: [CGDirectDisplayID] = []
        var captureRegionCalls: [(rect: CGRect, displayID: CGDirectDisplayID)] = []

        /// The display's picture, made the first time it is asked for.
        mutating func image(for displayID: CGDirectDisplayID) -> CGImage {
            if let existing = displayImages[displayID] { return existing }
            let image = SimulatedScreenCaptureBackend.makeQuadrantPattern(
                width: Int(defaultDisplaySize.width * defaultScale),
                height: Int(defaultDisplaySize.height * defaultScale)
            )
            displayImages[displayID] = image
            return image
        }
    }

    private let state = Mutex(State())

    public var hasScreenRecordingPermission: Bool {
        get { state.withLock { $0.hasScreenRecordingPermission } }
        set { state.withLock { $0.hasScreenRecordingPermission = newValue } }
    }
    public var stubbedError: Error? {
        get { state.withLock { $0.stubbedError } }
        set { state.withLock { $0.stubbedError = newValue } }
    }
    public var displayImages: [CGDirectDisplayID: CGImage] {
        get { state.withLock { $0.displayImages } }
        set { state.withLock { $0.displayImages = newValue } }
    }
    public var defaultDisplaySize: CGSize {
        get { state.withLock { $0.defaultDisplaySize } }
        set { state.withLock { $0.defaultDisplaySize = newValue } }
    }
    public var defaultScale: CGFloat {
        get { state.withLock { $0.defaultScale } }
        set { state.withLock { $0.defaultScale = newValue } }
    }
    public var captureDisplayCalls: [CGDirectDisplayID] { state.withLock { $0.captureDisplayCalls } }
    public var captureRegionCalls: [(rect: CGRect, displayID: CGDirectDisplayID)] { state.withLock { $0.captureRegionCalls } }

    public let mainDisplayID: CGDirectDisplayID

    public init(mainDisplayID: CGDirectDisplayID = 1) {
        self.mainDisplayID = mainDisplayID
    }

    private func recordCaptureDisplay(displayID: CGDirectDisplayID) throws -> CGImage {
        try state.withLock { state in
            if let error = state.stubbedError { throw error }
            guard state.hasScreenRecordingPermission else {
                throw ScreenCaptureError.permissionDenied
            }
            state.captureDisplayCalls.append(displayID)
            return state.image(for: displayID)
        }
    }

    public func captureDisplay(displayID: CGDirectDisplayID) async throws -> CGImage {
        try recordCaptureDisplay(displayID: displayID)
    }

    private func recordCaptureRegion(rect: CGRect, displayID: CGDirectDisplayID) throws -> CGImage {
        try state.withLock { state in
            if let error = state.stubbedError { throw error }
            guard state.hasScreenRecordingPermission else {
                throw ScreenCaptureError.permissionDenied
            }
            state.captureRegionCalls.append((rect, displayID))
            guard let cropped = state.image(for: displayID).cropping(to: rect) else {
                throw ScreenCaptureError.captureFailed(reason: "Failed to crop CGImage to \(rect)")
            }
            return cropped
        }
    }

    public func captureDisplayRegion(_ rect: CGRect, displayID: CGDirectDisplayID) async throws -> CGImage {
        try recordCaptureRegion(rect: rect, displayID: displayID)
    }

    public static func makeQuadrantPattern(width: Int, height: Int) -> CGImage {
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bytesPerRow = width * 4
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            fatalError("Failed to allocate CGContext")
        }

        let halfW = CGFloat(width) / 2.0
        let halfH = CGFloat(height) / 2.0

        // Quadrant 1 (Top-Left): Red #FF0000
        let redColor = CGColor(colorSpace: colorSpace, components: [1.0, 0.0, 0.0, 1.0])!
        ctx.setFillColor(redColor)
        ctx.fill(CGRect(x: 0, y: halfH, width: halfW, height: halfH))

        // Quadrant 2 (Top-Right): Green #00FF00
        let greenColor = CGColor(colorSpace: colorSpace, components: [0.0, 1.0, 0.0, 1.0])!
        ctx.setFillColor(greenColor)
        ctx.fill(CGRect(x: halfW, y: halfH, width: halfW, height: halfH))

        // Quadrant 3 (Bottom-Left): Blue #0000FF
        let blueColor = CGColor(colorSpace: colorSpace, components: [0.0, 0.0, 1.0, 1.0])!
        ctx.setFillColor(blueColor)
        ctx.fill(CGRect(x: 0, y: 0, width: halfW, height: halfH))

        // Quadrant 4 (Bottom-Right): Yellow #FFFF00
        let yellowColor = CGColor(colorSpace: colorSpace, components: [1.0, 1.0, 0.0, 1.0])!
        ctx.setFillColor(yellowColor)
        ctx.fill(CGRect(x: halfW, y: 0, width: halfW, height: halfH))

        return ctx.makeImage()!
    }

    public func reset() {
        state.withLock { state in
            state.hasScreenRecordingPermission = true
            state.stubbedError = nil
            state.displayImages.removeAll()
            state.captureDisplayCalls.removeAll()
            state.captureRegionCalls.removeAll()
        }
    }
}
