import Foundation
import CoreGraphics

/// The pictures of the displays the loupe samples. Held only while the selector shows: `clear()` drops them and stops
/// the captures still to come.
@MainActor
public final class LoupeSnapshots {
    private let service: ScreenCaptureServiceProtocol
    private var images: [CGDirectDisplayID: CGImage] = [:]
    private var task: Task<Void, Never>?

    public init(service: ScreenCaptureServiceProtocol) {
        self.service = service
    }

    public var count: Int { images.count }

    /// Takes the pictures for `purpose`, if it has a loupe at all. Replaces what was held.
    public func capture(for purpose: CaptureSelectionPurpose, displayIDs: [CGDirectDisplayID]) {
        clear()
        guard purpose.needsLoupe else { return }
        task = Task { [service, weak self] in
            var captured = false
            for id in displayIDs {
                if Task.isCancelled { return }
                // A display that cannot be captured is left to the fallback below.
                if let image = try? await service.captureDisplay(displayID: id) {
                    if Task.isCancelled { return }
                    self?.images[id] = image
                    captured = true
                }
            }
            if !captured, !Task.isCancelled, let image = try? await service.captureMainDisplay(), !Task.isCancelled {
                self?.images[CGMainDisplayID()] = image
            }
        }
    }

    /// The picture of `displayID`, else of the main display, else any.
    public func image(for displayID: CGDirectDisplayID) -> CGImage? {
        images[displayID] ?? images[CGMainDisplayID()] ?? images.values.first
    }

    /// Returns when the captures under way are over.
    package func waitForCaptures() async {
        await task?.value
    }

    public func clear() {
        task?.cancel()
        task = nil
        images = [:]
    }
}
