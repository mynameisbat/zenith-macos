import Foundation
import Synchronization
import ZenithCore

/// Writes `payload` where the download should go, or fails as told.
package final class FakeDownloader: UpdateDownloading, Sendable {
    package init() {}

    private struct State {
        var payload = Data(repeating: 0x5A, count: 4_096)
        var failure: (any Error)?
        var urls: [URL] = []
    }

    private let state = Mutex(State())

    package var payload: Data {
        get { state.withLock { $0.payload } }
        set { state.withLock { $0.payload = newValue } }
    }
    package var failure: (any Error)? {
        get { state.withLock { $0.failure } }
        set { state.withLock { $0.failure = newValue } }
    }
    package var urls: [URL] {
        get { state.withLock { $0.urls } }
        set { state.withLock { $0.urls = newValue } }
    }

    package func download(_ url: URL, to destination: URL, maximumBytes: Int64, progress: @escaping @Sendable (Double?) -> Void) async throws {
        state.withLock { $0.urls.append(url) }
        if let failure { throw failure }
        progress(0.5)
        try payload.write(to: destination)
        progress(1)
    }
}
